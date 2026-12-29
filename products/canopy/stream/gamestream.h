// gamestream.h — the GameStream HTTP surface a Moonlight client talks to.
//
// A Moonlight client discovers a host by asking it for /serverinfo, then lists
// what it can launch with /applist. Both are plain HTTP on 47989 (and HTTPS on
// 47984, which needs the pairing certificate and is the next step). This file is
// the HTTP server and the two XML documents; pairing, RTSP and the video stream
// are built on top of it.
//
// The server is deliberately small: one thread, one request per connection,
// `Connection: close`. A Moonlight client opens a connection per request, so
// keep-alive buys nothing and a poll loop over many sockets would be more code
// than the protocol needs.

#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <string_view>

namespace canopy::stream {

  class Pairing;

  // What the server tells a client about itself. Filled in from the running
  // session: the hostname, the address the client reached us on, and the
  // codec mask the encoder actually supports.
  struct ServerInfo {
    std::string hostname = "Canopy";
    std::string appVersion = "7.1.431.0";
    std::string gfeVersion = "3.20.4.0";
    std::string uniqueId;
    std::string localIp;
    std::string mac = "00:00:00:00:00:00";
    int httpsPort = 47984;
    int externalPort = 47989;
    // SCM_H264. HEVC and AV1 are added when the encoder supports them.
    int codecModeSupport = 0x00000001;
    bool paired = false;
    int currentGame = 0;
    std::string state = "IDLE";
  };

  // One entry in /applist. The desktop itself is always app 1, which is what
  // "stream the whole desktop" means.
  struct AppEntry {
    int id = 1;
    std::string title = "Desktop";
    bool hdrSupported = false;
  };

  // The XML documents, exposed so they can be tested without a socket.
  std::string serverInfoXml(const ServerInfo& info);
  std::string appListXml(const std::vector<AppEntry>& apps);

  // A parsed HTTP request: the path without its query, and the query parameters
  // as raw key/value pairs (percent-decoding is the caller's business).
  struct HttpRequest {
    std::string method;
    std::string path;
    std::string query;
    std::string body;
  };

  struct HttpResponse {
    int status = 200;
    std::string contentType = "text/xml; charset=utf-8";
    std::string body;
  };

  using HttpHandler = std::function<HttpResponse(const HttpRequest&)>;

  // Serves HTTP on `port` until `stop` returns true. `handler` is called for
  // every request; an unknown path is the handler's to answer with 404.
  //
  // Returns false when the socket could not be bound, with `error` set.
  bool serveHttp(uint16_t port, const HttpHandler& handler, const std::function<bool()>& stop, std::string* error);

  // The GameStream routes: /serverinfo, /applist, /pair, /launch and /resume,
  // with everything else 404. `pairing` may be null, in which case /pair
  // answers 503 - a host with no pairing state cannot pair.
  HttpHandler gameStreamHandler(const ServerInfo& info, const std::vector<AppEntry>& apps, Pairing* pairing = nullptr);

} // namespace canopy::stream
