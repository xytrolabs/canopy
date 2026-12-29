# Third-party licences

Canopy's own source is XPL-1.0 (`LICENSE`, `NOTICE`). Everything below is
someone else's work, shipped with Canopy under its own licence. The texts are in
the repository next to each component and, for the prebuilt payload, in
`share/canopy/licenses/`.

| Component | What it is here | Licence | Text |
|---|---|---|---|
| Umbriel / Noctalia | `compositor/` — `canopywc` | MIT | `compositor/LICENSE`, `LICENSE-MIT` |
| DuX shell core | `products/canopy/runtime/vendor/dux-core` | MIT | `products/canopy/runtime/vendor/dux-core/LICENSE` |
| Noctalia (upstream of the whole tree) | inherited shell and docs | MIT | `LICENSE-MIT` |
| Quickshell | `products/canopy/shade/vendor/quickshell` — the QML engine | LGPL-3.0 **and** GPL-3.0 | that directory's `LICENSE` and `LICENSE-GPL` |
| Qt 6 | bundled Qt runtime in the payload (`bin/qs`, `lib/libQt6*`) | LGPL-3.0; a few add-on modules are GPL-3.0 | `share/canopy/licenses/LGPL-3.0-only.txt`, `GPL-3.0-only.txt` |
| wlroots | linked into `canopywc` | MIT | `compositor/LICENSE` |
| fzy, luau, wuffs, material_color_utilities | `third_party/` | MIT / Apache-2.0 | `third_party/*/LICENSE*` |
| Material Symbols Rounded | icon font in the shell tree | Apache-2.0 | `Apache-2.0.txt` |
| JetBrains Mono, Inter | UI fonts in the shell tree | OFL-1.1 | `OFL-1.1.txt` |
| Wayland protocol XML | `protocols/` | MIT | upstream headers |

## Why XPL-1.0 and GPL-3.0 in the same product

Canopy's own source is under the Xytro Public License 1.0. XPL-1.0 is not a
copyleft licence: it grants use, modification and private distribution freely,
requires attribution and the source of modifications on public distribution, and
reserves commercial use of the Software *as a standalone product* to the
Licensor. It does not, and cannot, relicense anything Canopy did not write.

Canopy bundles Quickshell (LGPL-3.0 / GPL-3.0) and Qt 6 (LGPL-3.0). Those are
separate works aggregated with Canopy, and they stay under their own licences:

* **the source files we wrote** are offered under XPL-1.0, with the attribution
  NOTICE that licence requires;
* **the bundled components** — Quickshell, Qt, wlroots, the MIT parts — remain
  under their original licences, and their copyright notices are retained;
* **a release as a whole** is an aggregate: the payload somebody downloads
  contains XPL-1.0 code and GPL-3.0/LGPL-3.0 components side by side, each under
  its own terms. Nothing in XPL-1.0 adds a restriction to the GPL code, so no one
  loses the rights GPL-3.0 gives them over it.

What this rules out is the opposite direction: a proprietary or
source-available-but-restricted licence for the product as shipped. It cannot be
done while the payload contains GPL-3.0 code, whoever wrote the rest.

## LGPL obligations for the bundled Qt

The payload ships Qt 6 libraries so that "Canopy is installed" does not depend on a
distribution package. LGPL-3.0 allows that, provided:

* Qt stays dynamically linked and replaceable — it is; the libraries are ordinary
  `.so` files in `lib/`, and `LD_LIBRARY_PATH` / `$ORIGIN` runpaths are the only
  coupling, so a user can substitute their own Qt build;
* the licence text travels with it — `share/canopy/licenses/` in the payload;
* the source is obtainable — Qt's source is published by the Qt Project, and the
  exact version is recorded in `share/canopy/shade/VERSION` and the build logs.

If a future release changes how Qt is linked (static, or a build flag that stops
replacement), this section has to change with it.
