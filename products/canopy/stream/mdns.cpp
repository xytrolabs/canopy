// mdns.cpp — advertise the GameStream host so Moonlight can discover it.

#include "mdns.h"

#include <arpa/inet.h>
#include <atomic>
#include <avahi-client/client.h>
#include <avahi-client/publish.h>
#include <avahi-common/alternative.h>
#include <avahi-common/error.h>
#include <avahi-common/malloc.h>
#include <avahi-common/simple-watch.h>
#include <chrono>
#include <cstring>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <print>
#include <sys/socket.h>
#include <thread>

namespace canopy::stream {

  namespace {
    // The service type every GameStream host publishes. Moonlight browses for
    // this; a host that does not publish it is invisible to "discover".
    constexpr const char* kServiceType = "_nvstream._tcp";

    struct PublishState {
      AvahiSimplePoll* poll = nullptr;
      AvahiClient* client = nullptr;
      AvahiEntryGroup* group = nullptr;
      std::string name;
      uint16_t port = 0;
    };

    void createServices(PublishState& state, AvahiClient* client);

    void entryGroupCallback(AvahiEntryGroup* group, AvahiEntryGroupState groupState, void* userdata) {
      auto& state = *static_cast<PublishState*>(userdata);
      state.group = group;
      switch (groupState) {
      case AVAHI_ENTRY_GROUP_ESTABLISHED:
        std::println("mDNS: advertising {} on port {}", state.name, state.port);
        break;
      case AVAHI_ENTRY_GROUP_COLLISION: {
        // Another host already uses this name. Avahi can pick a free one.
        char* alternative = avahi_alternative_service_name(state.name.c_str());
        if (alternative != nullptr) {
          state.name = alternative;
          avahi_free(alternative);
        }
        avahi_entry_group_reset(group);
        createServices(state, avahi_entry_group_get_client(group));
        break;
      }
      case AVAHI_ENTRY_GROUP_FAILURE:
        std::println(
            stderr, "mDNS: entry group failed: {}",
            avahi_strerror(avahi_client_errno(avahi_entry_group_get_client(group)))
        );
        avahi_simple_poll_quit(state.poll);
        break;
      case AVAHI_ENTRY_GROUP_UNCOMMITED:
      case AVAHI_ENTRY_GROUP_REGISTERING:
        break;
      }
    }

    void createServices(PublishState& state, AvahiClient* client) {
      if (state.group == nullptr) {
        state.group = avahi_entry_group_new(client, entryGroupCallback, &state);
        if (state.group == nullptr) {
          std::println(stderr, "mDNS: entry group: {}", avahi_strerror(avahi_client_errno(client)));
          avahi_simple_poll_quit(state.poll);
          return;
        }
      }
      if (!avahi_entry_group_is_empty(state.group)) {
        return;
      }
      int result = avahi_entry_group_add_service(
          state.group, AVAHI_IF_UNSPEC, AVAHI_PROTO_UNSPEC, static_cast<AvahiPublishFlags>(0), state.name.c_str(),
          kServiceType, nullptr, nullptr, state.port, nullptr
      );
      if (result < 0) {
        if (result == AVAHI_ERR_COLLISION) {
          char* alternative = avahi_alternative_service_name(state.name.c_str());
          if (alternative != nullptr) {
            state.name = alternative;
            avahi_free(alternative);
          }
          avahi_entry_group_reset(state.group);
          createServices(state, client);
          return;
        }
        std::println(stderr, "mDNS: add service: {}", avahi_strerror(result));
        avahi_simple_poll_quit(state.poll);
        return;
      }
      result = avahi_entry_group_commit(state.group);
      if (result < 0) {
        std::println(stderr, "mDNS: commit: {}", avahi_strerror(result));
        avahi_simple_poll_quit(state.poll);
      }
    }

    void clientCallback(AvahiClient* client, AvahiClientState clientState, void* userdata) {
      auto& state = *static_cast<PublishState*>(userdata);
      switch (clientState) {
      case AVAHI_CLIENT_S_RUNNING:
        createServices(state, client);
        break;
      case AVAHI_CLIENT_FAILURE:
        std::println(stderr, "mDNS: client failure: {}", avahi_strerror(avahi_client_errno(client)));
        avahi_simple_poll_quit(state.poll);
        break;
      case AVAHI_CLIENT_S_COLLISION:
      case AVAHI_CLIENT_S_REGISTERING:
        if (state.group != nullptr) {
          avahi_entry_group_reset(state.group);
        }
        break;
      case AVAHI_CLIENT_CONNECTING:
        break;
      }
    }
  } // namespace

  bool advertiseMdns(
      const std::string& name, uint16_t port, const std::function<bool()>& stop, std::string* error
  ) {
    PublishState state;
    state.name = name;
    state.port = port;

    state.poll = avahi_simple_poll_new();
    if (state.poll == nullptr) {
      *error = "could not create the Avahi poll object";
      return false;
    }

    int avahiError = 0;
    state.client = avahi_client_new(
        avahi_simple_poll_get(state.poll), static_cast<AvahiClientFlags>(0), clientCallback, &state, &avahiError
    );
    if (state.client == nullptr) {
      *error = std::string("avahi: ") + avahi_strerror(avahiError);
      avahi_simple_poll_free(state.poll);
      return false;
    }

    // The poll loop blocks, so the stop flag is checked by a watcher thread that
    // quits the loop. Without it a SIGTERM would leave the service advertised
    // until the process is killed outright.
    std::atomic<bool> done{false};
    std::thread watcher([&state, &stop, &done] {
      while (!done.load() && !stop()) {
        std::this_thread::sleep_for(std::chrono::milliseconds(200));
      }
      if (!done.load()) {
        avahi_simple_poll_quit(state.poll);
      }
    });

    avahi_simple_poll_loop(state.poll);
    done.store(true);
    watcher.join();

    if (state.group != nullptr) {
      avahi_entry_group_free(state.group);
    }
    avahi_client_free(state.client);
    avahi_simple_poll_free(state.poll);
    return true;
  }

  std::string localIpv4Address() {
    ifaddrs* interfaces = nullptr;
    if (getifaddrs(&interfaces) != 0) {
      return "127.0.0.1";
    }
    std::string found = "127.0.0.1";
    for (ifaddrs* entry = interfaces; entry != nullptr; entry = entry->ifa_next) {
      if (entry->ifa_addr == nullptr || entry->ifa_addr->sa_family != AF_INET) {
        continue;
      }
      if ((entry->ifa_flags & IFF_UP) == 0 || (entry->ifa_flags & IFF_LOOPBACK) != 0) {
        continue;
      }
      char text[INET_ADDRSTRLEN] = {};
      const auto* address = reinterpret_cast<sockaddr_in*>(entry->ifa_addr);
      if (inet_ntop(AF_INET, &address->sin_addr, text, sizeof(text)) != nullptr) {
        found = text;
        break;
      }
    }
    freeifaddrs(interfaces);
    return found;
  }

} // namespace canopy::stream
