// canopy-stream — stream a Canopy desktop to a Moonlight client.
//
// This is the session skeleton: it creates a virtual output at the client's
// mode, opens an ext-image-copy-capture session on it, and reports the frames
// the compositor delivers. The GameStream protocol layer (pairing, RTSP, the
// control stream, the encoder) is built on top of this and is not here yet.
//
//   canopy-stream --probe [--output NAME] [--mode WxH@Hz] [--frames N]
//
// The probe is the part that proves the Canopy-specific half: the output is the
// compositor's own (output-create over its IPC socket), the frames are
// damage-driven (ext-image-copy-capture, not a polling loop), and the input
// devices are the compositor's virtual ones rather than /dev/uinput.

#include "ext-image-capture-source-v1-client-protocol.h"
#include "ext-image-copy-capture-v1-client-protocol.h"
#include "gamestream.h"
#include "mdns.h"
#include "pairing.h"
#include "virtual-keyboard-unstable-v1-client-protocol.h"
#include "wlr-virtual-pointer-unstable-v1-client-protocol.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <format>
#include <iostream>
#include <optional>
#include <print>
#include <string>
#include <string_view>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>
#include <vector>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>

namespace {

  // ── canopywc IPC ──────────────────────────────────────────────────────────
  // The compositor publishes its control socket at $XDG_RUNTIME_DIR/canopywc-<display>.sock
  // and forwards it as CANOPY_COMPOSITOR_SOCKET. Same resolution order as
  // compositor/src/cli/ipc_client.cpp, so the two never disagree about which
  // socket is the compositor's.
  std::string compositorSocketPath() {
    if (const char* sock = std::getenv("CANOPY_COMPOSITOR_SOCKET"); sock != nullptr && sock[0] != '\0') {
      return sock;
    }
    const char* runtimeDir = std::getenv("XDG_RUNTIME_DIR");
    const char* waylandDisplay = std::getenv("WAYLAND_DISPLAY");
    if (runtimeDir != nullptr && runtimeDir[0] != '\0' && waylandDisplay != nullptr && waylandDisplay[0] != '\0') {
      return std::string(runtimeDir) + "/canopywc-" + waylandDisplay + ".sock";
    }
    if (const char* sock = std::getenv("CANOPY_SOCKET"); sock != nullptr && sock[0] != '\0') {
      return sock;
    }
    return {};
  }

  // Sends one command and returns the `ok` payload as text. The compositor's
  // protocol is one JSON object per line, answered with one JSON object.
  std::optional<std::string> compositorCommand(
      std::string_view command, const std::vector<std::string>& args, std::string* error
  ) {
    const std::string path = compositorSocketPath();
    if (path.empty()) {
      *error = "cannot find the canopywc socket (is the compositor running?)";
      return std::nullopt;
    }
    const int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
      *error = "failed to create a socket";
      return std::nullopt;
    }
    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;
    if (path.size() >= sizeof(addr.sun_path)) {
      *error = "socket path too long";
      close(fd);
      return std::nullopt;
    }
    path.copy(addr.sun_path, path.size());
    if (connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) < 0) {
      *error = "cannot connect to the canopywc socket (is the compositor running?)";
      close(fd);
      return std::nullopt;
    }

    std::string request = "{\"cmd\":\"";
    request += command;
    request += "\"";
    if (!args.empty()) {
      request += ",\"args\":[";
      for (size_t i = 0; i < args.size(); ++i) {
        if (i != 0) {
          request += ",";
        }
        request += "\"";
        for (const char c : args[i]) {
          if (c == '"' || c == '\\') {
            request += '\\';
          }
          request += c;
        }
        request += "\"";
      }
      request += "]";
    }
    request += "}\n";

    size_t sent = 0;
    while (sent < request.size()) {
      const ssize_t written = send(fd, request.data() + sent, request.size() - sent, MSG_NOSIGNAL);
      if (written <= 0) {
        *error = "failed to send the request";
        close(fd);
        return std::nullopt;
      }
      sent += static_cast<size_t>(written);
    }

    std::string reply;
    char chunk[4096];
    while (true) {
      const ssize_t n = recv(fd, chunk, sizeof(chunk), 0);
      if (n <= 0) {
        break;
      }
      reply.append(chunk, static_cast<size_t>(n));
    }
    close(fd);

    if (reply.empty()) {
      *error = "empty reply from the compositor";
      return std::nullopt;
    }
    if (reply.back() == '\n') {
      reply.pop_back();
    }
    // The reply is {"ok": ...} or {"err": "..."}. Only the error case needs
    // parsing here; the caller prints the ok payload as it came.
    if (reply.find("\"err\"") != std::string::npos) {
      *error = reply;
      return std::nullopt;
    }
    return reply;
  }

  // ── Wayland state ─────────────────────────────────────────────────────────
  struct Capture {
    wl_output* output = nullptr;
    std::string wantedOutput;
    std::string label;
    ext_image_capture_source_v1* source = nullptr;
    ext_image_copy_capture_session_v1* session = nullptr;
    ext_image_copy_capture_frame_v1* frame = nullptr;
    wl_buffer* buffer = nullptr;
    void* pixels = MAP_FAILED;
    size_t pixelsSize = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t bufferWidth = 0;
    uint32_t bufferHeight = 0;
    uint32_t format = 0;
    uint32_t frames = 0;
    uint32_t damage = 0;
    bool started = false;
    bool stopped = false;
    uint32_t frameLimit = 0;
  };

  struct State {
    wl_display* display = nullptr;
    wl_registry* registry = nullptr;
    wl_shm* shm = nullptr;
    wl_seat* seat = nullptr;
    ext_output_image_capture_source_manager_v1* sourceManager = nullptr;
    ext_image_copy_capture_manager_v1* copyManager = nullptr;
    zwlr_virtual_pointer_manager_v1* virtualPointerManager = nullptr;
    zwp_virtual_keyboard_manager_v1* virtualKeyboardManager = nullptr;
    zwlr_virtual_pointer_v1* virtualPointer = nullptr;
    zwp_virtual_keyboard_v1* virtualKeyboard = nullptr;
    Capture capture;
    bool done = false;
  } state;

  void requestFrame(Capture& capture);

  void frameTransform(void*, ext_image_copy_capture_frame_v1*, uint32_t) {}
  void frameDamage(void* data, ext_image_copy_capture_frame_v1*, int32_t, int32_t, int32_t, int32_t) {
    static_cast<Capture*>(data)->damage++;
  }
  void framePresentationTime(void*, ext_image_copy_capture_frame_v1*, uint32_t, uint32_t, uint32_t) {}
  void frameReady(void* data, ext_image_copy_capture_frame_v1* frame) {
    auto& capture = *static_cast<Capture*>(data);
    capture.frames++;
    std::println(
        "frame {} {} damage {} size {}x{}", capture.label, capture.frames, capture.damage, capture.width,
        capture.height
    );
    std::fflush(stdout);
    ext_image_copy_capture_frame_v1_destroy(frame);
    capture.frame = nullptr;
    if (capture.frameLimit != 0 && capture.frames >= capture.frameLimit) {
      state.done = true;
      return;
    }
    requestFrame(capture);
  }
  void frameFailed(void* data, ext_image_copy_capture_frame_v1* frame, uint32_t reason) {
    auto& capture = *static_cast<Capture*>(data);
    std::println(stderr, "capture failed: reason {}", reason);
    ext_image_copy_capture_frame_v1_destroy(frame);
    capture.frame = nullptr;
    if (reason == EXT_IMAGE_COPY_CAPTURE_FRAME_V1_FAILURE_REASON_STOPPED) {
      capture.stopped = true;
      state.done = true;
      return;
    }
    requestFrame(capture);
  }
  constexpr ext_image_copy_capture_frame_v1_listener kFrameListener = {
      .transform = frameTransform,
      .damage = frameDamage,
      .presentation_time = framePresentationTime,
      .ready = frameReady,
      .failed = frameFailed,
  };

  void createBuffer(Capture& capture) {
    if (state.shm == nullptr || capture.width == 0 || capture.height == 0
        || (capture.buffer != nullptr && capture.bufferWidth == capture.width && capture.bufferHeight == capture.height)) {
      return;
    }
    if (capture.buffer != nullptr) {
      wl_buffer_destroy(capture.buffer);
      if (capture.pixels != MAP_FAILED) {
        munmap(capture.pixels, capture.pixelsSize);
        capture.pixels = MAP_FAILED;
      }
    }
    const int stride = static_cast<int>(capture.width) * 4;
    const size_t size = static_cast<size_t>(stride) * capture.height;
    const int fd = memfd_create("canopy-stream-buffer", MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, static_cast<off_t>(size)) != 0) {
      std::println(stderr, "failed to allocate a capture buffer");
      std::exit(1);
    }
    capture.pixels = mmap(nullptr, size, PROT_READ, MAP_SHARED, fd, 0);
    capture.pixelsSize = size;
    if (capture.pixels == MAP_FAILED) {
      std::println(stderr, "failed to map the capture buffer");
      std::exit(1);
    }
    wl_shm_pool* pool = wl_shm_create_pool(state.shm, fd, static_cast<int>(size));
    capture.buffer = wl_shm_pool_create_buffer(
        pool, 0, static_cast<int>(capture.width), static_cast<int>(capture.height), stride,
        capture.format != 0 ? capture.format : static_cast<uint32_t>(WL_SHM_FORMAT_ARGB8888)
    );
    wl_shm_pool_destroy(pool);
    close(fd);
    capture.bufferWidth = capture.width;
    capture.bufferHeight = capture.height;
  }

  void requestFrame(Capture& capture) {
    if (capture.stopped || capture.session == nullptr || capture.buffer == nullptr || capture.frame != nullptr) {
      return;
    }
    capture.damage = 0;
    capture.frame = ext_image_copy_capture_session_v1_create_frame(capture.session);
    ext_image_copy_capture_frame_v1_add_listener(capture.frame, &kFrameListener, &capture);
    ext_image_copy_capture_frame_v1_attach_buffer(capture.frame, capture.buffer);
    ext_image_copy_capture_frame_v1_capture(capture.frame);
  }

  void sessionBufferSize(void* data, ext_image_copy_capture_session_v1*, uint32_t width, uint32_t height) {
    auto& capture = *static_cast<Capture*>(data);
    capture.width = width;
    capture.height = height;
  }
  void sessionShmFormat(void* data, ext_image_copy_capture_session_v1*, uint32_t format) {
    auto& capture = *static_cast<Capture*>(data);
    if (capture.format == 0) {
      capture.format = format;
    }
  }
  void sessionDmabufDevice(void*, ext_image_copy_capture_session_v1*, wl_array*) {}
  void sessionDmabufFormat(void*, ext_image_copy_capture_session_v1*, uint32_t, wl_array*) {}
  void sessionDone(void* data, ext_image_copy_capture_session_v1*) {
    auto& capture = *static_cast<Capture*>(data);
    std::println("capture constraints {}x{}", capture.width, capture.height);
    std::fflush(stdout);
    createBuffer(capture);
    requestFrame(capture);
  }
  void sessionStopped(void* data, ext_image_copy_capture_session_v1*) {
    auto& capture = *static_cast<Capture*>(data);
    capture.stopped = true;
    state.done = true;
    std::println("capture session stopped");
  }
  constexpr ext_image_copy_capture_session_v1_listener kSessionListener = {
      .buffer_size = sessionBufferSize,
      .shm_format = sessionShmFormat,
      .dmabuf_device = sessionDmabufDevice,
      .dmabuf_format = sessionDmabufFormat,
      .done = sessionDone,
      .stopped = sessionStopped,
  };

  void startCapture(Capture& capture) {
    if (capture.started || state.shm == nullptr || state.copyManager == nullptr || state.sourceManager == nullptr
        || capture.output == nullptr) {
      return;
    }
    capture.source = ext_output_image_capture_source_manager_v1_create_source(state.sourceManager, capture.output);
    capture.started = true;
    capture.session = ext_image_copy_capture_manager_v1_create_session(state.copyManager, capture.source, 0);
    ext_image_copy_capture_session_v1_add_listener(capture.session, &kSessionListener, &capture);
    std::println("capture started on {}", capture.label);
    std::fflush(stdout);
  }

  void outputName(void*, wl_output* output, const char* name) {
    if (state.capture.output == nullptr && state.capture.wantedOutput == name) {
      state.capture.output = output;
      state.capture.label = name;
      startCapture(state.capture);
    }
  }
  void outputGeometry(void*, wl_output*, int32_t, int32_t, int32_t, int32_t, int32_t, const char*, const char*, int32_t) {}
  void outputMode(void*, wl_output*, uint32_t, int32_t, int32_t, int32_t) {}
  void outputDone(void*, wl_output*) {}
  void outputScale(void*, wl_output*, int32_t) {}
  void outputDescription(void*, wl_output*, const char*) {}
  constexpr wl_output_listener kOutputListener = {
      .geometry = outputGeometry,
      .mode = outputMode,
      .done = outputDone,
      .scale = outputScale,
      .name = outputName,
      .description = outputDescription,
  };

  void seatCapabilities(void*, wl_seat*, uint32_t) {}
  void seatName(void*, wl_seat*, const char*) {}
  constexpr wl_seat_listener kSeatListener = {.capabilities = seatCapabilities, .name = seatName};

  void registryGlobal(void*, wl_registry* registry, uint32_t name, const char* interface, uint32_t version) {
    const std::string_view iface(interface);
    if (iface == wl_shm_interface.name) {
      state.shm = static_cast<wl_shm*>(wl_registry_bind(registry, name, &wl_shm_interface, 1));
    } else if (iface == wl_seat_interface.name) {
      state.seat = static_cast<wl_seat*>(wl_registry_bind(registry, name, &wl_seat_interface, 1));
      wl_seat_add_listener(state.seat, &kSeatListener, nullptr);
    } else if (iface == wl_output_interface.name) {
      auto* output =
          static_cast<wl_output*>(wl_registry_bind(registry, name, &wl_output_interface, std::min(version, 4U)));
      wl_output_add_listener(output, &kOutputListener, nullptr);
    } else if (iface == ext_output_image_capture_source_manager_v1_interface.name) {
      state.sourceManager = static_cast<ext_output_image_capture_source_manager_v1*>(
          wl_registry_bind(registry, name, &ext_output_image_capture_source_manager_v1_interface, 1)
      );
    } else if (iface == ext_image_copy_capture_manager_v1_interface.name) {
      state.copyManager = static_cast<ext_image_copy_capture_manager_v1*>(
          wl_registry_bind(registry, name, &ext_image_copy_capture_manager_v1_interface, 1)
      );
    } else if (iface == zwlr_virtual_pointer_manager_v1_interface.name) {
      state.virtualPointerManager = static_cast<zwlr_virtual_pointer_manager_v1*>(
          wl_registry_bind(registry, name, &zwlr_virtual_pointer_manager_v1_interface, 1)
      );
    } else if (iface == zwp_virtual_keyboard_manager_v1_interface.name) {
      state.virtualKeyboardManager = static_cast<zwp_virtual_keyboard_manager_v1*>(
          wl_registry_bind(registry, name, &zwp_virtual_keyboard_manager_v1_interface, 1)
      );
    }
  }
  void registryGlobalRemove(void*, wl_registry*, uint32_t) {}
  constexpr wl_registry_listener kRegistryListener = {
      .global = registryGlobal,
      .global_remove = registryGlobalRemove,
  };

  // The virtual keyboard needs a keymap before it can send a key. The system
  // keymap is the right one: it is what the physical keyboard uses, so a
  // streamed key means the same thing as a local one.
  void createVirtualInput() {
    if (state.seat == nullptr) {
      return;
    }
    if (state.virtualPointerManager != nullptr && state.virtualPointer == nullptr) {
      state.virtualPointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(state.virtualPointerManager, state.seat);
    }
    if (state.virtualKeyboardManager != nullptr && state.virtualKeyboard == nullptr) {
      state.virtualKeyboard = zwp_virtual_keyboard_manager_v1_create_virtual_keyboard(state.virtualKeyboardManager, state.seat);
      xkb_context* context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
      xkb_keymap* keymap = context == nullptr ? nullptr : xkb_keymap_new_from_names(context, nullptr, XKB_KEYMAP_COMPILE_NO_FLAGS);
      if (keymap != nullptr) {
        char* text = xkb_keymap_get_as_string(keymap, XKB_KEYMAP_FORMAT_TEXT_V1);
        if (text != nullptr) {
          const size_t size = std::strlen(text);
          const int fd = memfd_create("canopy-stream-keymap", MFD_CLOEXEC);
          if (fd >= 0 && ftruncate(fd, static_cast<off_t>(size + 1)) == 0) {
            void* mapped = mmap(nullptr, size + 1, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
            if (mapped != MAP_FAILED) {
              std::memcpy(mapped, text, size + 1);
              munmap(mapped, size + 1);
              zwp_virtual_keyboard_v1_keymap(state.virtualKeyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd, size + 1);
            }
          }
          if (fd >= 0) {
            close(fd);
          }
          std::free(text);
        }
        xkb_keymap_unref(keymap);
      }
      if (context != nullptr) {
        xkb_context_unref(context);
      }
    }
  }

  struct Options {
    std::string output = "stream";
    std::string mode = "1920x1080@60";
    uint32_t frames = 0;
    bool keepOutput = false;
    // The GameStream HTTP surface and the mDNS advertisement are on by default:
    // running `canopy-stream` with no arguments is what a user does, and a
    // server that only listens when told to is a server Moonlight cannot find.
    // --probe (or --frames) turns them off for the capture-only check.
    bool serve = true;
    uint16_t port = 47989;
  };

  Options parseArgs(int argc, char** argv) {
    Options options;
    for (int i = 1; i < argc; ++i) {
      const std::string_view arg(argv[i]);
      if (arg == "--output" && i + 1 < argc) {
        options.output = argv[++i];
      } else if (arg == "--mode" && i + 1 < argc) {
        options.mode = argv[++i];
      } else if (arg == "--frames" && i + 1 < argc) {
        options.frames = static_cast<uint32_t>(std::strtoul(argv[++i], nullptr, 10));
        options.serve = false;
      } else if (arg == "--keep-output") {
        options.keepOutput = true;
      } else if (arg == "--serve") {
        options.serve = true;
      } else if (arg == "--probe") {
        options.serve = false;
      } else if (arg == "--port" && i + 1 < argc) {
        options.port = static_cast<uint16_t>(std::strtoul(argv[++i], nullptr, 10));
      } else if (arg == "--help" || arg == "-h") {
        std::println(
            "usage: canopy-stream [--serve] [--port 47989] [--output NAME] [--mode WxH@Hz]\n"
            "       canopy-stream --probe [--frames N] [--keep-output]"
        );
        std::exit(0);
      }
    }
    return options;
  }

  // The GameStream HTTP surface runs on its own thread: the Wayland loop owns
  // the main thread and must not block on a client that connects and stalls.
  std::atomic<bool> gStopHttp{false};

  void onSignal(int) {
    gStopHttp.store(true);
    state.done = true;
  }

} // namespace

int main(int argc, char** argv) {
  const Options options = parseArgs(argc, argv);

  state.display = wl_display_connect(nullptr);
  if (state.display == nullptr) {
    std::println(stderr, "canopy-stream: cannot connect to a Wayland display");
    return 1;
  }
  state.registry = wl_display_get_registry(state.display);
  wl_registry_add_listener(state.registry, &kRegistryListener, nullptr);
  wl_display_roundtrip(state.display);
  wl_display_roundtrip(state.display);

  if (state.copyManager == nullptr || state.sourceManager == nullptr) {
    std::println(stderr, "canopy-stream: this compositor does not offer ext-image-copy-capture");
    return 1;
  }

  // The virtual output is the compositor's own, created over its IPC socket at
  // the client's mode. No script, no polling loop: the compositor makes it and
  // the capture session attaches to it by name.
  std::string error;
  if (!compositorCommand("output-create", {options.output, options.mode}, &error).has_value()) {
    std::println(stderr, "canopy-stream: output-create failed: {}", error);
    return 1;
  }
  std::println("virtual output {} created at {}", options.output, options.mode);

  state.capture.wantedOutput = options.output;
  state.capture.frameLimit = options.frames;

  // The output appears in the registry after the compositor creates it, so the
  // roundtrip that delivers the new global has to happen after output-create.
  for (int attempt = 0; attempt < 50 && state.capture.output == nullptr; ++attempt) {
    wl_display_roundtrip(state.display);
  }
  if (state.capture.output == nullptr) {
    std::println(stderr, "canopy-stream: the virtual output never appeared");
    compositorCommand("output-destroy", {options.output}, &error);
    return 1;
  }

  createVirtualInput();
  std::println(
      "virtual input: pointer={} keyboard={}", state.virtualPointer != nullptr ? "yes" : "no",
      state.virtualKeyboard != nullptr ? "yes" : "no"
  );

  // The GameStream HTTP surface. A Moonlight client asks /serverinfo first, then
  // /applist; both are answered from the session that is already running.
  std::thread httpThread;
  std::thread mdnsThread;
  if (options.serve) {
    canopy::stream::ServerInfo info;
    info.hostname = "Canopy";
    info.uniqueId = "canopy-stream";
    // The address a client should connect back to. 127.0.0.1 is what the old
    // build reported, which is why a direct connection from another machine
    // went nowhere.
    info.localIp = canopy::stream::localIpv4Address();
    info.externalPort = options.port;
    info.httpsPort = static_cast<int>(options.port) - 5;
    info.paired = false;
    info.state = "IDLE";
    std::vector<canopy::stream::AppEntry> apps{{.id = 1, .title = "Desktop"}};

    // Pairing state: the server certificate, the PIN and the paired devices all
    // live in the state directory, so a restart does not unpair anything.
    canopy::stream::Pairing pairing;
    std::string pairingError;
    const std::string stateDir = [] {
      const char* xdg = std::getenv("XDG_STATE_HOME");
      const char* home = std::getenv("HOME");
      if (xdg != nullptr && xdg[0] != '\0') {
        return std::string(xdg) + "/canopy/stream";
      }
      if (home != nullptr && home[0] != '\0') {
        return std::string(home) + "/.local/state/canopy/stream";
      }
      return std::string("/tmp/canopy-stream");
    }();
    const bool pairingReady = pairing.loadOrCreate(stateDir, &pairingError);
    if (pairingReady) {
      std::println("pairing PIN: {} (state in {})", pairing.pin(), stateDir);
    } else {
      std::println(stderr, "canopy-stream: pairing unavailable: {}", pairingError);
    }

    const auto handler = canopy::stream::gameStreamHandler(info, apps, pairingReady ? &pairing : nullptr);
    std::signal(SIGINT, onSignal);
    std::signal(SIGTERM, onSignal);
    httpThread = std::thread([handler, port = options.port] {
      std::string httpError;
      if (!canopy::stream::serveHttp(port, handler, [] { return gStopHttp.load(); }, &httpError)) {
        std::println(stderr, "canopy-stream: HTTP server failed: {}", httpError);
      }
    });
    std::println("GameStream HTTP listening on port {} (LocalIP {})", options.port, info.localIp);

    // Advertise the host so Moonlight's "discover" finds it. Without the mDNS
    // record the server is invisible on the LAN and only reachable by typing
    // the address, which is what "the device doesn't show in Moonlight" was.
    mdnsThread = std::thread([port = options.port] {
      std::string mdnsError;
      if (!canopy::stream::advertiseMdns("Canopy", port, [] { return gStopHttp.load(); }, &mdnsError)) {
        std::println(stderr, "canopy-stream: mDNS advertisement failed: {}", mdnsError);
        std::println(stderr, "canopy-stream: the host is still reachable by address on port {}", port);
      }
    });
  }

  while (!state.done && wl_display_dispatch(state.display) != -1) {
  }

  gStopHttp.store(true);
  if (httpThread.joinable()) {
    httpThread.join();
  }
  if (mdnsThread.joinable()) {
    mdnsThread.join();
  }

  std::println("captured {} frames", state.capture.frames);

  if (!options.keepOutput) {
    compositorCommand("output-destroy", {options.output}, &error);
  }
  wl_display_disconnect(state.display);
  return state.capture.frames > 0 ? 0 : 1;
}
