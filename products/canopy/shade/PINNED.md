# Pinned components

**Rule: once a component is forked, it is ours.** Nothing in a Canopy build is
fetched from, or executed out of, an upstream project. The repository is the
source of truth; a build only compiles and copies what is already here.

That applies to three moments:

1. **Build time** — no `git clone`, no `curl`, no `vendor-*` script that pulls a
   newer tree. `scripts/build-shade.sh` copies `products/canopy/shade/quickshell`
   verbatim and fails if the tree is not self-contained.
2. **Run time** — the shell must not depend on an upstream binary or host. The
   QML engine used to be the one exception: `canopy-shade` looked for `qs` on
   PATH and told the user to install a distribution package, which made the
   flagship the one Canopy product that could not be installed where that package
   does not exist. It is now a Canopy component like the compositor and the
   runtime: built from the vendored source by `scripts/build-panels.sh`, shipped
   in the payload with its own Qt6. There is no open item left here.
3. **Data** — themes, wallpapers, icons and translations ship with the product;
   the shell reads them from its own tree.

## What is pinned

| Component | Upstream | Pinned at | Where it lives | How it is rebuilt |
| --- | --- | --- | --- | --- |
| **Shade** (shell) | DMS — Dux Modular Shell | **2.1.2** tree, vendored and renamed to `Canopy*` | `products/canopy/shade/quickshell/` (1156 QML files, own `DCommon/`) | edits only; no upstream pull. Drift detected by `VENDOR.sha256` |
| **Canopy runtime** (shell backend) | dux-shell core (the DMS Go daemon) | **v2.1.2**, commit `43255a46`, forked, DBus names renamed | `products/canopy/runtime/vendor/dux-core/` (11 MB of Go source, `PINNED` record) | `scripts/build-runtime.sh` → `dist/bin/canopy-runtime`, shipped as `bin/canopy-runtime` |
| **Mahogany** (compositor) | Umbriel | in-tree fork, `canopywc 0.1.0` | `compositor/` | `meson setup`/`ninja` (`scripts/build-wlroots.sh`, `just build`) |
| **Shade-Go** (C++ shell) | — (Xytro Labs code) | `2026.11.23` | `products/canopy-go/` | `meson compile` |
| **Mahogany-Go** (compositor, Go product) | LabWC | runtime `labwc` | product payload | distribution package |
| **Quickshell** (QML engine) | Quickshell | **0.3.2**, tag `v0.3.2`, commit `4f508be5`, vendored | `products/canopy/shade/vendor/quickshell/` | `scripts/build-panels.sh` → `build-panels/src/quickshell`, shipped as `bin/qs`. Built with `X11=OFF`; `CANOPY_PANELS_MINIMAL=1` also drops Hyprland and I3 once the shell stops importing them |
| **CLI11** (build-time) | CLI11 | **2.4.2**, vendored | `products/canopy/shade/vendor/cli11/` | installed into `build-tools/cli11` by `build-panels.sh` |
| **Vulkan headers** (build-time) | Vulkan-Headers | **1.3.290**, vendored | `products/canopy/shade/vendor/vulkan-headers/` | installed into `build-tools/vulkan-headers` by `build-panels.sh` |
| **Fonts** | Space Grotesk, Inter, JetBrains Mono (OFL 1.1) | bundled | `assets/fonts/` | copied into the payload |
| **Wallpapers / mark** | Xytro Labs | bundled | `assets/wallpapers/`, `assets/canopy-mark.svg`, `site-root/canopy.png` | copied into the payload |
| **Toolchain used to build the above** | — | Go **1.27.4**, Meson/Ninja, `rsvg-convert`, Quickshell **0.3.2** | — | recorded here so a rebuild is reproducible |

## Integrity

`products/canopy/shade/VENDOR.sha256` is a SHA-256 of every QML, JS and JSON file
in the vendored tree, sorted by path. It exists so "did anything change behind our
back?" has an answer:

```sh
sh scripts/verify-vendored.sh        # exits non-zero on drift
sh scripts/verify-vendored.sh --update   # re-pin after an intentional change
```

The payload's file mtimes are pinned to `SOURCE_DATE_EPOCH` at pack time, so two
builds of the same tree produce the same archive.

## Open items (still relying on upstream)

1. **Backend source strings.** The runtime is built here from the pinned 2.1.2
   fork and the launcher never looks for a distribution `dms`, but the source it
   was forked from still carries upstream *identifiers* — `DMS_*` environment
   prefixes, some i18n keys, a few log lines. They are ours to rename and are
   being swept; the launch banner, the NetworkManager secret agent
   (`org.canopy.NMAgent`), the BlueZ agent path and the DBus name
   (`org.canopy.runtime`) are already Canopy's.
2. **The theme browser registry.** `Modules/Settings/ThemeBrowser.qml` reads
   `https://xytro.site/canopy/registry/themes/`, mirrored from upstream at
   v2.1.2. The mirror is ours now; refreshing it is a deliberate act, not a
   runtime dependency on GitHub.
