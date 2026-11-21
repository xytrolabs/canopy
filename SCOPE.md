# Scope

Canopy is Xytro Labs' desktop environment: a native Wayland shell on its own
compositor, **canopywc**, built on the Noctalia v5 shell foundation. It is a full
desktop environment, not a shell alone — the compositor, the shell, the session
and the greeter ship together and are developed together.

That is the one structural difference from the project Canopy forked. Noctalia
deliberately stops at the shell and leaves window management to someone else.
Canopy owns the whole stack, because the things users keep asking for — window
decorations that match the panels, blur that is real, an overview that feels
native, focus and input that behave consistently — are compositor work. Owning
only half of it means every visual decision ends at a boundary the project cannot
cross.

This file records what Canopy takes on and what it declines, so a request gets a
predictable answer instead of a case-by-case one.

See [docs/IDENTITY.md](docs/IDENTITY.md) for the design decisions these lines
serve, [docs/COMPOSITOR_FORK.md](docs/COMPOSITOR_FORK.md) for why the compositor
is part of the product, and [ARCHITECTURE.md](ARCHITECTURE.md) for the invariants
reviewers enforce.

## In scope

- Bugs, crashes, regressions, and protocol misbehavior in anything Canopy already
  does, in the shell **or** the compositor.
- Refinement of the surfaces that already exist: bars and their widgets, dock,
  launcher, control centre, notifications, wallpaper, lock screen, idle
  behaviour, session actions, clipboard history, OSDs, tray, and desktop widgets.
- **Compositor behaviour**: window management, decorations (SSD and CSD), tiling
  and layout, the workspace model, overview, focus and input routing, screen
  effects (blur, shadows, animations), output management, HDR, gamma and colour,
  and the session lifecycle. This is the difference from upstream, and it is core
  work here.
- Configuration keys that expose behaviour Canopy already implements, plus IPC
  actions for state it already tracks — in both the shell and the compositor.
- Wayland protocol support either half needs.
- Correct behaviour on scaled outputs, multiple monitors, hotplug, and on every
  GPU vendor Canopy claims to support. A payload that renders on one vendor's
  drivers and not another's is a bug, not a limitation.
- Theming, palettes, icon and cursor packs, and templates that keep the desktop
  visually consistent.
- Plugin API surface that lets features outside the core live as plugins.
- Documentation, translations, packaging across major distros, and test coverage
  for all of the above.

## Out of scope

- **Replacing desktop applications and system services.** File management,
  removable-drive mounting, printer management, and screen mirroring or casting
  belong to dedicated tools. Login and display greeting live in
  [greeter/](greeter/).
- **Features that are useful to some users but not essential to the desktop.**
  Extra bar widgets, launcher providers, panels, hardware-specific controls, and
  third-party service integrations belong in plugins.
- **Toolkits and other rendering stacks.** No Qt, no GTK, no web views. UI is
  built from `src/ui/controls/`; window decorations from
  `compositor/src/scene/`.
- **Configuration languages other than TOML**, and compatibility aliases,
  migration readers, or silent fallbacks for renamed keys, IPC names, or paths.
  A migration that rewrites a file once, loudly, is fine; a reader that keeps a
  dead alias alive forever is not.
- **Patching vendored code** under `third_party/`. Changes to the compositor fork
  belong in `compositor/`, which Canopy owns outright.
- **A plugin permission or sandbox model.** Plugins are trusted Luau code,
  equivalent to a user-owned script.
- **Feature parity with another desktop as the motivation.** "GNOME has this"
  describes GNOME, not a problem you have.
- **Per-compositor or per-application special cases** outside
  `CompositorPlatform` or the compositor's own backend abstraction, or ones a
  plugin or script can already handle.

"Out of scope" is not a verdict on the idea. It means the work does not belong in this project, at this stage, with this maintenance budget.

## How a request is judged

1. **Does it need the desktop core?** If the greeter, a dedicated application, a
   script, or a plugin can do it, that is where it belongs.
2. **Does it extend something that exists, or open a new front?** Sharpening
   current behavior beats adding surface.
3. **Does it fit the existing stack?** A feature that needs a new dependency,
   toolkit, or machinery of its own costs far more than its diff.
4. **Does it work on hardware we do not own?** Every graphics path is tested on
   NVIDIA, Intel and AMD, or it is not tested. Assuming the author's GPU is the
   default has already shipped one desktop that rendered nothing for half its
   users.
5. **Who maintains it in a year?** Every option, key, widget, and code path is
   carried forward and re-tested across every supported GPU and distro.

A request that survives all five is worth an issue. One that does not is still
worth a conversation, just not a tracking issue.

## Where to raise things

- **Bug or regression:** open an issue on
  [xytrolabs/canopy](https://github.com/xytrolabs/canopy/issues). These are always
  welcome, including small ones. Include your GPU vendor — it has mattered before.
- **Idea, question, or "would you consider":** open a discussion first. It is
  faster than an issue and it survives being wrong.
- **Large or invasive pull request:** agree on the change before writing it. An
  unsolicited rewrite can be declined on scope alone, and nobody enjoys that
  outcome.

This file is not a promise that the answer stays no forever. Scope widens deliberately, when the foundation is stable enough to carry the addition, and it is recorded here when it does.
