# Canopy desktop

Canopy is Xytro Labs' desktop environment: a native Wayland shell on its own
compositor, **canopywc** (the Mahogany fork), built on the Noctalia v5
foundation. labwc remains installed as a fallback and is used automatically
when canopywc is not available; see `docs/COMPOSITOR_FORK.md`.

**Powerful when needed. Simple by default.** Mac functionality with Windows
simplicity.

## Surfaces

| Surface | Default position | Implementation |
|---|---|---|
| System Panel | top, floating, 34 px | `[bar.main]` |
| System Tray | left, vertical pill (56 px) | `[bar.tray]` |
| Dock | bottom centre, floating | `[dock]` |
| Quick Settings | right, floating | `[shell.panel]` placement + `[control_center]` |
| Launcher | centred, floating | `[shell.launcher]` |

All of it is one process. There is no separate bar daemon, notification daemon,
launcher process, dock process or settings process: they share one event loop,
one theme palette, one configuration store and one IPC socket.

## Design system

| Token | Value |
|---|---|
| Accent | `#7C5CFC` (hover `#8E72FF`, pressed `#6A4BE0`) |
| Dark base / surfaces | `#0B0A10` / `#16151F` / `#201E2C` |
| Light base / surfaces | `#F3F3F7` / `#FFFFFF` / `#F2F2F7` |
| Corner scale | 1.0 (`theme.corner_radius_scale`) |
| Panel translucency | glass, 0.82 opacity, compositor blur |
| Animation | enabled, speed 1.0 |
| UI font | Inter |
| Icons | Tabler icon font bundled in the asset bundle |

The palette is a built-in theme named `Canopy`, so it is also available to the
template engine (GTK, Qt, kitty, alacritty, btop, KDE colour scheme).

Surfaces stay legible with `[backdrop] enabled = false` and
`[shell.animation] enabled = false`; neither effect is required for the design
to read correctly.

## Configuration

One store: `~/.config/canopy/config.toml` (state lives in
`~/.local/state/canopy/`). Settings, the shell and the CLI all read and write
that same file, so edits from the GUI, the panel and `canopy msg config-set`
cannot disagree.

`scripts/install.sh` seeds the file from `config/canopy/config.toml` only when
one does not already exist.

### Precedence (why the palette can look "stock")

There are two stores, and they are not the same file:

| Store | Path | Written by |
| --- | --- | --- |
| Declarative config | `~/.config/canopy/config.toml` | you, the installer, `canopy msg config-set` on first use |
| App overlay | `~/.local/state/canopy/settings.toml` | the Settings UI and the scheme/wallpaper pickers |

**The overlay wins.** Picking a colour scheme in the UI writes
`[theme] builtin = "<scheme>"` there, which then overrides
`theme.builtin = "Canopy"` in the config file — so the desktop keeps looking like
that scheme even after the config is refreshed. That is intended (a UI choice
must stick), but it is why a desktop can suddenly look like stock Noctalia.

Reset it with either:

```sh
canopy msg config-set theme.builtin Canopy     # while the shell is running
# or
rm ~/.local/state/canopy/settings.toml         # next start re-reads the config
```

## Labwc integration

| Need | Mechanism |
|---|---|
| Session start | `config/labwc/autostart` starts `canopy` |
| Launcher key | `Super_L` → `canopy msg panel-toggle launcher` |
| Lock key | `Super+L` → `canopy msg session lock` |
| Window rules, decoration | `config/labwc/rc.xml` + `themes/canopy` |
| Workspaces | `ext-workspace-v1` (verified under Labwc) |
| Minimize / restore | `ext-foreign-toplevel-list-v1` minimize state, used by the dock |

No compositor-internal API is used; everything goes through protocols Labwc
implements.

## Known limitations

- Labwc does not expose a "minimize animation" hook, so restored windows appear
  immediately.
- ICC/gamma control is not available under Labwc, so Night Light uses the
  compositor's colour management where present and is otherwise a no-op.
- External public-IP, weather, community palette and community template
  features use the upstream Noctalia endpoints. Canopy runs without them; the
  shell logs one warning per unavailable endpoint.