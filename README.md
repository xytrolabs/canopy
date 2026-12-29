# Canopy

The **Xytro Labs** desktop environment for Linux: one compositor, two shells, one
installer per product.

> **Powerful when needed. Simple by default.**
> _Mac functionality with Windows simplicity._

<p align="center"><img src="assets/canopy.svg" alt="Canopy" width="120"></p>

## What Canopy is

Canopy is a desktop environment, not a bar you bolt onto someone else's session.
One process owns the desktop surfaces; the compositor owns the windows; the
installer owns the session.

It ships as two products over the same foundation. They are alternatives — a
machine installs one, and the login screen lists them separately — not add-ons.

| | Canopy | Canopy-Go |
| --- | --- | --- |
| Compositor | **Mahogany** — a fork of Umbriel (wlroots, in-tree scene graph) | **Mahogany-Go** — a fork of LabWC |
| Shell | **Shade** — a fork of DMS (Quickshell + QML) | **Shade-Go** — a fork of Noctalia |
| Source | [`products/canopy/`](products/canopy/) | [`products/canopy-go/`](products/canopy-go/) |
| Ships as | `canopy-<version>.run`, xpkg `canopy` | `canopy-go-<version>.run`, xpkg `canopy-go` |
| Session entry | `canopy.desktop` | `canopy-go.desktop` |
| Weight | The full desktop | The lighter one |

Everything else is shared and lives at the repository root: the session script, the
greeter, the effects gallery, the theming pipeline and the packaging. Build,
package and release commands for both products are in
[`PRODUCTS.md`](PRODUCTS.md); the decision behind the split is in
[`docs/SHELL_REBASE.md`](docs/SHELL_REBASE.md).

| Layer | Component |
|---|---|
| Compositor | **Canopy:** Mahogany (`canopywc`), a fork of Umbriel. **Canopy-Go:** Mahogany-Go, a fork of LabWC. |
| Shell | **Canopy:** Shade, a fork of DMS on Quickshell + QML. **Canopy-Go:** Shade-Go, a fork of Noctalia. |
| Session | `canopy-session` + `wayland-sessions/<product>.desktop` (`canopy.desktop`, `canopy-go.desktop`) |
| Portals | `xdg-desktop-portal-{gtk,wlr}` with Canopy's preferred-backend config |
| Toolkit theming | GTK 3/4, Qt 6 (palette, fonts, icons, cursor) |
| Default apps | `mimeapps.list` baseline |
| Lifecycle | `deps.sh`, `install.sh`, `uninstall.sh`, `canopy-update`, single-file release payload |

The shell is native: no Qt, no GTK, no Quickshell. It speaks Wayland and OpenGL
ES directly, so the panel, dock, launcher and settings share one event loop, one
theme palette, one configuration store and one IPC socket.

## Layout

```
┌──────────────────────────────────────────────────────────────┐
│  launcher  workspaces  window      clock      tray · session  │  System Panel
└──────────────────────────────────────────────────────────────┘
 ┌──┐
 │  │  launcher                                              ▓▓▓ │
 │  │  settings                                        ▓ quick ▓  │  System Tray (left)
 │  │  network                                           ▓ sett.▓ │
 │  │  sound                                             ▓▓▓▓▓▓▓ │
 └──┘
                    ┌──────────────────────────┐
                    │  pinned │ running │ min  │                    Dock (bottom)
                    └──────────────────────────┘
```

- **System Panel** — top, slim, floating: launcher, workspaces, active window,
  centred clock, media, notifications, network, Bluetooth, volume, battery,
  quick settings, session.
- **System Tray** — vertical pill on the left edge: launcher, settings, network,
  audio, Bluetooth, notifications, quick settings.
- **Dock** — bottom centre: pinned ǀ running ǀ minimized, with context menus,
  tooltips and multi-window handling.
- **Quick Settings** — attached to the right edge: Wi-Fi, Bluetooth, audio,
  microphone, brightness, power profiles, night light, Do Not Disturb.

Defaults live in [`config/canopy/config.toml`](config/canopy/config.toml) and are
seeded on first run or by the installer, never over an existing setup.

## Design

- Acrylic-inspired translucency with controlled blur — and surfaces that stay
  readable with blur and animations disabled.
- Rounded geometry, one corner scale, subtle shadows.
- Restrained purple accent: `#7C5CFC` on a near-black violet base `#0B0A10`,
  with tinted-glass surfaces (`#16151F`, `#201E2C`).
- Inter for UI text, Tabler for icons. No emoji stand-ins, no missing-icon
  placeholders, no magenta artefacts.
- Short, purposeful transitions.

Full notes: [docs/CANOPY_DESIGN.md](docs/CANOPY_DESIGN.md). What makes the
desktop recognisably Canopy rather than the project it forked from — palette,
materials, spacing, type, voice, and the surfaces that still need work — is
[docs/IDENTITY.md](docs/IDENTITY.md).

## Install

### From a release

The canonical release is a GitHub release — the installer, `SHA256SUMS`, and the
`.xpkg`, all attached:

<https://github.com/xytrolabs/canopy/releases/latest>

The project site mirrors the same files, which is what the one-liner below uses:

```sh
site=https://xytro.site/canopy/releases
name="$(curl -fsSL "$site/latest")"
curl -fsSLO "$site/$name"
curl -fsSLO "$site/SHA256SUMS"
sha256sum -c SHA256SUMS
sh "$name"            # user install
sudo sh "$name"       # system install + Wayland session entry
```

`canopy-update check` reads both channels and reports whichever is newer; `canopy-update
apply` installs it. The installer refuses to run on a C library older than the one the
payload was built against and says so, rather than installing a session that cannot
start.

Or, on XytroOS, from the package repository:

```sh
xpkg install canopy
```

Log out and pick **Canopy** in the display manager, or start it from a TTY:

```sh
canopy-session
```

Canopy runs on its own compositor, `canopywc` (the Mahogany fork of Umbriel).
MangoWC is available as a separate beta session for testing, side by side — it
never replaces the default one:

```sh
sudo sh scripts/install.sh --with-mangowc
canopy-session --compositor mangowc    # back with: canopy-session --compositor canopywc
```

See [docs/COMPOSITORS.md](docs/COMPOSITORS.md) for what differs (decorations,
tiling, tags) before trying it.

### From source

```sh
sh scripts/deps.sh plan      # what this machine is missing
sh scripts/deps.sh build     # build dependencies (distro-specific names)
just configure release
just build release
sudo sh scripts/install.sh
```

`quickshell` is the one runtime piece the payload cannot carry: `qs` has to match
with the host's Qt, so the package links to it instead of vendoring it. The packages
ship the list of everything else they expect from the distribution, and
`canopy-shade --doctor`, `canopy-session` and the install hook report what is
missing. See [docs/DEPENDENCIES.md](docs/DEPENDENCIES.md) for the list, how it is
checked, and why it is not xpkg's `deps` field.

## Working on it

```sh
canopy-session --nested        # run the whole desktop inside your current session
canopy msg panel-toggle launcher
canopy msg settings-open
canopy config validate         # check ~/.config/canopy/config.toml
just test                      # unit tests
```

Useful scripts:

```sh
sh scripts/deps.sh plan        # runtime/build gaps on this distribution
sh scripts/uninstall.sh        # remove the install, keep the configuration
canopy-update check            # is there a newer release?
sh scripts/build-release.sh    # dist/canopy-<version>.run
```

## Project layout

| Path | Contents |
|---|---|
| `src/` | shell sources (C++23, Wayland + OpenGL ES) |
| `assets/` | icon font, translations, wallpapers, default config, desktop entries |
| `config/` | Canopy defaults, Labwc session, portals, GTK/Qt, mimeapps |
| `scripts/` | session, install, uninstall, deps, update, release |
| `docs/` | design system, desktop scope, packaging, upstream fork notes |
| `protocols/` | Wayland protocol XML used by the shell |

## Upstream and licensing

Canopy is an independent Xytro Labs project built on
[Noctalia](https://github.com/noctalia-dev/noctalia) v5.4.1. Upstream copyright,
attribution and third-party acknowledgements are preserved — see
[LICENSE-MIT](LICENSE-MIT), [CREDITS.md](CREDITS.md) and
[docs/UPSTREAM_FORK.md](docs/UPSTREAM_FORK.md) for the pinned commit and the
upstream-sync procedure.

Canopy's own source is licensed under the **Xytro Public License 1.0 (XPL-1.0)** —
see [LICENSE](LICENSE) and [NOTICE](NOTICE), or the canonical text at
<https://xytro.site/licenses/xpl-1.0>. The parts Canopy descends from stay under
their original licences, and the payload also carries GPL-3.0 and LGPL-3.0
components (Quickshell and Qt), which remain under their own terms.
[THIRD-PARTY.md](THIRD-PARTY.md) lists every component, its licence, and why
XPL-1.0 and GPL-3.0 can sit in the same product.