# Canopy visual identity

The problem this solves: Canopy currently reads as *Noctalia with numbers changed*.
Rounded translucent capsules over blur is Noctalia's signature. Rectangular
uniform panels are Plasma's. Changing radii and opacity does not escape either
neighbourhood, because the *structure* is still theirs.

This document defines a structure that is neither.

## The two things we are not

| | Noctalia | Plasma |
|---|---|---|
| Shape | rounded pills and capsules | rectangles, low radius |
| Material | frosted glass over blur | opaque, subtle translucency |
| Composition | floating overlays | fixed panels |
| Identity | macOS-adjacent | conventional desktop |

Copying either vocabulary makes Canopy a skin. The escape is to stop making
*panels* and start making *shelves*.

## Canopy: shelves and tabs

**1. Sharp, never pill.**
Radius 0–4 px on every surface. A canopy is an edge, not a lozenge. This alone
separates us from Noctalia's entire silhouette.

**2. Solid, never glass.**
Surfaces are near-opaque fills with a hairline outline. No blur by default. The
fill and the border carry the surface, so the desktop is legible over any
wallpaper and costs no extra frames.

**3. Segmented, never continuous.**
Surfaces are **islands with real gaps**, not one bar spanning the screen. A long
contiguous bar is the Plasma shape; discrete shelves read as architecture.

**4. The wordmark is structural.**
The Canopy mark sits at the head of the main shelf as its own block, separated by
a gap — a bookmark on the shelf. It is the anchor the eye lands on, and the one
element neither neighbour has.

**5. Accent as an edge, not a fill.**
The accent colour appears as a 1–2 px edge or underline on the *active* thing,
never as a background wash. Active state is a ruled line, like a tab divider.

**6. Tabs are ours.**
Mahogany groups windows into tabs in the title bar — no other desktop does this
by default. Window chrome should lean into it: the active tab is the same ruled
edge as the active bar item, so the whole desktop speaks one language.

## Tokens

| Token | Value | Where |
|---|---|---|
| Surface radius | `0`–`4` | `bar.*.radius`, `dock.radius*`, panel `corner_radius` |
| Surface fill opacity | `0.96`–`0.98` | `*.background_opacity` |
| Outline | 1 px, `outline_variant` | `*.border_width` |
| Blur | off | `[appearance.blur] enabled`, `*.compositor_blur` |
| Shadow | off | `[appearance.shadow] enabled`, `*.shadow` |
| Gap between shelves | 8–12 px | `margin_ends`, `section_gap` |
| Accent usage | edge/underline only | active indicators, tab edge |

## What is config and what needs code

Config-only today: radius, opacity, borders, blur, shadows, capsule off, dock
sections as islands, wordmark lane.

Needs drawing work: the accent **edge** on active bar items and the matching
active-tab edge, and a distinct wordmark block separator. Those are small scene
changes, not a redesign — and they are what will make a screenshot unmistakably
Canopy rather than "a flat Noctalia".

## Order of work

1. Ship the token defaults (sharp, solid, segmented) — done in
   `assets/default-config.toml`.
2. Active-state edge in the bar and dock, matching the active tab edge.
3. Wordmark separator so the brand block reads as part of the shelf geometry.
4. Re-evaluate on screen; adjust tokens, not structure.

## Decided direction: the status notch (2026-11-23)

Supersedes the shelves proposal above, which was a token change dressed up as
structure.

The desktop's identity is a **silhouette**: the top bar carries a MacBook-style
notch that extends *downward* from the panel's bottom edge, centred. The notch
holds the status cluster — network, bluetooth, battery, system tray — and the
separate left island tray is removed entirely.

What this fixes:

- The bar is no longer a strip of unrelated widgets; it has a shape.
- Status lives in the bar's silhouette rather than in a second surface whose
  only job was to duplicate what the bar could carry.
- Neither neighbour does this. Noctalia has floating rounded panels; Plasma has
  a conventional panel. A bar with a hanging notch is instantly recognisable.

Kept as-is: the dock. Rounded, three islands, no shadow.

### Implementation

Reuse the attached-panel machinery, which already solves the hard part:

- `src/shell/bar/bar_corner_shape.h` provides concave corner joins, so the notch
  can blend into the bar instead of sitting under it as a separate rectangle.
- Bars already support per-corner radii (`radius` seeds all four, per-corner keys
  override), so the notch gets square top corners and rounded bottom ones.
- `PanelManager` already publishes `AttachedPanelGeometry` and a reveal
  direction for bar-attached panels; a permanently-visible notch is the same
  geometry path with the reveal pinned at 1.

### Interaction: hover the tab's column, click to pin (2026-11-23)

The notch is not a permanent fixture, but it is not a button either. Three ways
in, in order of how quickly they read:

- **Hover** the bar directly above where the tab hangs. It slides out of the
  bar's bottom edge and stays out while the pointer is in that column — including
  the band below the bar, so moving down onto the tab does not dismiss it.
- **Click** the tab to pin it open. The tab is its own control: an `InputArea`
  spans it and sends `notch-toggle`, and the hosted widgets are hit-tested first,
  so clicking an icon still does the icon's job. Clicking the tab again unpins.
- `canopy msg notch-toggle` (or `notch-open` / `notch-close`) from a keybind or a
  script.

The reveal is scoped to the notch on purpose. An earlier version keyed it off
`pointerInside`, which is true anywhere on a surface that spans the screen, so the
tab sprang out on any pass across the bar — the status cluster behaving like a
whole-bar affordance is what made it feel greedy. A widget bound to `notch-toggle`
counts as a handle too (`widgetTogglesNotch`), so anyone who wants an arrow in the
end lane gets hover-reveal on it for free; the shipped defaults do not place one,
because two controls for the same thing on a bar this small is clutter.

Geometry that follows from this:

- The bar surface is **always** tall enough for the expanded notch. Resizing a
  layer surface per toggle blanks it for a frame, and the animation would stutter.
  The extra area is transparent.
- Only the **notch node's height** animates, from 0 to `notchDepth`. Nothing about
  the surface, exclusive zone or window layout changes when it opens, so the
  desktop underneath never reflows.
- The exclusive zone stays at the bar thickness, so opening the notch does not
  push windows down.
- The input region gains the notch rect only while expanded, so the transparent
  band below the bar stays click-through — on both the plain and the auto-hide
  (sliding bar) paths.

Animation (2026-11-23, `Bar::animateNotchReveal`): one progress value per
instance, 0 to 1, drives the drawn tab height, the click band and the widget
opacity. Opening runs `Style::animNormal` with `EaseOutCubic`, closing the
shorter `Style::animFast`; an interrupted slide reverses from wherever it is.
The hosted widgets sit at their final depth and are clipped by the tab, so they
emerge from under the bar instead of squashing; their opacity holds back for the
first third so the shape lands before the icons. The surface input region is
re-sent every frame of the slide, because the compositor only knows the last
region sent and a retracted tab must not leave a dead strip over the bar.

State: `notch_expanded_by_default` (false), plus the existing `notch_width`,
`notch_depth`, `notch_radius`, `notch_concave`.

Contents when expanded: the status cluster — network, bluetooth, battery and the
system tray. The left island tray is removed in the same change, since the notch
replaces it.

Build order:

1. Config fields (done: `BarConfig::notch`, width, depth, radius, concave).
2. Surface height includes the notch depth; notch node drawn with a static height.
3. Animate height on toggle; arrow button in the end lane; input-region gating
   (done, plus the tab itself as a toggle).
4. Move the status widgets in; delete `[bar.tray]` (done).

Steps 1-2 produce an empty notch shape, which is the fastest way to judge the
silhouette before any widget moves.

### Concrete code path (scouted 2026-11-23)

The bar draws its own body as a single rounded-rect node, so the notch can be a
second node beside it rather than a new surface:

| Step | Where |
|---|---|
| Surface must grow by the notch depth | `bar.cpp:797` — `spec.surfaceHeight` for the horizontal/top case |
| Draw the notch (square top, rounded bottom, same fill/border) | `bar.cpp:3657` — the `RoundedRectStyle bgStyle` block that fills `instance.bg` |
| Keep clicks passing through the notch body | `bar.cpp:3330-3352` — `setInputRegion`, which already computes per-widget rects |
| Place the status widgets inside the notch | `bar.cpp` lane layout (`layoutBarSections`) |
| Config: width, depth, enable | `config_types.h:141` `BarConfig` + `config_schema.cpp` bar table |

Staging: the first build should show an **empty notch silhouette** — surface
extended, shape drawn, nothing inside. That is the fastest way to judge whether
the shape reads correctly before any widget moves into it. Widgets follow once
the geometry is agreed.

### Ordering constraint

Removing `[bar.tray]` and adding the notch must ship **together**. Deleting the
tray first would drop network, bluetooth, battery and the tray from the desktop
until the notch lands, because the notch does not exist yet. The removal is one
line of config; it just has to happen in the same change as the surface that
replaces it.


