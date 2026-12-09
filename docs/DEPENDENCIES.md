# Dependencies

Canopy is one payload plus a contract with the distribution it runs on. This
document says exactly where the line is, because a desktop that hides it produces
installs that look complete and start to a black screen.

## What the payload carries

Everything Canopy builds from its own pinned sources:

| Piece | Path in the payload |
| --- | --- |
| `canopywc` — Mahogany, the wlroots/Umbriel compositor | `bin/canopywc` |
| `canopy-shade` (Shade) or `canopy-go` (Shade-Go) | `bin/` |
| `canopy-runtime` — the Go backend, vendored Dux core | `bin/canopy-runtime` |
| `qs` — Quickshell, the QML engine, with its Qt6 runtime | `bin/qs`, `bin/qt.conf`, `lib/qt6/` |
| the QML tree / shell resources | `share/canopy{,-go}/…` |
| the compositor's libraries (`$ORIGIN/../lib` rpath) | `lib/` |
| session entry, defaults, keybinds | `share/wayland-sessions`, `/etc/xdg/canopy{,-go}` |

A correct install of the package alone gives you a compositor, a shell, a session
and defaults. It does not give you the programs they spawn.

## What the distribution provides

No QML engine. `quickshell` used to be the one that mattered most - `qs` is a Qt
binary that has to match the host's Qt, so it was linked at runtime rather than
vendored, and without it the bar loaded and drew nothing. It now ships inside the
payload with its own Qt6 (`scripts/bundle-quickshell.sh`), so a machine whose
repositories do not carry quickshell - every distribution except Arch - can run
Shade.

What is left is the tools and services the shell calls out to: portals, PipeWire,
NetworkManager, Bluetooth, `grim`/`slurp`, `wl-copy`, `upower`, polkit. None of
them can be bundled: they are D-Bus services or programs that must match the
running session.

The canonical list is `scripts/lib-distro.sh` → `canopy_host_deps`. One line per
dependency:

```
level | command | arch | fedora | debian | suse | why
```

- `level` is `required` (the desktop is not usable without it) or `recommended`
  (one feature is missing).
- `command` is what is actually tested, with `command -v`. Package names only
  build the install hint, so a stale package name produces a wrong suggestion,
  never a wrong diagnosis.
- `why` is printed to the user, so it says what stops working, not that something
  is "missing".

Run it from a checkout with:

```sh
sh scripts/canopy-host-deps            # missing dependencies and the install line
sh scripts/canopy-host-deps --required # only what genuinely blocks the desktop
sh scripts/canopy-host-deps --json
```

Exit codes mirror `xpkg check`: `0` everything present, `10` something missing,
`1` could not tell.

## Why not `"deps"` in `xpkg.json`

Because that field cannot express this, and using it would break installs.
Verified in the client (`willow-de/scripts/xpkg`, `install_one`):

```python
for dep in pkg.get("deps", []):
    if not os.path.exists(installed_path(dep)):
        if find_package(doc, dep) is None:
            die(f"{name} needs '{dep}', which the repository does not carry")
```

`deps` names other **xpkg** packages and is resolved recursively before the
payload is downloaded; a name the repository does not carry aborts the install.
A `"quickshell"` there would not declare a dependency, it would make
`xpkg install canopy` fail on every machine.

The client does look after one class of host dependency by itself: it walks every
ELF file in a payload, runs `ldd`, and resolves missing sonames to Arch packages
through `pacman -F` (see `check_libraries` / `soname_packages`). That covers linked
libraries — which is why `lib/` can be trusted — but not a program that is spawned
(`qs`, `grim`, `nmcli`) and not anything reached over D-Bus. Those are exactly the
dependencies that leave a session running with an empty bar, which is why they need
a declaration of their own.

So `"deps": []` in the manifests is deliberate and documented at the point where
it is written (`scripts/build-shade.sh`, `scripts/build-xpkg.sh`), not an omission.

## How the declaration is used

The table and its checker ship inside the package at
`share/canopy{,-go}/host-deps/`, so an installed machine — which has no source
tree — asks the same questions a checkout does:

| Moment | What happens |
| --- | --- |
| `xpkg install` | `post-install.sh` runs the checker; missing packages are printed with the install line for this distribution. Not fatal: the hook's status is only a warning to the client. |
| session start | `canopy-session` runs it once, prints what is missing and records the list in `~/.cache/canopy{,-go}-session.log`. Not fatal — the compositor, which genuinely is required, is checked separately. |
| `canopy-shade --doctor` | Reports the same list, and counts missing `required` entries as an incomplete install. |
| startup preflight | A missing `bin/qs` stops the shell with "this install is incomplete: bin/qs is missing from the payload" - it is a fact about the install, not a package to go and find. |

## Development machines

```sh
sh scripts/deps.sh plan      # what this machine is missing (read-only)
sh scripts/deps.sh install   # install it, with sudo, after asking
sh scripts/deps.sh build     # what building from source needs
```

`plan` and `install` both read `lib-distro.sh`, so there is exactly one list to
update when a distribution renames a package.
