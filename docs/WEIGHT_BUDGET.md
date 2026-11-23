# Weight budget

Canopy is supposed to stay lightweight. That is a product requirement, not a
preference, so it gets numbers and a measurement method rather than adjectives.

This document is the tie-breaker: if a feature cannot fit the budget, the
feature changes — not the budget.

## What to measure

**Anonymous memory is the number that matters.** File-backed pages (`RssFile`)
are clean and reclaimable: under pressure the kernel drops them and nothing
breaks. Anonymous pages cannot be reclaimed without swap.

```
# Irreclaimable, per process — the number to optimise
awk '/RssAnon/' /proc/<pid>/status

# Full split, when you need to know where it went
awk '/^(VmRSS|RssAnon|RssFile|RssShmem|Threads)/' /proc/<pid>/status
```

`RSS` overstates cost (it counts shared libraries once per process) and
`smaps_rollup` can be denied on hardened or sandboxed compositors, so `status`
is the portable source. Report `RssAnon` unless a full PSS breakdown is needed.

## Measured baseline, 2026-11-22

Two 1920x1080 outputs, NVIDIA, live session, ~66 minutes uptime.

| Process | anon | file | shmem | total |
|---|---|---|---|---|
| `canopy` (shell) | ~130 MB | ~100 MB | — | 231 MB PSS |
| `canopywc` | ~105 MB | 79 MB | 26 MB | 205 MB PSS |
| **Canopy total** | **~235 MB** | ~180 MB | ~26 MB | **~436 MB** |

Reference points measured on the same machine, same day:

| Compositor | anon | file | total |
|---|---|---|---|
| `cosmic-comp` | 80.8 MB | 130.3 MB | 233 MB RSS |
| `kwin_wayland` | 123.9 MB | 240.0 MB | 393 MB RSS |

Notes that keep these honest:
- ~50 MB of the shell's `RssFile` is the NVIDIA shader compiler
  (`libnvidia-gpucomp` + `libLLVM`), not Canopy code.
- COSMIC's compositor alone is 233 MB RSS with no panel or session daemon, so
  "under 200 MB total" is not a standard anything meets — including the
  reference it came from.

## Budget

| | Now | Budget | Rationale |
|---|---|---|---|
| Shell anon | ~130 MB | **≤ 110 MB** | caches are the lever; base state should not grow |
| Compositor anon | ~105 MB | **≤ 85 MB** | COSMIC proves ~81 MB is achievable |
| **Total anon** | ~235 MB | **≤ 195 MB** | the number a 4 GB machine feels |
| Startup to first frame | — | no regression | measured per release |

## Rules that keep it there

1. **Effects default off.** Blur, shadows and shader effects are opt-in, gated by
   `[shell.performance] effectsEnabled` and `[appearance.blur] enabled`. A default
   install pays for none of them.
2. **Caches are bounded in bytes, never by entry count.** One full-screen entry at
   1080p is 8 MB; a count-based bound is not a bound. Any new cache declares a
   byte budget and prunes on insert.
3. **No new always-on threads or daemons for a feature.** A feature that needs a
   resident worker must justify it against the budget, and must idle at zero CPU.
4. **New UI reads existing config.** Features that surface existing data (rule
   editors, settings pages) add no runtime cost beyond the window itself.
5. **A regression needs a measurement, not an opinion.** Record the before/after
   numbers in the change description.

## Verifying a change

1. Restart the session with the change.
2. Sample `RssAnon` for `canopy` and `canopywc` after two minutes of idle.
3. Compare against the budget table. Anything over budget is a blocker, not a
   follow-up.
