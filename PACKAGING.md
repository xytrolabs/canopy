# Packaging Canopy

Notes for packagers, and for rebuilding the packages Canopy publishes itself.

Canopy is a desktop environment, not a shell that sits on someone else's
compositor: the package must carry the **shell** (`canopy`), the **compositor**
(`canopywc`), the **session helper** (`canopy-session`), the **asset bundle**, and
the **desktop/portal/session entries**. A package with only the binary produces a
desktop that starts and draws nothing.

## Two ways to ship Canopy

| | `scripts/build-release.sh` | `scripts/build-package.sh` |
| --- | --- | --- |
| Output | one self-extracting `.run` | `.pkg.tar.zst` |
| For | machines with nothing installed | distro-managed systems |
| Libraries | **bundled** (134 `.so`, `$ORIGIN` rpath) | **system**, via `depends=()` |
| Upgrades | re-run the installer | `pacman -Syu` |
| Owner of files | nobody, so pacman cannot see it | pacman |

They are not alternatives for the same user. The payload exists so a machine with
a bare base install can run Canopy; the package exists so a machine that already
uses its distribution's libraries gets a properly owned, upgradable desktop.

**Do not repack the payload into a distro package.** The payload's bundled
libraries are tied to the machine that built them. A payload built on an NVIDIA
system carries an NVIDIA-configured `libglvnd`, and on an Intel machine the shell
loads, finds no usable GPU driver, and renders a black screen with nothing but the
compositor's keybind cheatsheet. Build from source instead; that is what links the
libraries the target distro actually ships.

## Build a package

```sh
sh scripts/build-package.sh              # build only
sh scripts/build-package.sh --publish    # build, then repo-add
```

The script reads `VERSION`, builds both Meson projects at `--prefix=/usr`, and
runs `makepkg`. `--publish` copies the package into the `[willow]` pacman
repository and refreshes its database.

`pkgver` always comes from `VERSION`. It is not cosmetic: pacman upgrades by
comparing versions, so a package that keeps one number never updates, however
often it is rebuilt. If you need to re-publish a packaging fix without changing
the source version, bump the release number:

```sh
CANOPY_PKGREL=2 sh scripts/build-package.sh --publish
```

A new file name is required rather than merely polite, because the repository is
served through a CDN that caches `*.pkg.tar.zst`. Replacing a published name means
clients fetch the cached copy and fail the checksum check.

## What the package installs

```text
usr/bin/canopy                     the shell
usr/bin/canopywc                   the compositor (Mahogany)
usr/bin/canopy-session             session entry point, what a display manager runs
usr/bin/canopy-screenshot
usr/bin/canopy-update              runs `pacman -Syu`
usr/share/canopy/assets/           REQUIRED at runtime (fonts, glyphs, translations, templates)
usr/share/canopy/effects/          GLSL effect gallery; examples to copy, not auto-loaded
usr/share/applications/dev.canopy.Canopy.desktop
usr/share/applications/dev.canopy.Canopy.Annotator.desktop
usr/share/icons/hicolor/scalable/apps/canopy.svg
usr/share/fonts/canopy/            Space Grotesk, Inter, JetBrains Mono
usr/share/wayland-sessions/<product>.desktop
                                   canopy.desktop for Canopy, canopy-go.desktop for
                                   Canopy-Go: the name follows $PRODUCT so both can
                                   be listed by one display manager
usr/share/xdg-desktop-portal/canopy-portals.conf
etc/xdg/canopy/config.toml         shell defaults      (backup=)
etc/xdg/canopy/compositor.toml     compositor defaults (backup=)
etc/xdg/mimeapps.list                                  (backup=)
```

Most of that comes from the shell's own Meson install rules, so a packager who
only runs `meson install` still gets it. `canopywc` is installed by the PKGBUILD
because the compositor is a separate Meson project with no install rules of its
own.

`etc/xdg/...` are in `backup=()`. They are configuration: pacman keeps a user's
edited copy on upgrade and writes its version as `.pacnew`.

## Dependencies

`depends=()` lists **direct** sonames only, mapped back to packages with
`readelf -d ... | grep NEEDED` and `pacman -Qo`. Transitive libraries are left to
the packages that own them.

To regenerate the list:

```sh
readelf -d build-release/canopy        | awk '/NEEDED/ {print $5}'
readelf -d build-compositor/canopywc   | awk '/NEEDED/ {print $5}'
# then pacman -Qo /usr/lib/<soname> for each
```

Things that are easy to miss and produce a session that will not start:

- `wlroots0.20` — the compositor links it; the soname is versioned, so `wlroots` is
  not a substitute.
- `seatd` — libseat is what gives the compositor its seat. Only in `optdepends`
  because some systems provide it another way.
- `mesa` and `libglvnd` — the GPU stack must come from the system, never from the
  package. See below.

## Three libraries that must never be bundled

`libEGL`, `libGLESv2` and `libglvnd` are dispatchers: they load whichever vendor
driver the machine actually has. A package that ships its own copies ignores the
target's GPU and renders nothing. The same applies to `libgbm`, `libdrm` and the
vendor drivers (`libnvidia*`, `libgallium*`, `libMesa*`).

`scripts/build-release.sh` refuses to build a payload containing any of these, and
a package never includes them because it links the system copies.

## Identity

| | |
| --- | --- |
| Name | `canopy` |
| Homepage | <https://xytro.site/canopy> |
| Source | <https://github.com/xytrolabs/canopy> |
| License | MIT ([LICENSE](LICENSE)); vendored licences under `third_party/` |
| Version | [`VERSION`](VERSION), read by Meson via `project(... version: files('VERSION'))` |
| Binaries | `canopy`, `canopywc`, `canopy-session` |
| Desktop entries | `dev.canopy.Canopy.desktop`, `dev.canopy.Canopy.Annotator.desktop` (hidden) |
| Icon | `canopy` (`usr/share/icons/hicolor/scalable/apps/canopy.svg`) |

Suggested short description for `pkgdesc` / `Summary`:

> Native Wayland desktop environment with its own compositor.

## Toolchain

C++23. GCC 13+ or Clang 16+. Meson and Ninja.

Do not enable `-Dnative_optimizations=true` for distro packages: it emits
CPU-local codegen and the result is not portable between machines.

`-Dsystem_libraries=true` links system copies of the vendored third-party
libraries instead of building `third_party/`. Leave it off unless your
distribution packages all of Wuffs, Luau, fzy and Material Color Utilities.

## Architectures

First-class: `x86_64` (amd64) and `aarch64` (arm64). Linux only. There is no
deliberate arch-specific code path.

**musl**: builds, but not first-class tested. `jemalloc` is glibc-only; on musl
configure with `-Djemalloc=disabled`.

## Graphics vendors

Canopy is tested on NVIDIA, Intel and AMD, and a package that works on one and not
another is a bug. Two failures have shipped before that looked like "the desktop is
broken" rather than a library problem:

- a payload carrying a foreign `libglvnd` (see above);
- a binary built against a soname the distribution had dropped, e.g.
  `libjxl.so.0.12` after Arch moved to 0.13.

The first cannot happen in a package. The second is why packages should be built
against the target's libraries rather than repacked from a payload.

## Publishing

The repository lives at:

```
/run/media/raf/Z/xytro-repos/Willow/Breeze/packages/x86_64/
```

`scripts/build-package.sh --publish` copies the package there and runs `repo-add`.
To keep the ISO package set in step, it also mirrors into
`/run/media/raf/Z/Willow_Linux/pkgrepo/x86_64/` when that directory exists.

Operational notes for the repository itself live in
`~/Desktop/XytroLabs/tools/willow-repo/README.md`.
