// mdns.h — advertise the GameStream host so Moonlight can discover it.
//
// A Moonlight client finds hosts on the LAN by browsing for the `_nvstream._tcp`
// service over mDNS. Without that record the host is invisible to "discover" and
// only reachable by typing its address, which is why the server has to publish
// it. Avahi is the daemon that owns mDNS on Linux; this is a thin wrapper over
// its client API, the same service type Apollo and Sunshine publish.

#pragma once

#include <cstdint>
#include <functional>
#include <string>

namespace canopy::stream {

  // Publishes `name` as an `_nvstream._tcp` service on `port` until `stop`
  // returns true. Runs its own poll loop, so call it on a thread of its own.
  //
  // Returns false when Avahi is not available (no daemon, no library), with
  // `error` set. A host that cannot advertise is still reachable by address, so
  // the caller treats this as a warning rather than a failure.
  bool advertiseMdns(
      const std::string& name, uint16_t port, const std::function<bool()>& stop, std::string* error
  );

  // The machine's LAN address, for the LocalIP field in /serverinfo. Falls back
  // to 127.0.0.1 when no non-loopback IPv4 interface exists.
  std::string localIpv4Address();

} // namespace canopy::stream
