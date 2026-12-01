# Vendored: Dux Modular Shell (upstream)

This directory is **upstream code, not ours**. It is here so Canopy's shell is
actually a fork of something, rather than a reimplementation that happens to share a
name.

| | |
| --- | --- |
| Upstream | https://github.com/duxlabs-dev/dux-shell |
| Commit | `baa001e` (2026-11-26) |
| License | MIT — Copyright (c) 2025 Avenge Media LLC (`LICENSE` alongside) |
| Vendored | `quickshell/` (the shell), `dux-qml-common/` (the `DCommon` QML library) |
| Not vendored | `dux-qt-base/` (native Qt base), `core/` (the Go daemon), `assets/`, docs |
| Size | ~53 MB, 1 357 QML files |

## Why these two trees

`quickshell/` imports its shared library through a symlink,
`quickshell/DCommon -> ../dux-qml-common/DCommon`. Both trees have to be siblings or
every import fails with `unresolvable import ".../DCommon/Common"`, which is exactly
what happened before the submodule was fetched. Copying the symlink without its
target is the failure mode to avoid.

`dux-qt-base/` is a native Qt module and **no QML in the tree imports it**; the shell
loads and generates its theme without it (verified by moving it aside and running).
It is left out because a 4 MB C++ tree with a CMake build has no place inside a QML
shell folder. If a component later needs one of its types, vendor it then, and say so
here.

`core/` is upstream's Go daemon. Canopy has its own in `../src/` — that is the fork's
job, not upstream's.

## Running it

```sh
dms run -c products/canopy/shade/quickshell
```

`dms` is the installed daemon and sets up the QML import paths; `qs -p` alone does not
resolve `DCommon`. On Mahogany today this loads and draws, then reports:

```
WARN qml: [CompositorService] Unrecognized Wayland socket owner: canopywc — falling back to env detection
WARN qml: [CompositorService:1873] No compositor detected
```

That is the fork's first task, not a packaging problem: Dux is a client of a
compositor's IPC, and Mahogany answers in its own vocabulary.

## Updating

```sh
sh scripts/vendor-dux.sh            # re-vendor from upstream master
sh scripts/vendor-dux.sh <ref>      # ... from a specific tag or commit
```

The script clones shallow into a temp dir, fetches the two submodules, replaces
`quickshell/` and `dux-qml-common/`, and prints the new commit. It does **not** touch
anything else — our changes live outside these two trees wherever possible, and where
they cannot, they are listed in `FORK_CHANGES.md`.

## The rules for changing vendored code

1. Prefer a file **outside** this tree: our daemon (`../src/`), a launcher script, a
   config, a theme.
2. If a vendored file must change, list it in `FORK_CHANGES.md` with one line of
   reason, so an upstream fix can be adopted instead of merged around.
3. Never leave a change here unexplained. The next `vendor-dux.sh` run discards it.
