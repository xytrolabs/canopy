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
