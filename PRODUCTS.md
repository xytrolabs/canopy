# Products: Canopy and Canopy-Go

One compositor, two shells, two installers. This file is the map: where each
product lives, what is shared, and the exact commands that build, package and
release it.

| | **Canopy** | **Canopy-Go** |
| --- | --- | --- |
| Shell | **Shade** — DMS fork (Quickshell + QML, Go daemon) | **Shade-Go** — C++23 |
| Source | `products/canopy/` | `products/canopy-go/` |
| Binary | `canopy` (via Quickshell) | `canopy` |
| Package | `canopy` | `canopy-go` |
| Payload | `canopy-<version>.run` | `canopy-go-<version>.run` |
| Session | `canopy.desktop` · `Name=Canopy` | `canopy-go.desktop` · `Name=Canopy (Go)` |
| State | In development — no payload yet | Shipping |

A machine installs one. They are alternatives, not add-ons: both install
`/usr/local/bin/canopy` and `/usr/local/share/canopy`, and only the session entry
and the package name differ.

## Repository map

```
products/
  canopy/            Shade — the Dux fork
    shade/             vendored upstream (dux-shell @ baa001e, MIT): quickshell + dux-qml-common
    shell.qml + Preset.qml + BarWindow + DockWindow   our scaffold, with presets/
    presets/*.json     Canopy, macOS, Windows, ChromeOS layouts
    src/               the Go daemon (presets, state, IPC, compositor seam)
  canopy-go/src/     Shade-Go — the C++ shell (was src/ before the split)
compositor/          Mahogany (canopywc) — shared by both products
greeter/             canopy-greeter — shared
assets/ config/      theming, defaults, session .desktop files — shared
scripts/             build, install, update, release — shared
packaging/           xpkg hooks — shared
meson.build          builds the shell executable from products/canopy-go/src
```

Shared code stays at the root on purpose. Duplicating Mahogany per product would
double the review surface for every compositor change and would let the two
products drift on bugs that have nothing to do with shells.

## Build

```sh
# the shell executable (Canopy-Go's Shade-Go)
just configure release && just build release

# or directly
meson setup build-release --buildtype=release -Dcpp_std=c++23
meson compile -C build-release canopy
```

Shade needs no compilation of its own: the vendored fork is QML, our scaffold is QML.

```sh
dms run -c products/canopy/shade/quickshell   # the fork, as upstream designed it
products/canopy/run.sh --preset chromeos      # our scaffold
sh scripts/vendor-dux.sh                      # re-vendor the fork from upstream
```

## Package

`build-release.sh` builds one payload at a time and records which product it is
inside the payload as `PRODUCT`:

```sh
# Canopy-Go
CANOPY_PRODUCT=canopy-go sh scripts/build-release.sh
# → dist/canopy-go-<version>.run, PRODUCT=canopy-go, session Name=Canopy (Go)

# Canopy (once Shade ships)
CANOPY_PRODUCT=canopy sh scripts/build-release.sh
# → dist/canopy-<version>.run, PRODUCT=canopy, session Name=Canopy

# any other value is refused
```

`PRODUCT` is what the installer, the updater and the xpkg builder read. It decides
three things and nothing else:

| Consumer | What it does with `PRODUCT` |
| --- | --- |
| `scripts/install.sh` | Installs `wayland-sessions/<product>.desktop` instead of overwriting the other product's session |
| `scripts/canopy-update` | Downloads `<product>-<version>.run`, so a Canopy-Go install never swaps in the other shell |
| `scripts/build-xpkg.sh` | Names the package `<product>` and picks its description |

## xpkg

```sh
sh scripts/build-xpkg.sh            # import the payload in dist/stage
sh scripts/build-xpkg.sh --index    # ... and re-sign the repository index
sh scripts/build-xpkg.sh --upload   # ... and push to R2
```

Packages land in `<repo>/xpkg/packages/<product>/`, so the two products never share
a directory. The index carries both, and the client picks by name.

## Adding a shell to an existing install

Nothing to do — installing the other product replaces the shared runtime and adds
its own session entry. That is deliberate: the shared half is byte-identical
between products, so a half-updated desktop cannot happen. To run both shells side
by side from one install, use the source trees (`products/canopy/run.sh` and
`~/.local/bin/canopy`) rather than two packages.

## See also

- [`docs/SHELL_REBASE.md`](docs/SHELL_REBASE.md) — why there are two shells, and
  what has to happen before Canopy can install
- [`products/canopy/README.md`](products/canopy/README.md) — the fork's starting
  point and its three steps
- [`products/canopy-go/README.md`](products/canopy-go/README.md) — the C++ shell
