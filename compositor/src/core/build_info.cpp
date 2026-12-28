#include "core/build_info.h"

#include "canopy_git_revision.h"

#include <filesystem>
#include <fstream>
#include <string>

#ifndef CANOPY_VERSION
#define CANOPY_VERSION "unknown"
#endif

namespace mahogany::build_info {

  namespace {
    // The release a payload carries, read from the VERSION file beside the binary.
    //
    // The revision is stamped at build time from `git describe`, and a payload is
    // built before its release is tagged - so the binary always reported the
    // previous release, with "-dirty" on top. The payload knows its own version:
    // build-shade.sh writes it to VERSION at the root, and the shell tree carries
    // one too. Prefer that, and fall back to the stamped revision when the binary
    // is running from a build directory.
    std::string readReleaseVersion() {
      std::error_code error;
      const std::filesystem::path exe = std::filesystem::read_symlink("/proc/self/exe", error);
      if (error) {
        return {};
      }
      const std::filesystem::path dir = exe.parent_path();
      const std::filesystem::path candidates[] = {
          dir / ".." / "VERSION",
          dir / ".." / "share" / "canopy" / "shade" / "quickshell" / "VERSION",
      };
      for (const auto& candidate : candidates) {
        std::ifstream file(candidate);
        if (!file) {
          continue;
        }
        std::string line;
        std::getline(file, line);
        while (!line.empty() && (line.back() == '\r' || line.back() == ' ' || line.back() == '\t')) {
          line.pop_back();
        }
        // A release version starts with a digit; anything else is not one.
        if (!line.empty() && line.front() >= '0' && line.front() <= '9') {
          return line;
        }
      }
      return {};
    }

    const std::string& releaseVersion() {
      static const std::string value = readReleaseVersion();
      return value;
    }
  } // namespace

  std::string_view version() noexcept { return CANOPY_VERSION; }

  std::string_view revision() noexcept {
    const std::string& release = releaseVersion();
    if (!release.empty()) {
      return release;
    }
    return CANOPY_GIT_REVISION;
  }

} // namespace mahogany::build_info
