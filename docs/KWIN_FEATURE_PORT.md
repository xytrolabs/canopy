# Porting KWin's settings and organisation to Mahogany

Decision recorded: **Canopy does not switch to KWin.** A KWin session was tested
and it regressed real behaviour (keyboard shortcuts stopped working, and the
shell's layer-shell surfaces picked up KWin's blur effect, showing glass boxes
behind the dock). Canopy keeps `canopywc`.

What is worth taking is KWin's *depth of configuration and its organisation of
that configuration*. This document records what the actual gap is, measured
rather than assumed.

## Why the switch failed, for the record

- **Keybinds**: KWin owns `KGlobalAccel`; Canopy's keybind handling assumes the
  compositor it ships with. Every shortcut routed through the shell went dead.
- **Glass boxes behind the dock**: KWin blurs any translucent surface it
  composites. Canopy's layer-shell surfaces request no such treatment, so the
  blur was applied to the whole rectangle — corners included.
- These are symptoms of a compositor/shell contract mismatch, not tunable
  preferences. `canopywc` and the shell were built together; KWin and the shell
  were not.

## Measured inventory

| Surface | Where it lives | Count |
|---|---|---|
| KWin settings | `/usr/share/config.kcfg/kwin.kcfg` | 93 entries |
| | `kwin4.kcfg` + `kwindecorationsettings.kcfg` | 25 entries |
| Mahogany settings | `compositor/src/config/fields_*.cpp` | ~190 keys |
| | general | 76 |
| | input | 45 |
| | window rules | 32+ |
| | layout | 17 |
| | animation | 15 |
| Canopy Settings UI | `src/shell/settings/settings_registry.cpp` | **379 registrations, 25 sections** |

So Canopy is **not** short of settings — it exposes far more knobs than KWin's
schema declares. The gap is narrower and specific:

1. **Window rules have no UI at all.** Mahogany supports 32+ rule keys in
   `[[window_rule]]` blocks. `settings_registry.cpp` registers **zero**
   rule-related settings. Rules are file-only.
2. **Window behaviour is largely unexposed.** 76 `[general]` keys exist; only a
   handful appear in Settings.
3. **Missing feature classes**, not just missing knobs: snap-to-zone, electric
   borders, auto-raise/click-raise, focus-stealing prevention.
4. **Organisation**: 379 settings in 25 flat sections with no grouping by task.

## What Mahogany already has, so we don't rebuild it

- A real tiling layout engine: `compositor/src/layout/{master,dwindle,stacking,scrolling}`
  — arguably stronger than KWin's snap zones for tiling users.
- Effects, blur, shadows, borders, corner radius, per-window `border_effect` /
  `window_effect` shaders.
- Keybinds, layouts, output and DRM configuration.

KWin's snap-to-zone is a *different paradigm* from Mahogany's layouts. Port it as
an addition for floating windows, never as a replacement for layouts.

## Phased plan

**Phase 1 — Window rules editor (highest value, lowest risk).**
The data model already exists; only the UI is missing. A rules list in Settings
with per-rule match conditions (`app_id`, `title`, class) and actions
(`blur`, `border_effect`, `corner_radius`, `default_floating`, `opacity`, ...),
writing the same `[[window_rule]]` config the compositor already reads. This is
the single biggest organisation win: it turns a 32-key text format into
something a user can see and edit. No compositor changes.

**Phase 2 — Surface window behaviour.**
Expose the `[general]` keys that affect daily feel: focus policy, raise
behaviour, drag/move modifiers, border and gap behaviour. Group them under a
"Windows" section rather than scattering them.

**Phase 3 — Organisation.**
Introduce task-oriented grouping above the 25 sections (Windows, Appearance,
Shell surfaces, System, Input) plus section-level search that matches setting
titles, descriptions and config keys. KWin's advantage here is navigability, not
raw count.

**Phase 4 — Missing behaviours.**
Snap-to-zone for floating windows, electric borders, auto-raise with interval,
focus-stealing prevention. These are compositor features; each needs design so
it does not fight the tiling layouts.

## Explicitly not ported

- KCM modules as a framework — Canopy has its own settings stack.
- `KGlobalAccel` integration, Xwayland policy keys, Activities.
- Anything that requires Qt in the shell: the shell links zero Qt and stays that
  way. Features are implemented against Mahogany's own config and scene.

## How to verify progress

- `settings_registry.cpp` registration count (379 today) and the presence of a
  rules section.
- Round-trip test: edit a rule in the UI, confirm the compositor picks it up on
  config reload without a restart.
- `tests/` — settings registry and config round-trip coverage.
