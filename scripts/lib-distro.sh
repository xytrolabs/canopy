#!/bin/sh
# lib-distro.sh — the one place that knows what a distribution is called.
#
# Canopy is a desktop environment: a compositor, a native shell, and the
# services around them. Distributions disagree about package names, so this file
# answers three questions:
#
#   canopy_family          which package-manager family is this?
#   canopy_pkgs runtime    what do I install to run Canopy?
#   canopy_pkgs build      what do I need to build Canopy from source?
#   canopy_host_deps       what the *installed package* still needs from the host
#
# Sourced by scripts/install.sh, scripts/deps.sh, scripts/build-release.sh and by
# scripts/canopy-host-deps, which is shipped inside every package so an installed
# machine can ask the same questions the build tree can.
#
#   sh scripts/lib-distro.sh family
#   sh scripts/lib-distro.sh runtime
#   CANOPY_FAMILY=debian sh scripts/lib-distro.sh runtime
#
# Canopy's shell is a native C++ binary with no Qt or GTK dependency, so the
# runtime list is only the compositor, the portals and the system services.

canopy_family() {
    if [ -n "${CANOPY_FAMILY:-}" ]; then
        printf '%s\n' "$CANOPY_FAMILY"
        return
    fi

    _cf_id=""
    _cf_like=""
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release 2>/dev/null || true
        _cf_id="${ID:-}"
        _cf_like="${ID_LIKE:-}"
    fi

    for _cf_c in $_cf_id $_cf_like; do
        case "$_cf_c" in
            arch|cachyos|endeavouros|manjaro|garuda|artix) printf 'arch\n'; return ;;
            fedora|rhel|centos|nobara) printf 'fedora\n'; return ;;
            debian|ubuntu|linuxmint|pop|zorin|elementary|neon) printf 'debian\n'; return ;;
            opensuse*|suse|sles|tumbleweed) printf 'suse\n'; return ;;
        esac
    done

    for _cf_c in pacman dnf apt-get zypper; do
        if command -v "$_cf_c" >/dev/null 2>&1; then
            case "$_cf_c" in
                pacman) printf 'arch\n' ;;
                dnf) printf 'fedora\n' ;;
                apt-get) printf 'debian\n' ;;
                zypper) printf 'suse\n' ;;
            esac
            return
        fi
    done

    printf 'unknown\n'
}

canopy_distro_name() {
    # When the family is forced, the name has to follow it. Otherwise a caller
    # that sets CANOPY_FAMILY=debian to test the Debian path gets Debian package
    # names in a message that says "on CachyOS", which reads like a bug.
    if [ -n "${CANOPY_FAMILY:-}" ]; then
        case "$CANOPY_FAMILY" in
            arch) printf 'Arch Linux\n'; return ;;
            fedora) printf 'Fedora\n'; return ;;
            debian) printf 'Debian\n'; return ;;
            suse) printf 'openSUSE\n'; return ;;
            *) printf '%s\n' "$CANOPY_FAMILY"; return ;;
        esac
    fi
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release 2>/dev/null || true
        printf '%s\n' "${PRETTY_NAME:-${NAME:-unknown}}"
        return
    fi
    printf 'unknown\n'
}

# canopy_product -> canopy | canopy-go
#
# Two desktops ship from this tree and they do not need the same things: Shade
# runs on quickshell, Shade-Go is a native binary with no Qt dependency at all.
# Asking a Canopy-Go install for quickshell is a dependency that does not exist,
# and on every distribution but Arch the package name does not exist either.
#
# The answer comes from the payload's own PRODUCT file, which both builders
# write, so an installed machine answers the same way the build tree does.
canopy_product() {
    # The on-disk marker wins over the environment, deliberately.
    #
    # A running Canopy session exports CANOPY_PRODUCT=canopy, and a user who
    # installs Canopy-Go from a terminal inside that session inherits it. Trusting
    # the variable first made the Canopy-Go installer believe it was installing
    # Shade: it looked for a `canopy` binary the payload does not carry, asked for
    # quickshell, and failed. The payload's own PRODUCT file is the only thing that
    # actually describes what is being installed.
    #
    # The walk starts at CANOPY_PRODUCT_DIR when the caller knows where it lives.
    # That matters because `$0` is the *sourcing* script, not this file: a caller
    # that does `. /path/to/lib-distro.sh` from somewhere unrelated would otherwise
    # walk up from the wrong directory and find another product's marker.
    _cpr_dir="${CANOPY_PRODUCT_DIR:-}"
    if [ -z "$_cpr_dir" ]; then
        _cpr_dir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || printf '.')"
    fi
    # The same script lives at three depths:
    #   <checkout>/scripts/lib-distro.sh              -> <checkout>/PRODUCT
    #   <payload>/scripts/lib-distro.sh               -> <payload>/PRODUCT
    #   <payload>/share/canopy/scripts/lib-distro.sh  -> <payload>/PRODUCT
    # so a fixed number of ".." is wrong for at least one of them.
    _cpr_i=0
    while [ "$_cpr_i" -lt 5 ]; do
        if [ -f "$_cpr_dir/PRODUCT" ]; then
            _cpr_v="$(tr -d ' \t\r\n' < "$_cpr_dir/PRODUCT")"
            [ -n "$_cpr_v" ] && { printf '%s\n' "$_cpr_v"; return; }
        fi
        _cpr_dir="$(dirname "$_cpr_dir")"
        _cpr_i=$((_cpr_i + 1))
    done
    # An installed machine keeps the marker at a fixed path, because the payload
    # it came from has been deleted by then. The product-specific directory is
    # tried before the shared one: the shared path is written by whichever product
    # was installed last, so it can name the other desktop.
    for _cpr_f in \
        /usr/local/share/canopy-go/PRODUCT \
        "${XDG_DATA_HOME:-$HOME/.local/share}/canopy-go/PRODUCT" \
        "$HOME/.local/share/canopy-go/PRODUCT" \
        /usr/local/share/canopy/PRODUCT \
        "${XDG_DATA_HOME:-$HOME/.local/share}/canopy/PRODUCT" \
        "$HOME/.local/share/canopy/PRODUCT"
    do
        if [ -f "$_cpr_f" ]; then
            _cpr_v="$(tr -d ' \t\r\n' < "$_cpr_f")"
            [ -n "$_cpr_v" ] && { printf '%s\n' "$_cpr_v"; return; }
        fi
    done
    # Nothing on disk: an explicit override, then the flagship.
    if [ -n "${CANOPY_PRODUCT:-}" ]; then
        printf '%s\n' "$CANOPY_PRODUCT"
        return
    fi
    printf 'canopy\n'
}

# canopy_pkgs required | optional | runtime | build | shade | mangowc
#
# The lists are split by what a missing package actually costs:
#
#   required   the compositor cannot start without it. Deliberately tiny - the
#              GPU driver stack and the seat daemon - because those are the only
#              things a release payload genuinely cannot carry. Every name here
#              is stable across the distributions that ship it.
#   optional   a feature stops working, the desktop still starts. Portals, the
#              polkit agent, screenshot tools, the network and audio daemons.
#              A wrong name here costs a feature, never the install.
#   runtime    required + optional, for callers that want one list.
#
# Everything else the binaries link against is bundled in the payload's lib/
# (67 libraries in the Shade payload, 133 in Canopy-Go's), so naming wlroots,
# libxkbcommon, libinput, tomlplusplus, sdbus-c++ or libical here would only
# create a way for the install to fail on a distribution that spells them
# differently.
#
# `shade` is the extra the Shade shell needs on top of that. It is empty: the QML
# engine and its Qt6 runtime are bundled in the payload (scripts/bundle-quickshell.sh),
# so there is no package to name on any distribution. The role stays because
# callers ask for it and because a future extra would belong here.
canopy_pkgs() {
    _cp_family="$(canopy_family)"
    _cp_role="${1:-runtime}"

    case "$_cp_family:$_cp_role" in
        # ---------------------------------------------------------------- arch
        arch:required)
            # libseat is provided by seatd on Arch, not by a package called
            # "libseat": naming it directly breaks the install.
            #
            # The icon theme is required for the same reason a font is: the dock, the
            # launcher and the settings app draw application icons by name, and a bare
            # Arch has no theme to resolve them against. They then fall back to
            # placeholder glyphs that are a different size than the slot, which is what
            # "the dock icons are not aligned" looks like on a fresh install.
            #
            # The portal stack is required, not optional: without it every screenshot
            # and screen recording request from an application fails, and the file
            # chooser in a sandboxed app has nowhere to land. xdg-utils is here because
            # the shell opens files and folders through xdg-open by name.
            printf '%s\n' "seatd libdrm mesa adwaita-icon-theme hicolor-icon-theme xdg-utils xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk" ;;
        arch:optional)
            # foot: Mod+Return falls back through alacritty/kitty to a terminal that is
            # actually in the repositories, and a desktop whose "open a terminal" key
            # does nothing reads as broken keybinds rather than as a missing package.
            printf '%s\n' "foot xorg-xwayland pipewire wireplumber networkmanager bluez upower polkit polkit-gnome" ;;
        arch:shade)
            # Empty: the QML engine and its Qt6 runtime travel in the payload. It
            # used to name `quickshell`, which is packaged on Arch and nowhere
            # else - and on Arch it is a different build from the one this release
            # was tested against, so installing it changed the shell's behaviour.
            printf '%s\n' "" ;;
        # Optional second session (beta). Install with: install.sh --with-mangowc
        arch:mangowc)
            printf '%s\n' "mangowm" ;;
        arch:build)
            printf '%s\n' "base-devel meson ninja git wayland wayland-protocols sdbus-cpp libglvnd freetype2 fontconfig cairo pango harfbuzz libxkbcommon glib2 libsecret libsodium pipewire wireplumber polkit pam curl libwebp libjxl libsndfile librsvg libqalculate libxml2 md4c tomlplusplus libical nlohmann-json stb jemalloc" ;;

        # -------------------------------------------------------------- fedora
        fedora:required)
            printf '%s\n' "seatd libdrm mesa-libgbm mesa-libEGL mesa-dri-drivers adwaita-icon-theme hicolor-icon-theme xdg-utils xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr" ;;
        fedora:optional)
            printf '%s\n' "foot xorg-x11-server-Xwayland pipewire wireplumber NetworkManager bluez upower polkit polkit-gnome" ;;
        # Not packaged for Fedora; the caller prints the build-from-source hint.
        fedora:shade)
            printf '\n' ;;
        fedora:build)
            printf '%s\n' "meson gcc-c++ just git wayland-devel wayland-protocols-devel libEGL-devel mesa-libGLES-devel freetype-devel fontconfig-devel cairo-devel pango-devel harfbuzz-devel libxkbcommon-devel glib2-devel libsecret-devel libsodium-devel sdbus-cpp-devel pipewire-devel wireplumber-devel pam-devel polkit-devel libcurl-devel libwebp-devel libjxl-devel libsndfile-devel librsvg2-devel libqalculate-devel libxml2-devel md4c-devel tomlplusplus-devel libical-devel json-devel stb_image_resize2-devel stb_image_write-devel jemalloc-devel" ;;
        # MangoWC is not packaged for this family; build it from source.
        fedora:mangowc)
            printf '\n' ;;

        # -------------------------------------------------------------- debian
        debian:required)
            # libgl1-mesa-dri is the actual GL driver. Without it libEGL loads and
            # then finds no driver, which looks exactly like a broken compositor.
            printf '%s\n' "seatd libdrm2 libgbm1 libegl1 libgl1-mesa-dri adwaita-icon-theme hicolor-icon-theme xdg-utils xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr" ;;
        debian:optional)
            # polkit-gnome does not exist in Debian. The agent was
            # policykit-1-gnome until bullseye and is gone since; lxpolkit is the
            # one that is actually in the archive, and it is a polkit agent like
            # any other. Naming the Arch package here is what made a Debian
            # install fail with "Unable to locate package polkit-gnome".
            printf '%s\n' "foot xwayland pipewire wireplumber network-manager bluez upower polkitd lxpolkit" ;;
        # Not packaged for Debian or Ubuntu; the caller prints the build hint.
        debian:shade)
            printf '\n' ;;
        debian:build)
            printf '%s\n' "build-essential meson ninja-build just git libwayland-dev wayland-protocols libegl-dev libgles-dev libfreetype-dev libfontconfig-dev libcairo2-dev libpango1.0-dev libharfbuzz-dev libxkbcommon-dev libglib2.0-dev libsecret-1-dev libsodium-dev libsdbus-c++-dev libpipewire-0.3-dev libwireplumber-0.5-dev libpam0g-dev libpolkit-agent-1-dev libpolkit-gobject-1-dev libcurl4-openssl-dev libwebp-dev libjxl-dev libsndfile1-dev librsvg2-dev libqalculate-dev libxml2-dev libmd4c-dev libtomlplusplus-dev libical-dev nlohmann-json3-dev libstb-dev libjemalloc-dev" ;;
        debian:mangowc)
            printf '\n' ;;

        # ---------------------------------------------------------------- suse
        suse:required)
            # openSUSE has renamed the Mesa driver package more than once; both
            # spellings are listed and the filter keeps whichever exists.
            printf '%s\n' "seatd libdrm2 libgbm1 Mesa-libEGL1 Mesa-dri-drivers Mesa-dri adwaita-icon-theme hicolor-icon-theme xdg-utils xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr" ;;
        suse:optional)
            printf '%s\n' "foot xwayland pipewire wireplumber NetworkManager bluez upower polkit polkit-gnome" ;;
        # Not packaged for openSUSE; the caller prints the build hint.
        suse:shade)
            printf '\n' ;;
        suse:build)
            printf '%s\n' "meson gcc-c++ just git wayland-devel wayland-protocols-devel Mesa-libEGL-devel Mesa-libGLESv2-devel freetype2-devel fontconfig-devel cairo-devel pango-devel harfbuzz-devel libxkbcommon-devel glib2-devel libsecret-devel libsodium-devel sdbus-cpp-devel pipewire-devel wireplumber-devel pam-devel polkit-devel libcurl-devel libwebp-devel libjxl-devel libsndfile-devel librsvg-devel libqalculate-devel libxml2-devel md4c-devel tomlplusplus-devel libical-devel nlohmann_json-devel stb-devel jemalloc-devel" ;;
        # MangoWC is not packaged for this family; build it from source.
        suse:mangowc)
            printf '\n' ;;

        # ------------------------------------------------------------- runtime
        *:runtime)
            _cp_req="$(canopy_pkgs required)"
            _cp_opt="$(canopy_pkgs optional)"
            printf '%s %s\n' "$_cp_req" "$_cp_opt" | tr -s ' ' | sed 's/^ *//; s/ *$//' ;;

        *)
            printf '\n' ;;
    esac
}

# canopy_pkgs_available LIST -> the subset this distribution actually carries.
#
# `apt-get install -y a b c` fails as a whole when any one name is unknown, and
# `dnf install --skip-unavailable` silently drops the unknown ones and then
# reports success. Both are wrong for an installer: the first refuses to install
# anything, the second claims it did. Filter first, install what is left, and let
# the caller say what was skipped.
canopy_pkgs_available() {
    _ca_family="$(canopy_family)"
    for _ca_pkg in $1; do
        case "$_ca_family" in
            arch)
                command -v pacman >/dev/null 2>&1 || { printf '%s\n' "$_ca_pkg"; continue; }
                pacman -Si "$_ca_pkg" >/dev/null 2>&1 && printf '%s\n' "$_ca_pkg" ;;
            fedora)
                command -v dnf >/dev/null 2>&1 || { printf '%s\n' "$_ca_pkg"; continue; }
                dnf -q info "$_ca_pkg" >/dev/null 2>&1 && printf '%s\n' "$_ca_pkg" ;;
            debian)
                command -v apt-cache >/dev/null 2>&1 || { printf '%s\n' "$_ca_pkg"; continue; }
                # `apt-cache show` misses virtual packages that a real package
                # Provides (e.g. a name that only exists as a Provides:). Ask the
                # resolver instead when the cheap check says no.
                if apt-cache show "$_ca_pkg" >/dev/null 2>&1; then
                    printf '%s\n' "$_ca_pkg"
                elif apt-cache showpkg "$_ca_pkg" 2>/dev/null | grep -q '^Reverse Provides:'; then
                    printf '%s\n' "$_ca_pkg"
                fi ;;
            suse)
                command -v zypper >/dev/null 2>&1 || { printf '%s\n' "$_ca_pkg"; continue; }
                zypper -q info "$_ca_pkg" >/dev/null 2>&1 && printf '%s\n' "$_ca_pkg" ;;
            *)
                printf '%s\n' "$_ca_pkg" ;;
        esac
    done
}

# canopy_pkg_install LIST [sudo-prefix] -> install what can be installed.
#
# The package managers disagree about what one bad name does:
#
#   apt-get install -y a b c   refuses the whole transaction
#   dnf install -y a b c       fails the transaction
#   zypper install -y a b c    fails the transaction
#   pacman -S --needed a b c   fails the transaction
#
# So a single name a distribution spells differently - polkit-gnome on Debian,
# quickshell anywhere but Arch - takes the entire install down with it, including
# the packages that would have worked. That is exactly how a Debian unstable
# install ended with nothing installed and no desktop.
#
# This tries the batch first (one transaction, one dependency resolution, and the
# output a user expects to see), then falls back to one package at a time so a bad
# name costs that name and nothing else. Returns 0 when everything went in, 1 when
# something did not - the caller decides whether that is fatal.
# canopy_pkg_refresh — make the package metadata usable, once.
#
# Not the same as "update the system": every family here is refreshed, never upgraded,
# and pacman is only synced when its database is empty, so a maintained Arch is never
# given a partial upgrade. This exists because `pacman -S` on a freshly installed Arch
# fails every name with "database file for 'core' does not exist", and the installer
# reported that as "target not found" for all sixteen of Canopy's dependencies - a
# completely misleading message for a machine that simply had never synced.
canopy_pkg_refresh() {
    _cr_sudo="${1:-}"
    case "$(canopy_family)" in
        arch)
            [ -s /var/lib/pacman/sync/core.db ] && return 0
            $_cr_sudo pacman -Sy --noconfirm >/dev/null 2>&1 || true ;;
        fedora) $_cr_sudo dnf -q makecache >/dev/null 2>&1 || true ;;
        debian) $_cr_sudo apt-get update >/dev/null 2>&1 || true ;;
        suse)   $_cr_sudo zypper -q refresh >/dev/null 2>&1 || true ;;
        *) return 1 ;;
    esac
    return 0
}

canopy_pkg_install() {
    _ci_pkgs="$(printf '%s' "$1" | tr -s ' ' | sed 's/^ *//; s/ *$//')"
    _ci_sudo="${2:-}"
    [ -n "$_ci_pkgs" ] || return 0

    # Resolved once: canopy_family re-reads /etc/os-release, and the fallback
    # below calls this once per package.
    _ci_family="$(canopy_family)"

    canopy_pkg_refresh "$_ci_sudo" || true

    _ci_run() {
        case "$_ci_family" in
            arch)   $_ci_sudo pacman -S --needed --noconfirm "$@" ;;
            fedora) $_ci_sudo dnf install -y "$@" ;;
            debian) $_ci_sudo apt-get install -y "$@" ;;
            suse)   $_ci_sudo zypper install -y "$@" ;;
            *) return 1 ;;
        esac
    }

    # One transaction first. Its output is shown, because this is the normal path
    # and a silent two-minute pause reads like a hang.
    # shellcheck disable=SC2086
    if _ci_run $_ci_pkgs; then
        return 0
    fi

    # The batch failed. Find out which names are the problem and install the rest
    # one by one, so one wrong name cannot cost the whole desktop. Output is
    # captured here: the batch already printed the error, and twenty more copies
    # of it would bury the summary.
    printf 'canopy: the batch install failed; retrying one package at a time\n' >&2
    _ci_failed=""
    _ci_ok=0
    for _ci_pkg in $_ci_pkgs; do
        # shellcheck disable=SC2086
        if _ci_run "$_ci_pkg" >/dev/null 2>&1; then
            _ci_ok=$((_ci_ok + 1))
        else
            _ci_failed="$_ci_failed $_ci_pkg"
        fi
    done
    if [ -n "$_ci_failed" ]; then
        printf 'canopy: installed %s package(s); could not install:%s\n' \
            "$_ci_ok" "$_ci_failed" >&2
        return 1
    fi
    printf 'canopy: installed %s package(s)\n' "$_ci_ok" >&2
    return 0
}

# canopy_host_deps — what an *installed* package still needs from the host.
#
# This is the list xpkg's own `deps` field cannot express. Verified against the
# client (willow-de/scripts/xpkg, install_one): `deps` names other xpkg packages
# and a name the repository does not carry is fatal -
#     "canopy needs 'quickshell', which the repository does not carry"
# - so putting distribution package names there would break the install instead of
# declaring anything. Host packages stay the distribution's business; this table is
# how Canopy states which ones it needs and what to say when they are absent.
#
# Format, one dependency per line, pipe separated:
#
#   level | command | arch | fedora | debian | suse | why
#
# `command` is the program checked with `command -v` - the thing whose absence
# actually changes behaviour. Package names are only used to build the install
# command, so a wrong name is a wrong hint, never a wrong diagnosis.
#
# A family field may list several names separated by commas, in preference
# order. The first one the distribution actually carries is used. That is how a
# package that was renamed or dropped gets covered without a per-release edit:
# Debian's polkit agent has been policykit-1-gnome, then polkit-gnome, and is
# now lxpolkit, and only one of those exists at a time.
#
#   required     the desktop is not usable without it
#   recommended  installed, everything works; missing, one feature is missing
canopy_host_deps() {
    # No quickshell row. The QML engine and its Qt6 runtime are inside the payload
    # (scripts/bundle-quickshell.sh), so there is nothing for the host to provide
    # and no package name to get wrong - which is what made a Canopy install fail
    # on every distribution but Arch. The row that used to be here named
    # `quickshell`, a package that exists only on Arch and is a different build
    # from the one this release was tested against.
    printf '%s\n' \
        "required|dbus-daemon|dbus|dbus-daemon|dbus|dbus-1|the session bus every service the shell talks to lives on" \
        "required|xdg-open|xdg-utils|xdg-utils|xdg-utils|xdg-utils|opening files, folders and links; Mod+E and every \\"open\\" in the desktop use it" \
        "recommended|Xwayland|xorg-xwayland|xorg-x11-server-Xwayland|xwayland|xwayland|X11 application support" \
        "recommended|nmcli|networkmanager|NetworkManager|network-manager|NetworkManager|network status, Wi-Fi and VPN" \
        "recommended|bluetoothctl|bluez|bluez|bluez|bluez|Bluetooth" \
        "recommended|pipewire|pipewire|pipewire|pipewire|pipewire|audio playback and capture" \
        "recommended|wireplumber|wireplumber|wireplumber|wireplumber|wireplumber|audio session policy; sound is silent without it" \
        "recommended|upower|upower|upower|upower|upower|battery state" \
        "recommended|pkexec|polkit|polkit|lxpolkit,polkit-1-auth-agent,policykit-1-gnome|polkit|administrator prompts from the desktop" \
        "recommended|foot|foot|foot|foot|foot|a terminal for Mod+Return; any terminal already installed wins" \
        "required|xdg-desktop-portal|xdg-desktop-portal|xdg-desktop-portal|xdg-desktop-portal|xdg-desktop-portal|every screenshot, screen recording and file dialog a sandboxed application asks for" \
        "required|xdg-desktop-portal-wlr|xdg-desktop-portal-wlr|xdg-desktop-portal-wlr|xdg-desktop-portal-wlr|xdg-desktop-portal-wlr|the compositor side of those portals; without it screenshots fail" \
        "recommended|xdg-desktop-portal-gtk|xdg-desktop-portal-gtk|xdg-desktop-portal-gtk|xdg-desktop-portal-gtk|xdg-desktop-portal-gtk|the file chooser, OpenURI and settings portals that need no compositor support" \
        "required|update-desktop-database|desktop-file-utils|desktop-file-utils|desktop-file-utils|desktop-file-utils|the dock, launcher and file dialogs read the application database it builds"
}

# canopy_host_field FAMILY LINE -> the package name for that family.
# Kept next to the table so the field order is stated once.
#
# A comma list is resolved to the one name this distribution actually carries, so
# a package that was renamed (Debian's polkit agent) still produces a command that
# works. An empty field means "no package here" - quickshell outside Arch - and is
# returned as empty so the caller can print a build hint instead of a command that
# would fail.
canopy_host_pkg_for() {
    case "$1" in
        arch) canopy_pkg_first_available "$3" ;;
        fedora) canopy_pkg_first_available "$4" ;;
        debian) canopy_pkg_first_available "$5" ;;
        suse) canopy_pkg_first_available "$6" ;;
        *) canopy_pkg_first_available "$3" ;;
    esac
}

# canopy_qs_pkg -> the quickshell package name, or empty where there is none.
#
# Always empty now: the engine is bundled, so no distribution package is ever
# asked for. Kept because canopy-host-deps and the install hook call it, and an
# empty answer is the correct one.
canopy_qs_pkg() {
    printf '\n'
}

# canopy_runtime_pkgs -> the packages the compositor needs from the *system* and that
# cannot travel in the payload.
#
# The table below is probed by program name, which works for anything Canopy spawns.
# It cannot see a GPU driver: Mesa's drivers are files, not commands, and a desktop
# with no driver starts, draws nothing and looks broken. These are the names for
# that layer. They are returned as-is; the caller installs them alongside whatever
# the checker reported, so a fresh system gets a compositor that can actually
# create a GL context.
canopy_runtime_pkgs() {
    canopy_pkgs required
}

# canopy_pkg_first_available "a,b,c" -> the first name this distribution carries.
#
# A comma list is a rename history, not a set: exactly one of the names exists on
# a given release. When nothing can be checked (no package manager, unknown
# family) the first name is returned, because a hint that names the modern
# package is more useful than no hint at all.
canopy_pkg_first_available() {
    _fa_list="$1"
    case "$_fa_list" in
        *,*) ;;
        *) printf '%s\n' "$_fa_list"; return 0 ;;
    esac
    _fa_old_ifs="$IFS"
    IFS=','
    for _fa_name in $_fa_list; do
        IFS="$_fa_old_ifs"
        if canopy_pkg_available "$_fa_name"; then
            printf '%s\n' "$_fa_name"
            return 0
        fi
        IFS=','
    done
    IFS="$_fa_old_ifs"
    printf '%s\n' "${_fa_list%%,*}"
}

# canopy_host_pkgs [required|recommended|all] -> package names, deduplicated.
canopy_host_pkgs() {
    _hp_want="${1:-all}"
    _hp_family="$(canopy_family)"
    canopy_host_deps | while IFS='|' read -r _hp_level _hp_cmd _hp_arch _hp_fedora _hp_debian _hp_suse _hp_why; do
        [ -n "$_hp_level" ] || continue
        if [ "$_hp_want" != "all" ] && [ "$_hp_level" != "$_hp_want" ]; then
            continue
        fi
        _hp_name="$(canopy_host_pkg_for "$_hp_family" "$_hp_level" "$_hp_arch" "$_hp_fedora" "$_hp_debian" "$_hp_suse")"
        canopy_pkg_first_available "$_hp_name"
    done
}

canopy_install_cmd() {
    case "$(canopy_family)" in
        arch) printf 'pacman -S --needed --noconfirm\n' ;;
        fedora) printf 'dnf install -y\n' ;;
        debian) printf 'apt-get install -y\n' ;;
        suse) printf 'zypper install -y\n' ;;
        *) printf '\n' ;;
    esac
}

canopy_install_hint() {
    _ih_role="${1:-runtime}"
    _ih_pkgs="$(canopy_pkgs "$_ih_role")"
    if [ -z "$_ih_pkgs" ]; then
        case "$_ih_role" in
            shade)
                printf '# nothing to install: the QML engine ships inside the payload\n' ;;
            mangowc)
                printf '# mangowc is not packaged for %s; build it from source:\n' "$(canopy_family)"
                printf '#   https://github.com/mangowm/mango\n' ;;
            *)
                printf '# no package list for %s on %s\n' "$_ih_role" "$(canopy_family)" ;;
        esac
        return 0
    fi
    # Only names this distribution carries, so the command can be pasted as-is.
    _ih_pkgs="$(canopy_pkgs_available "$_ih_pkgs" | tr '\n' ' ')"
    _ih_pkgs="$(printf '%s' "$_ih_pkgs" | tr -s ' ' | sed 's/^ *//; s/ *$//')"
    [ -n "$_ih_pkgs" ] || {
        printf '# no %s packages for %s\n' "$_ih_role" "$(canopy_family)"
        return 0
    }
    case "$(canopy_family)" in
        arch) printf 'sudo pacman -S --needed %s\n' "$_ih_pkgs" ;;
        fedora) printf 'sudo dnf install %s\n' "$_ih_pkgs" ;;
        debian) printf 'sudo apt-get install %s\n' "$_ih_pkgs" ;;
        suse) printf 'sudo zypper install %s\n' "$_ih_pkgs" ;;
        *) printf '# unknown distribution: install these yourself: %s\n' "$_ih_pkgs" ;;
    esac
}

# canopy_pkg_available NAME -> 0 available, 1 not, 2 cannot tell
canopy_pkg_available() {
    _pa_pkg="$1"
    case "$(canopy_family)" in
        arch)
            command -v pacman >/dev/null 2>&1 || return 2
            pacman -Si "$_pa_pkg" >/dev/null 2>&1 && return 0
            pacman -Q "$_pa_pkg" >/dev/null 2>&1 && return 0
            return 1 ;;
        fedora)
            command -v dnf >/dev/null 2>&1 || return 2
            rpm -q "$_pa_pkg" >/dev/null 2>&1 && return 0
            dnf -q info "$_pa_pkg" >/dev/null 2>&1 && return 0
            return 1 ;;
        debian)
            command -v apt-cache >/dev/null 2>&1 || return 2
            dpkg -s "$_pa_pkg" >/dev/null 2>&1 && return 0
            apt-cache show "$_pa_pkg" >/dev/null 2>&1 && return 0
            return 1 ;;
        *) return 2 ;;
    esac
}

# True only when the package is INSTALLED on this machine.
# canopy_pkg_available() answers a different question ("is it in the repo?"),
# which is true on a fresh install that has none of the packages yet.
canopy_pkg_installed() {
    _pi_pkg="$1"
    case "$(canopy_family)" in
        arch)
            command -v pacman >/dev/null 2>&1 || return 1
            pacman -Q "$_pi_pkg" >/dev/null 2>&1 ;;
        fedora)
            command -v rpm >/dev/null 2>&1 || return 1
            rpm -q "$_pi_pkg" >/dev/null 2>&1 ;;
        debian)
            command -v dpkg >/dev/null 2>&1 || return 1
            dpkg -s "$_pi_pkg" >/dev/null 2>&1 ;;
        suse)
            command -v rpm >/dev/null 2>&1 || return 1
            rpm -q "$_pi_pkg" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

# Best icon theme present, so Qt/GTK never point at a theme we do not have.
canopy_icon_theme() {
    for _it_t in kora Win11-black Win11-black-dark McMojave-circle Papirus Papirus-Dark breeze breeze-dark Adwaita hicolor; do
        for _it_d in "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/share/icons /usr/local/share/icons; do
            if [ -d "$_it_d/$_it_t" ]; then
                printf '%s\n' "$_it_t"
                return
            fi
        done
    done
    printf 'hicolor\n'
}

# Best cursor theme present.
canopy_cursor_theme() {
    for _ct_t in Bibata-Modern-Ice breeze_cursors Adwaita default; do
        for _ct_d in "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/share/icons; do
            if [ -d "$_ct_d/$_ct_t/cursors" ]; then
                printf '%s\n' "$_ct_t"
                return
            fi
        done
    done
    printf 'Adwaita\n'
}

# ---------------------------------------------------------------------- CLI ---
if [ "${0##*/}" = "lib-distro.sh" ]; then
    case "${1:-}" in
        family)   canopy_family ;;
        name)     canopy_distro_name ;;
        product)  canopy_product ;;
        required) canopy_pkgs required ;;
        optional) canopy_pkgs optional ;;
        runtime)  canopy_pkgs runtime ;;
        build)    canopy_pkgs build ;;
        shade)    canopy_pkgs shade ;;
        mangowc)  canopy_pkgs mangowc ;;
        hint)     canopy_install_hint "${2:-runtime}" ;;
        theme)    canopy_icon_theme ;;
        cursor)   canopy_cursor_theme ;;
        available) canopy_pkg_available "${2:?package name}" ;;
        installed) canopy_pkg_installed "${2:?package name}" ;;
        *) printf 'usage: %s {family|name|product|required|optional|runtime|build|shade|mangowc|hint [role]|theme|cursor|available PKG|installed PKG}\n' "$0" >&2; exit 2 ;;
    esac
fi