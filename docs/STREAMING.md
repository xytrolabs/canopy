# Streaming

Canopy streams its own desktop to Moonlight clients. `canopy-stream` is the
server: a GameStream host that speaks the same protocol as Sunshine and Apollo,
so every Moonlight client works unchanged, but it is built out of Canopy's own
compositor instead of around it.

This is the design. Nothing here is implemented yet; the sections below say what
exists to build on, what has to be written, and in what order.

## Why not Sunshine

Sunshine works on Canopy today — `compositor/docs/user/streaming.md` documents
the setup — and it is a good server. It is also a guest in the session:

- It captures through `wlr-screencopy`, polling frames, because that is the only
  capture protocol a generic Wayland client can rely on.
- It injects input through `/dev/uinput`, which needs root or `setcap`, and
  which the compositor cannot tell apart from a real keyboard.
- It creates its virtual output by shelling out to `canopywc output-create` from
  a `global_prep_cmd` script, and cleans up with a second script that polls
  `canopywc windows` for five seconds.
- It is configured in `~/.config/sunshine/sunshine.conf`, a second config file
  with its own vocabulary, separate from everything in Settings.
- It cannot see the compositor's damage, so it re-encodes frames that did not
  change, and it cannot ask the compositor to keep effects out of a capture.

Every one of those is a seam Canopy can close, because Canopy owns both sides.

## What Canopy already has

| Need | Already in the tree | Where |
| --- | --- | --- |
| Virtual output, at the client's size and rate | `output-create <name> [WxH@Hz]`, `output-destroy <name>` | `compositor/src/server/ipc_commands.cpp` |
| Capture with damage | `ext-image-copy-capture-v1`, `wlr-screencopy-v1`, `wlr-export-dmabuf-v1` | `compositor/src/server/server.cpp` |
| Input injection | `wlr-virtual-keyboard-v1`, `wlr-virtual-pointer-v1` | `compositor/src/server/server.cpp` |
| Effects out of a capture | `[effects] in_capture` | `compositor/src/config/fields_effects.cpp` |
| Send an app to the stream | `[[window_rule]] default_output`, `default_fullscreen` | `compositor/src/config/config.h` |
| A session to stream | `canopy-session`, headless backend verified | `scripts/canopy-session` |

The compositor side is done. What is missing is the server.

## Architecture

`canopy-stream` is a Wayland client and a network server in one process, next to
`canopy-runtime` in the payload. It is not part of `canopywc`: a network server
must not be able to take the compositor down, and the compositor must not grow a
dependency on an encoder.

```
Moonlight client
      │  GameStream: HTTP(S) pairing, RTSP, control, video, audio, input
      ▼
canopy-stream
      ├── protocol      moonlight-common-c (vendored, GPL-3.0)
      ├── capture       ext-image-copy-capture on the stream's virtual output
      ├── encode        VAAPI / NVENC / software, H.264 and HEVC
      ├── audio         PipeWire capture → Opus
      └── input         wlr virtual keyboard + pointer
      │
      ▼  Wayland + canopywc IPC
canopywc (Mahogany)
      ├── virtual output "stream" at the client's mode
      ├── damage-driven frames
      └── effects.in_capture = false while a session is live
```

### Protocol

`moonlight-common-c` is the reference implementation of the GameStream protocol
and the only sane way to speak it: pairing, the RTSP handshake, the control
stream, the video and audio RTP streams, and the input packet format are all in
there. It is GPL-3.0. Canopy is XPL-1.0 but already ships GPL-3.0 code
(Quickshell, Qt), and `THIRD-PARTY.md` explains why that combination is fine —
the bundled components stay under their own licences and the XPL-1.0 grant adds
no restriction to them. Vendoring it into `third_party/moonlight-common-c/`
follows the same rule as `third_party/luau/`.

The HTTP side (pairing, app list, launch and quit) is not in
moonlight-common-c; Apollo's `nvhttp.cpp` is the reference for what a client
expects. It is a small HTTPS server with a handful of endpoints.

### Capture

`ext-image-copy-capture-v1` is the modern path and the one to build on: the
compositor delivers a frame when the output changes, with damage, instead of the
client polling. `wlr-screencopy` stays as the fallback for a compositor that
does not advertise the newer protocol.

The stream's output is a virtual output created through `output-create` at the
client's resolution and refresh rate, so the desktop renders at exactly the size
being encoded — no scaling, no letterboxing, and the physical monitors keep
their layout.

### Encode

VAAPI on AMD and Intel, NVENC on NVIDIA, and a software fallback so a session
works on a machine with neither. H.264 first; HEVC behind a capability check.
The encoder is the part with the most platform variance, and the part to keep
behind an interface so a new backend is one file.

### Audio

PipeWire capture of the default sink's monitor, Opus-encoded, sent on the audio
stream. The same PipeWire client the shell already links.

### Input

The compositor's virtual keyboard and pointer, not `/dev/uinput`. That means no
root, no `setcap`, and the compositor sees the events as ordinary input — so
keybinds, the lock screen and input capture all behave the same as at the desk.

## What "better suited for Canopy" means

1. **No second config file.** Stream settings live in Canopy's own config and
   Settings, next to everything else. The app list is the desktop's applications,
   not a hand-written `apps.json`.
2. **The virtual output is the compositor's, not a script's.** Created and
   destroyed by the server over IPC, at the client's mode, with no polling loop
   and no window-shuffling script.
3. **Damage-driven capture.** Frames are encoded when the desktop changes, not
   on a timer.
4. **Input the compositor understands.** Virtual devices, so keybinds and the
   lock screen work during a stream.
5. **Effects know about the stream.** `in_capture` is already a config key; the
   server sets it for the length of a session.
6. **The stream is a Canopy session.** The shell, the bar and the settings are
   there, because it is the same desktop on a different output.

## Order of work

1. **Session skeleton** — `canopy-stream` creates a virtual output, opens a
   capture session on it, and logs frames. No protocol, no encoder. This proves
   the Canopy-specific half.
2. **Protocol** — vendor moonlight-common-c, implement pairing and the app list,
   get a client to connect and see a black screen.
3. **Video** — software H.264 first, then VAAPI, then NVENC.
4. **Input** — virtual keyboard and pointer, so the stream is usable.
5. **Audio** — PipeWire capture and Opus.
6. **Settings** — the stream page in Shade, and the config keys behind it.

## Open questions

- **Where does it live?** `products/canopy/stream/` as part of the Canopy
  product, or a third product of its own. It is a Canopy feature, not a separate
  desktop, so the first.
- **Does it ship in the payload?** It adds an encoder dependency (ffmpeg or the
  VAAPI/NVENC headers) to a payload that currently has neither. Either the
  payload carries it, or it is an optional package the settings page offers to
  install.
- **`SCOPE.md`.** Line 51 currently puts screen mirroring and casting out of
  scope. Streaming the desktop to a client is a desktop-environment feature and
  belongs in scope; the line needs to change.
