# Changes to the vendored Dux tree

Every edit inside `shade/quickshell/` or `shade/dux-qml-common/` is listed here.
`scripts/vendor-dux.sh` replaces those trees wholesale, so a change that is not in
this file is a change that will silently disappear on the next re-vendor.

A handful of files differ from upstream `baa001e` (the dock body appears twice, for two
separate changes), `Services/MahoganyService.qml` is new, and the branding sweep in
section 11 touches every file that spelled the upstream product name. Where the sweep
reaches `dux-qml-common/`, it is listed there too.

## 1. `Common/settings/SettingsSpec.js` + `Modules/DBar/DBarBody.qml` — the panel reaches the screen edges

Upstream draws the bar surface inset by the bar spacing on both ends (`anchors.leftMargin/rightMargin: spacingPx + lengthPadding`), so a full-length bar is a 1912 px card centred in a 1920 px screen: a floating piece with a sliver of wallpaper down each side.

Two changes make it a band:

- `DBarBody.qml`: for a horizontal bar, the surface margins drop to 0 when `spansEdge` (full length, no length padding) is true.
- `SettingsSpec.js`: `barInsetPadding: 8` (widgets keep a small inset so the launcher is not against the glass) and `squareCorners: true`.

Measured at runtime on the 1920 output:

| | value |
| --- | ---: |
| window | **1920 x 62** |
| bar surface (`barBackground.width`) | **1920** |
| widget lane | 1904 (8 px inset each side) |
| `barLengthMode` | `full`, `spansEdge = true` |

`barLengthMode` stays `full`. An earlier attempt changed it to `fit` (a 1051 px bar that hugs its widgets); that was wrong for this product and is reverted.

## 2. `Modules/DBar/Widgets/FocusedApp.qml` — title cap

`maxWidth` was `textSize * 18 * (sizeIndex + 1)` — **432 px** at the default text
size. The widget takes its maximum for any long title, so the left cluster read as
half the bar.

Canopy caps a window title at 100 px (Shade-Go's `window_title_max_width`, default
100, range 10–200), so the cap is `textSize * 8 * (sizeIndex + 1)` = 192 px.

| | left cluster | focused widget | right |
| --- | ---: | ---: | ---: |
| before | 539 px | 432 px | 364 px |
| after | 299 px | 192 px | 364 px |

## 3. `Modules/SurfaceWidgets/SurfaceStrip.qml` — expose slot geometry

The strip owns the layout — positions, alignment, magnification, overflow — and its
slots are a Repeater inside a Flickable. A section background needs the first and last
slot of a run, so the strip publishes `slotRects` (`{x, y, width, height}` in strip
coordinates), refreshed on `layoutRevision`, on completion and on size changes.
Nothing else in the strip changed.

## 4. `Modules/Dock/DockBody.qml` — section islands

Canopy's dock draws one surface per contiguous run of one section instead of one slab
in which a pinned app and a minimized window look identical. Same rule as the C++ dock
(`products/canopy-go/src/shell/dock/dock_instance.cpp`, `computeIslandSpans` and
`applySectionIslands`).

Added:

- `stripModel` — the strip's model, named once so the strip and the overlay cannot
  disagree about which entry is which;
- `stripSections` — `pinned` / `running` / `minimized` per entry, from `isPinned` and
  "every toplevel is minimized", with `widget` for the launcher and anything that is
  not an application;
- `stripSpans` — contiguous runs in strip coordinates, empty runs skipped;
- one `Rectangle` per span, drawn *before* the strip so it sits behind the icons;
- the single-slab `MorphSurface` and the full-width border hidden while islands are on.

The island geometry follows the C++ dock exactly, because both mistakes below were
made first and measured:

- **Trim inwards, not outwards.** Slots are already one item spacing apart, so pulling
  each island in by `min(spacing / 2, 6)` leaves `spacing + 2 * trim` between
  neighbours. Expanding outwards by the spacing instead made neighbours *overlap*.
- **Full dock height, not the strip's.** The strip is the icon lane inside the dock's
  padding; sizing an island from it drew a shorter rectangle floating in the dock.
- **Radius capped at half the cross size**, so a large radius becomes a true pill
  rather than a rounded rectangle.

Verified at runtime (probes since removed):

```
islands=true spacing=8 bg=8,0,574,58
islands: [pinned x=20 w=284] [running x=320 w=250]     → 16 px gap = 8 + 2 × 4
```

Off where the frame joins the bar (`usesConnectedFrameChrome`): a connected chrome
surface is one shape by definition, and splitting it would leave a seam.

`minimized` stays empty until a compositor reports toplevels — with no IPC there is
nothing to say a window is minimized. Same blocker as everywhere else
(`docs/SHELL_REBASE.md`, blocker 1), not a gap in the island code.

## 5. `Modules/Dock/DockBody.qml` — the dock reserves nothing

Upstream reserves the dock's height as a layer-shell exclusive zone whenever the dock
is visible and not autohiding (`DockGeometry.shouldReserveSpace`). With the floating
pill dock that made the whole bottom strip of the screen unusable: windows stopped
above an empty band that the dock itself hovered over.

Reservation is now limited to `mode === "taskbar"` — a strip that windows are meant
to stop above. The floating dock returns `exclusiveZone: -1` and overlays the desktop.

Measured, probe since removed:

```
mode=compact autoHide=false geometryReserve=true  shouldReserve=false  exclusiveZone=-1
```

Before the change the same probe reported `exclusiveZone=66`: 66 px of screen height
reserved for a dock that floats.

## 6. `Services/CompositorService.qml` — Mahogany is a compositor, not a stranger

The detector maps the Wayland socket owner's process name to a backend and did not
know `canopywc`, so Shade printed "Unrecognized Wayland socket owner: canopywc —
falling back to env detection" and then "No compositor detected".

Added `canopywc -> "mahogany"`, an `isMahogany` flag, and a reference that creates the
service only on that desktop (a query timer on every other compositor is a CPU bug
waiting to be filed). It is deliberately **not** routed into the mango backend:
Mahogany speaks its own vocabulary, not mango's socket protocol.

```
INFO qml: [CompositorService] Detected mahogany from Wayland socket owner: canopywc
```

## 7. `Services/MahoganyService.qml` — new file, the read-only data path

Queries `canopywc msg --json workspaces|windows|focused-window` every 800 ms and
exposes `workspaces`, `clients`, `focusedClient`, `activeWorkspace`.

- **Read-only.** Reporting the desktop and changing it are separate decisions.
- **stderr is routed through the same handler as stdout**, because the CLI prints
  `error: unknown action: ...` on stderr. Reading only stdout made the service look
  like it had nothing to say.
- When a query is unknown it says so **once** and stops, instead of logging every
  800 ms.

That is what the running session produces today: the compositor serving this desktop
predates the query commands.

```
WARN qml: [MahoganyService:64] workspaces: error: unknown action: workspaces — the
     running canopywc predates this query; restart the session to pick up the installed build
```

`build-compositor/canopywc` has them and is installed (`~/.local/bin/canopywc`, the
previous build kept as `canopywc.bak-*`). The next session gets them; nothing else
has to change for the queries to start answering.

## What "100% Canopy" still needs

1. **Feed the UI from the service.** The workspace dots, the focused-window pill and
   the dock's `minimized` section read their own backends today; they need to read
   `MahoganyService` when `isMahogany` is true.
2. **Branding.** The interface still says DMS/Dux in places. That is the part that
   makes it *our* product rather than a fork that runs.
3. **Presets inside the fork.** The four layouts in `products/canopy/presets/` are
   designed but live beside the fork; they belong in its own settings model.
4. **Packaging.** `CANOPY_PRODUCT=canopy` already builds `canopy-<ver>.run`; it needs
   the fork's QML installed instead of the C++ shell.

## Still to do, in order

1. Expose the island rule as a setting instead of a constant, so someone who wants the
   single slab back can have it.
2. Keep `dux-qml-common` unmodified: every edit there is a conflict on the next rebase.

## 6. `Services/CompositorService.qml` — Mahogany is a compositor, not a stranger

The detector maps the Wayland socket owners

## 11. Rebranding — the shell says Canopy, not Dux

2026-11-26. A string sweep over the vendored trees: `Dux` becomes `Canopy` in
`quickshell/**/*.{qml,js,json,css,conf,desktop}` and in
`dux-qml-common/DCommon/**`, plus `quickshell/tests/icon-folders.test.mjs`, whose
expectations quote the labels.

Copy that changed: the greeter title (`Canopy Modular Shell`), the changelog
entries (`Canopy suite`, `Canopy Files`, `Canopy Labs`), the icon settings
(`Canopy Icons` and its option descriptions) and the update/software pages.
Identifiers renamed by the same sweep, all local to those trees:
`tintsDuxApps`/`_tintedDuxApps`, `_storeDuxAppSvg`.

Deliberately unchanged: slugs and asset filenames (`dux-icons`,
`assets/duxlogo.svg`, `matugen/vsix-build/duxlogo.png`) — they are keys, not
copy, and every reference to them was renamed consistently or none was.

`node tests/icon-folders.test.mjs` → 41 passing after the sweep.

Lineage, for the record: **Shade** is a fork of DMS (Dux Modular Shell) and
**Mahogany** is a fork of Umbriel; Canopy-Go's **Mahogany-Go** is a fork of
LabWC and its **Shade-Go** is a fork of Noctalia.

## 12. Re-vendored onto DMS 2.1.2 — the fork is Canopy now

2026-11-26. The tree was re-vendored from the DMS release the runtime actually
executes (2.1.2) instead of upstream `baa001e`. That mismatch was what broke the
settings window: four components (`SettingsSidebar`/`SettingsPaneNavigation`,
`OverviewWidget`, `MarkupToolbar`, `AnnotationLayer`) failed to compile and every
use site reported "is not a type". The 2.1.2 tree loads with none of those errors.

On top of it, the fork was finished as Canopy rather than skinned:

- **Component names** — 47 `Dank*` names renamed to `Canopy*` (files, directories,
  type names and ids), e.g. `Modules/DankBar` → `Modules/CanopyBar`,
  `DankDash` → `CanopyDash`, `DankColorAnim` → `CanopyColorAnim`. Colour keys such
  as `dank-cyan` are untouched: they are palette lookups shared with theme files.
- **Data paths** — `~/.config/canopy` (settings, `config.d`, themes, plugin
  settings), `~/.cache/canopy`, `~/.local/state/canopy`. `canopy-shade` imports an
  existing `~/.config/dms` once, and never overwrites a Canopy config.
- **Runtime env** — the shell reads `CANOPY_SOCKET`, falling back to `DMS_SOCKET`
  so a stock `dms` backend still works while the daemon is renamed.
- **Branding** — `Dux`/`DMS`/`Dank` copy replaced through QML, JS and the
  translation catalogues; upstream links and docs targets point at
  `xytrolabs/canopy` and `xytro.site/canopy`; community link is the Xytro Discord.
- **Artwork** — the real `canopy.png` is the shell logo (`assets/canopylogo.png`),
  upstream `duxlogo*`/`danklogo*`/`dank.svg` removed, Canopy wallpapers in
  `assets/wallpapers/`.

Still to port from the previous tree: the panel-flush, focused-window cap, dock
islands and `canopywc` detection patches. `CompositorService` currently logs
`Unrecognized Wayland socket owner: canopywc`.

## 13. `Paths.qml` + `Theme.qml` + `FirstLaunchService.qml` + `PluginService.qml` + `NotepadStorageService.qml` — the shell's own directories are Canopy's, not DMS's

Section 11 says the shell writes `~/.config/canopy`, `~/.cache/canopy` and
`~/.local/state/canopy`. Half of that never landed: `Paths.qml` still pointed
`config`, `data`, `state` and `cache` at **`dms`**, so the shell that says Canopy
everywhere else kept its plugin directory (`~/.config/dms/plugins`), monitor
layout (`monitors.json`), notification history, notepad state and image cache in a
directory named after another product. On a machine that also has DMS installed,
both shells read the same files.

- `Paths.qml` — one `product: "canopy"` constant behind `config`/`data`/`state`/`cache`,
  and the tree is created on start (`mkdir data, state, cache, imagecache`). A
  system-wide package cannot create a home directory for the user, and a missing
  `~/.config/canopy` is what makes a fresh install look like it has no settings.
- `Theme.qml` — `stateDir` (matugen's `--state-dir`, and where `dms-colors.json`
  is read back from) moves to `~/.cache/canopy`.
- `FirstLaunchService.qml` — the first-launch marker and the `settings.json` it
  probes are in `~/.config/canopy`, matching where the greeter looks.
- `PluginService.qml` — the system plugin directory is
  `/etc/xdg/quickshell/canopy-plugins`.
- `NotepadStorageService.qml` — state goes through `Paths.state` instead of
  rebuilding `~/.local/state/dms` from `StandardPaths`.

`canopy-shade` still imports an existing `~/.config/dms` once, before creating
`~/.config/canopy`, so anyone coming from DMS keeps their plugins and settings.

## 14. `CanopyShell.qml` — one `Component.onCompleted`, or the shell silently loses everything after it

Symptom: the bar draws, the clock ticks, and **nothing opens** — no launcher, no
control centre, no dash, no weather or media popout, no settings window. Only seven
IPC targets exist instead of fifty-two.

A second `Component.onCompleted` was added to the shell root's object (to touch
`KeyboardBacklightService` so its IPC target exists). A root object can have one:
the second assignment replaces the first — QML reports
`@CanopyShell.qml[839:5]: Property value set multiple times` and then **stops building
the rest of that object's children**. Everything declared after that line was never
created: the popout `LazyLoader`s, the modals, `CanopyShellIPC`, the dock's context
menus. The bar survived only because it is built by `ShellCore.qml`, which loads
before `CanopyShell.qml`.

The backlight touch now lives inside the root's single handler, with a comment
saying why it must stay there. `Component.onCompleted` is a property: two of them
in one object are not "two callbacks", they are one callback and a truncated
object tree.

A brace-aware scan of the whole tree found no other object with two handlers; the
way to check is `Property value set multiple times` in the shell log, and
`qs ipc show` — a working shell lists ~52 targets, a broken one lists 7.

## 15. `["dms", …]` command arrays — the shell ran a binary that Canopy does not ship

43 places started a process with a literal `"dms"`: clipboard writes (`cl copy`
from the launcher, app picker, settings, toasts, process list, tray menu), the lock
screen's `auth resolve-lock` and `auth validate`, the keybind cheatsheet
(`keybinds show/set/remove/reset`), `blur check`, `doctor --json`, `dl` for
location and artwork lookup. On a Canopy install there is no `dms` on PATH — the
backend is `canopy-runtime` — so each of those silently did nothing: copying from
the launcher, saving a keybind, unlocking with a fingerprint.

`Proc.dmsBin` already resolves this correctly (`Quickshell.env("CANOPY_EXECUTABLE")`,
which the runtime sets to its own path for the shell it spawns, with `dms` only as
the fallback for a stock DMS backend). Every literal array now goes through it:

```
["dms", "cl", "copy", text]      →  [Proc.dmsBin, "cl", "copy", text]
```

Two plugin examples needed `import qs.Common` added. Nothing else about the
commands changed: same verbs, same arguments, only the program name.

## 16. The fork is Canopy's now: one product directory, one socket per job

Everything the shell and the runtime call "dms" is a leftover from the upstream
tree. Two of them were load-bearing:

**The product directory.** `paths.New("dms")` plus 19 hard-coded joins put
Canopy's theme cache, lyrics cache, clipboard history, PAM state, plugin registry,
screenshot state, wallpaper schedule, wellbeing database, sysupdate cache and
backups in `~/.config/dms`, `~/.local/state/dms` and `~/.cache/dms` - shared with
a real DMS install, kept after an uninstall, and invisible to Canopy's own tools.
The runtime now has `utils.ProductDir = "canopy"` and `utils.LegacyProductDir`
for the two places that read a previous cache (clipboard history and the clip
store). The IPC socket is `$XDG_RUNTIME_DIR/canopy-<pid>.sock`.

**The socket name was doing two jobs.** `canopywc` exports `CANOPY_SOCKET` for
*its* socket, and the runtime also published *its* backend socket under the same
name for the shell it spawns. `Qs` is started by the compositor's `autostart` in a
real session, so the shell inherited the compositor's value, tried to speak JSON
IPC to the compositor, logged `Server unavailable` and ran with no backend at all:
no weather, no lyrics, no portals, no network, no session actions. Started by hand
from a terminal it worked, because no inherited value was in the way - which is
exactly why a nested `canopy-shade-session` failed while `canopy-shade` worked.

Now there is one variable per socket:

| Variable | Meaning | Set by |
|---|---|---|
| `CANOPY_RUNTIME_SOCKET` | the backend's JSON IPC | the runtime |
| `CANOPY_COMPOSITOR_SOCKET` | `canopywc`'s socket | the runtime, forwarded from `CANOPY_SOCKET` |
| `CANOPY_SOCKET` | legacy, untranslated | `canopywc` |

The backend services prefer `CANOPY_RUNTIME_SOCKET` and fall back to the other two;
`UmbrielService` (window list, workspaces, actions) prefers
`CANOPY_COMPOSITOR_SOCKET`. Verified with the compositor's value in the
environment: the shell connects, reports 52 IPC targets, and still lists windows.

**The names in the shell.** `DMSService` → `CanopyService`, `DMSNetworkService` →
`CanopyNetworkService`, `DMSShell.qml` → `CanopyShell.qml`, `DMSShellIPC.qml` →
`CanopyShellIPC.qml`, `Proc.dmsBin` → `Proc.canopyBin`, and every layer namespace
`dms:*` → `canopy:*` (bar, frame, dash, island, launcher, spotlight, power menu,
dock menus, overview, popouts). 200 files, mechanical, no behaviour change.

**Weather out of the box.** The shared settings schema disabled auto location
(`useAutoLocation: false`), so a fresh install had a weather widget that could
never fill: no city saved, no lookup. It now defaults to on, and the toggle is
still in Time & Weather.

Still DMS-named, deliberately: the compositor-integration paths
(`~/.config/niri/dms`, `~/.config/hypr/dms`, `~/.config/mango/dms`,
`~/.config/quickshell/dms`), the greeter's `/var/cache/dms-greeter`, and the
distribution package mappings. Those are shared with other programs and with
configs already on disk, so they move with a migration, not a rename.
