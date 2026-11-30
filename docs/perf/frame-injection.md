# Blank-frame injection cost

What Lilo's injection adds to a blank (`about:blank`) iframe insertion, measured with
`make script-bench FRAMES_ONLY=1` (round-robin columns, reversed order every other round, trimmed
mean of 12 rounds; ratios within one run are stable, absolute values drift with system load). The
`xctest` binary that runs it hangs under testmanagerd on this machine ("test runner hung before
establishing connection"); `build/xctest-bench.sh` invokes the test bundle directly and is how every
number here was produced.

Time rows are comparable across columns of one run. Memory rows are NOT: every web view of a run
shares WebContent processes, so a multi-column RSS delta measures who held the shared process last.
Memory numbers here come from single-column runs (`LILO_SCRIPT_BENCH_ONLY=<label>`), repeated, and
are compared against a plain column from the same shape of run.

## Time, 30 blank frames (medians of three 2026-11-29 runs)

| column | ms/30 over plain | us/frame |
|---|---:|---:|
| plain (WebKit intrinsic) | 5.4-5.9 total | ~190 |
| bridges (toolkit + relay + modules) | +13.5 | +450 |
| lilo (+ filter scripts) | +19.9 | +663 |
| toolkit + relay only (pw0) | +7.3 | +243 |
| costliest module (notifications) | +2.4 over pw0 | +80 |
| typical module | +0.3-1.2 over pw0 | +10-40 |
| meet / webstore modules | +0.3 / -0.1 over pw0 | +10 / -3 |

Modules self-guard on hostname (meet, webstore) or patch rarely-used APIs; no module body exceeds
80 us/frame. The removable-by-rewrite cost is not in module bodies.

## Memory, kept blank frames (RSS delta over plain, forced GC)

**Measure one column per run.** Every web view of a run shares WebContent processes, so a
multi-column RSS delta measures who held the shared process last, not who allocated it. A 21-column
attribution run swung -200..+300 MB and looked like noise; the 3-column runs looked stable and
wrong. `LILO_SCRIPT_BENCH_ONLY=<label>` (or `make script-bench ONLY=<label>`) keeps one column, and
the numbers below are single-column runs of 400 kept blank frames, repeated.

| column | MB over 400 frames | per frame |
|---|---:|---:|
| plain (no injection) | 62-90 | ~0.2 MB |
| one empty user script, page world | 160-172 | ~0.25 MB |
| 2 / 4 / 8 empty scripts, one world | 159-172 | ~0.25 MB |
| one script in each of 1 / 2 / 3 named worlds | 164 / 239 / 260 | 0.25 / 0.44 / 0.49 MB |
| script source 1 KB / 72 KB / 720 KB | 159 / 164 / 158 | ~0.25 MB |
| `pw0` (toolkit + relay, two worlds) | 176-263 | ~0.55 MB |
| `pwh1` / `pwh2` (six modules each) | 361 / 300 | 0.90 / 0.75 MB |
| bridges (production) | 380 | 0.95 MB |
| lilo (production) | 396-401 | ~1.0 MB |

- Kept blank frames RETAIN: removal releases none of it in any run (`mem after remove` equals the
  live delta). A page that keeps frames open (LinkedIn's reCAPTCHA working frames) holds ~1 MB per
  frame indefinitely. This is retention, not churn.
- **The law: retained cost scales with worlds, not with script count or content.** One empty script
  in one world costs ~250 KB/frame; a second, third and eighth script in the same world are free;
  the script's size is retained nowhere (1 KB and 720 KB measure the same). Each additional world
  with a script adds ~180-190 KB/frame.
- Production `bridges` and `lilo` sit at ~1 MB/frame, close to `pwh1` + the filter scripts, so the
  cost is the number of worlds Lilo injects into (page world, bridge world, plus each named world a
  module needs), not what the scripts contain.
- The churn component measured earlier (~0.5 MB/frame of allocation during insertion, released by
  GC) still exists on top of the retention and explains the allocation-volume pressure during frame
  storms.

## Scriptlet table read cost (buffer API surface, closed direction)

`window.webkit.buffers.<name>` exposes exactly `asLatin1String()` and `asUTF16String()`: full-buffer
conversions only. `asUTF8String` was removed upstream (WebKit 313264@main) because it defeats the
shared-memory win, and no partial-read, slicing or typed-array view API exists; upstream notes
read-only array buffers (tc39/proposal-immutable-arraybuffer) as the future primitive. The 865 KB
`asLatin1String()` per frame (~270 us) is the API's floor until such an accessor ships: partial
conversion is not possible from web-visible JS today. Direction closed.

## Consequences for fixes

The lead: **retained per-frame cost scales with the number of worlds Lilo injects into, not with
what the scripts contain.** One empty script in a world costs ~250 KB/frame; a second script in the
same world is free; the script's source size is retained nowhere. Each extra world with a script
costs another ~180-190 KB/frame. Production `lilo` retains ~1 MB per kept frame, and `pwh1`
(six modules) alone retains 0.90 MB/frame against `pw0`'s 0.55, so the module *sets* differ by
more than noise even though their bodies are cheap in time.

That points at a concrete, Lilo-side lever the earlier plan missed: **how many worlds the injection
needs.** Concretely worth measuring next:

1. How many distinct worlds does production Lilo inject into a frame today (page world, bridge
   world, one per module group, filter scripts' worlds)? The `mw1`/`mw2`/`mw3` law says each is
   worth ~180 KB/frame.
2. Can the modules share fewer worlds (one named world for all of them, or the bridge world)? The
   bridge-isolation design is the constraint to check against.
3. Do the filter scripts need their own worlds, or can they ride the existing two? The `lilo` vs
   `bridges` gap (396 vs 380 MB) says the filter scripts cost little; the page/bridge world pair
   is the expensive part.

Time and memory share the same lever (fewer worlds), so one investigation serves both. The
remaining questions for that investigation:

- Is the ~250 KB/frame per world WebKit's per-frame realm cost (a fork-side fix, upstreamable) or
  something Lilo does per world (a Lilo-side fix)? The `mw*` columns say a world with one script
  costs the same as the page world, which smells like WebKit's per-world per-frame overhead.
- Does the cost scale with the number of *frames* or with the number of *worlds per frame*? Both
  readings are consistent so far; 400 frames x 1 world and 1 frame x 400 worlds would separate
  them.

Still open, and worth one live session: PR 5's extension amplification (Proton's `webRequest` +
`requestBody` over every XHR). It is churn-side only, so it explains part of the allocation
pressure but none of the retention above.

Host-restricted injection via the match-pattern SPI (`ExtensionUserScripts.makeMatchingUserScript`)
recovers only the ~20 us/frame of the two self-guarding modules (~1%); not worth the added
private-API surface on the injection path. Not pursued.
