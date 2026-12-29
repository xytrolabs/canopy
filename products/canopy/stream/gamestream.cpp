// gamestream.cpp — the GameStream HTTP surface a Moonlight client talks to.

#include "gamestream.h"

#include "pairing.h"

#include <arpa/inet.h>
#include <cerrno>
#include <cstring>
#include <format>
#include <map>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

namespace canopy::stream {

  namespace {
    // Percent-decodes one query value. Moonlight sends the device name and the
    // certificate hex through the query string, and a device name with a space
    // arrives as %20.
    std::string percentDecode(std::string_view text) {
      std::string out;
      out.reserve(text.size());
      auto digit = [](char c) -> int {
        if (c >= '0' && c <= '9') {
          return c - '0';
        }
        if (c >= 'a' && c <= 'f') {
          return c - 'a' + 10;
        }
        if (c >= 'A' && c <= 'F') {
          return c - 'A' + 10;
        }
        return -1;
      };
      for (size_t i = 0; i < text.size(); ++i) {
        if (text[i] == '%' && i + 2 < text.size()) {
          const int high = digit(text[i + 1]);
          const int low = digit(text[i + 2]);
          if (high >= 0 && low >= 0) {
            out += static_cast<char>((high << 4) | low);
            i += 2;
            continue;
          }
        }
        out += text[i] == '+' ? ' ' : text[i];
      }
      return out;
    }

    std::map<std::string, std::string> parseQuery(std::string_view query) {
      std::map<std::string, std::string> args;
      size_t cursor = 0;
      while (cursor < query.size()) {
        const size_t ampersand = query.find('&', cursor);
        const std::string_view pair = query.substr(
            cursor, ampersand == std::string_view::npos ? std::string_view::npos : ampersand - cursor
        );
        const size_t equals = pair.find('=');
        if (equals != std::string_view::npos) {
          args[std::string(pair.substr(0, equals))] = percentDecode(pair.substr(equals + 1));
        }
        if (ampersand == std::string_view::npos) {
          break;
        }
        cursor = ampersand + 1;
      }
      return args;
    }

    // The /pair dispatcher. Moonlight walks the four phases by sending the same
    // path with a different parameter each time; the phase is implied by which
    // parameter is present, and the server enforces the order.
    std::string handlePair(Pairing& pairing, std::string_view query) {
      const auto args = parseQuery(query);
      const auto uniqueIt = args.find("uniqueid");
      if (uniqueIt == args.end() || uniqueIt->second.empty()) {
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
               "<root status_code=\"400\" status_message=\"Missing uniqueid parameter\"/>\n";
      }
      const std::string& uniqueId = uniqueIt->second;

      const auto phraseIt = args.find("phrase");
      if (phraseIt != args.end() && phraseIt->second == "getservercert") {
        const auto nameIt = args.find("devicename");
        const auto saltIt = args.find("salt");
        const auto certIt = args.find("clientcert");
        return pairing.getServerCert(
            uniqueId, nameIt == args.end() ? "" : nameIt->second, saltIt == args.end() ? "" : saltIt->second,
            certIt == args.end() ? "" : certIt->second
        );
      }
      if (phraseIt != args.end() && phraseIt->second == "pairchallenge") {
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<root status_code=\"200\">\n  <paired>1</paired>\n</root>\n";
      }

      if (const auto it = args.find("clientchallenge"); it != args.end()) {
        return pairing.clientChallenge(uniqueId, it->second);
      }
      if (const auto it = args.find("serverchallengeresp"); it != args.end()) {
        return pairing.serverChallengeResp(uniqueId, it->second);
      }
      if (const auto it = args.find("clientpairingsecret"); it != args.end()) {
        return pairing.clientPairingSecret(uniqueId, it->second);
      }
      return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
             "<root status_code=\"404\" status_message=\"Invalid pairing request\"/>\n";
    }

    std::string xmlEscape(std::string_view text) {
      std::string out;
      out.reserve(text.size());
      for (const char c : text) {
        switch (c) {
        case '&':
          out += "&amp;";
          break;
        case '<':
          out += "&lt;";
          break;
        case '>':
          out += "&gt;";
          break;
        case '"':
          out += "&quot;";
          break;
        case '\'':
          out += "&apos;";
          break;
        default:
          out += c;
          break;
        }
      }
      return out;
    }

    // Reads one HTTP request from `fd`. Returns false when the connection closed
    // or the request was malformed. The body is read when Content-Length says
    // there is one; a Moonlight client sends none for the GETs we serve.
    bool readRequest(int fd, HttpRequest& request) {
      std::string buffer;
      char chunk[4096];
      size_t headerEnd = std::string::npos;
      while (headerEnd == std::string::npos) {
        const ssize_t n = recv(fd, chunk, sizeof(chunk), 0);
        if (n <= 0) {
          return false;
        }
        buffer.append(chunk, static_cast<size_t>(n));
        headerEnd = buffer.find("\r\n\r\n");
        if (buffer.size() > 64 * 1024) {
          return false;
        }
      }

      const std::string head = buffer.substr(0, headerEnd);
      const size_t lineEnd = head.find("\r\n");
      const std::string requestLine = head.substr(0, lineEnd == std::string::npos ? head.size() : lineEnd);
      const size_t firstSpace = requestLine.find(' ');
      const size_t secondSpace = firstSpace == std::string::npos ? std::string::npos : requestLine.find(' ', firstSpace + 1);
      if (firstSpace == std::string::npos || secondSpace == std::string::npos) {
        return false;
      }
      request.method = requestLine.substr(0, firstSpace);
      const std::string target = requestLine.substr(firstSpace + 1, secondSpace - firstSpace - 1);
      const size_t question = target.find('?');
      if (question == std::string::npos) {
        request.path = target;
      } else {
        request.path = target.substr(0, question);
        request.query = target.substr(question + 1);
      }

      // Content-Length, if any. The body follows the header block.
      size_t contentLength = 0;
      size_t cursor = lineEnd == std::string::npos ? head.size() : lineEnd + 2;
      while (cursor < head.size()) {
        const size_t next = head.find("\r\n", cursor);
        const std::string line = head.substr(cursor, next == std::string::npos ? std::string::npos : next - cursor);
        const size_t colon = line.find(':');
        if (colon != std::string::npos) {
          std::string name = line.substr(0, colon);
          for (char& c : name) {
            c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
          }
          if (name == "content-length") {
            contentLength = static_cast<size_t>(std::strtoul(line.c_str() + colon + 1, nullptr, 10));
          }
        }
        if (next == std::string::npos) {
          break;
        }
        cursor = next + 2;
      }

      std::string body = buffer.substr(headerEnd + 4);
      while (body.size() < contentLength) {
        const ssize_t n = recv(fd, chunk, sizeof(chunk), 0);
        if (n <= 0) {
          break;
        }
        body.append(chunk, static_cast<size_t>(n));
      }
      request.body = body.substr(0, contentLength);
      return true;
    }

    void writeAll(int fd, std::string_view data) {
      size_t sent = 0;
      while (sent < data.size()) {
        const ssize_t n = send(fd, data.data() + sent, data.size() - sent, MSG_NOSIGNAL);
        if (n <= 0) {
          return;
        }
        sent += static_cast<size_t>(n);
      }
    }

    const char* statusText(int status) {
      switch (status) {
      case 200:
        return "OK";
      case 400:
        return "Bad Request";
      case 404:
        return "Not Found";
      case 500:
        return "Internal Server Error";
      default:
        return "OK";
      }
    }

    void sendResponse(int fd, const HttpResponse& response) {
      const std::string head = std::format(
          "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", response.status,
          statusText(response.status), response.contentType, response.body.size()
      );
      writeAll(fd, head);
      writeAll(fd, response.body);
    }
  } // namespace

  std::string serverInfoXml(const ServerInfo& info) {
    std::string xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n";
    xml += "<root status_code=\"200\">\n";
    xml += std::format("  <hostname>{}</hostname>\n", xmlEscape(info.hostname));
    xml += std::format("  <appversion>{}</appversion>\n", xmlEscape(info.appVersion));
    xml += std::format("  <GfeVersion>{}</GfeVersion>\n", xmlEscape(info.gfeVersion));
    xml += std::format("  <uniqueid>{}</uniqueid>\n", xmlEscape(info.uniqueId));
    xml += std::format("  <HttpsPort>{}</HttpsPort>\n", info.httpsPort);
    xml += std::format("  <ExternalPort>{}</ExternalPort>\n", info.externalPort);
    xml += std::format("  <mac>{}</mac>\n", xmlEscape(info.mac));
    xml += std::format("  <LocalIP>{}</LocalIP>\n", xmlEscape(info.localIp));
    xml += std::format("  <ServerCodecModeSupport>{}</ServerCodecModeSupport>\n", info.codecModeSupport);
    xml += std::format("  <PairStatus>{}</PairStatus>\n", info.paired ? 1 : 0);
    xml += std::format("  <currentgame>{}</currentgame>\n", info.currentGame);
    xml += std::format("  <state>{}</state>\n", xmlEscape(info.state));
    xml += "</root>\n";
    return xml;
  }

  std::string appListXml(const std::vector<AppEntry>& apps) {
    std::string xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n";
    xml += "<root status_code=\"200\">\n";
    for (const AppEntry& app : apps) {
      xml += "  <App>\n";
      xml += std::format("    <IsHdrSupported>{}</IsHdrSupported>\n", app.hdrSupported ? 1 : 0);
      xml += std::format("    <AppTitle>{}</AppTitle>\n", xmlEscape(app.title));
      xml += std::format("    <ID>{}</ID>\n", app.id);
      xml += "  </App>\n";
    }
    xml += "</root>\n";
    return xml;
  }

  HttpHandler gameStreamHandler(const ServerInfo& info, const std::vector<AppEntry>& apps, Pairing* pairing) {
    return [info, apps, pairing](const HttpRequest& request) -> HttpResponse {
      if (request.path == "/serverinfo") {
        return HttpResponse{.status = 200, .body = serverInfoXml(info)};
      }
      if (request.path == "/applist") {
        return HttpResponse{.status = 200, .body = appListXml(apps)};
      }
      if (request.path == "/pair") {
        if (pairing == nullptr) {
          return HttpResponse{
              .status = 503, .contentType = "text/plain; charset=utf-8", .body = "pairing is not available\n"
          };
        }
        return HttpResponse{.status = 200, .body = handlePair(*pairing, request.query)};
      }
      if (request.path == "/launch" || request.path == "/resume") {
        // A launch is answered with the RTSP URL the client should connect to.
        // The stream itself is not implemented yet, so the answer says so
        // rather than handing back a URL that would fail to connect.
        return HttpResponse{
            .status = 503,
            .contentType = "text/xml; charset=utf-8",
            .body = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
                    "<root status_code=\"503\" status_message=\"streaming is not implemented in this build\"/>\n"
        };
      }
      return HttpResponse{.status = 404, .contentType = "text/plain; charset=utf-8", .body = "not found\n"};
    };
  }

  bool serveHttp(uint16_t port, const HttpHandler& handler, const std::function<bool()>& stop, std::string* error) {
    const int listener = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (listener < 0) {
      *error = std::format("socket: {}", std::strerror(errno));
      return false;
    }
    const int reuse = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons(port);
    if (bind(listener, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) < 0) {
      *error = std::format("bind {}: {}", port, std::strerror(errno));
      close(listener);
      return false;
    }
    if (listen(listener, 16) < 0) {
      *error = std::format("listen: {}", std::strerror(errno));
      close(listener);
      return false;
    }

    while (!stop()) {
      pollfd pfd{.fd = listener, .events = POLLIN, .revents = 0};
      const int ready = poll(&pfd, 1, 250);
      if (ready <= 0) {
        continue;
      }
      const int client = accept4(listener, nullptr, nullptr, SOCK_CLOEXEC);
      if (client < 0) {
        continue;
      }
      HttpRequest request;
      if (readRequest(client, request)) {
        sendResponse(client, handler(request));
      }
      close(client);
    }

    close(listener);
    return true;
  }

} // namespace canopy::stream
