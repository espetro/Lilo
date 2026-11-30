# Blank-frame injection cost

What Lilo's injection adds to a blank (`about:blank`) iframe insertion, measured with
`make script-bench FRAMES_ONLY=1` (round-robin columns, reversed order every other round, trimmed
mean of 12 rounds; ratios within one run are stable, absolute values drift with system load). The
`xctest` binary that runs it hangs under testmanagerd on this machine ("test runner hung before
establishing connection"); `build/xctest-bench.sh` invokes the test bundle directly and is how every
number here was produced.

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

## Memory, 200 and 400 kept blank frames (RSS delta over plain, forced GC)

| frames | plain MB | bridges MB | lilo MB |
|---|---:|---:|---:|
| 200 | 48-77 | 184-206 | 188-191 |
| 400 | 90 | 332-356 | 358 |

- Kept blank frames RETAIN: ~0.7 MB/frame live in the bridges and lilo columns, and removal
  releases none of it (`mem after remove` equals the live delta within noise, every run). This is
  retention, not churn: a page that keeps frames open (LinkedIn's reCAPTCHA working frames) holds
  ~0.7 MB per frame indefinitely.
- The retention is per-frame realms created for the injection worlds: `pw0` (toolkit + relay, one
  user script per world) alone retains ~0.6 MB/frame (121-135 MB/200 over plain), so the cost is
  WebKit's per-world/per-user-script per-frame cost, not the scripts' contents. Per-module memory
  deltas sit inside run-to-run noise (3-165 KB/frame spread across three runs).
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

1. The time lever that remains is fewer injected scripts or worlds per frame, not slimmer module
   bodies. The 0.5 ms/frame target set earlier is not reachable without touching WebKit's per-world
   frame cost (fork investigation) or cutting a world.
2. Memory is a retention problem: the amplification the LinkedIn recording showed is kept frames
   retaining ~0.7 MB each. Fewer scripts shrink it proportionally (each user script in a named
   world costs a realm), but the structural fix is a WebKit-side per-frame world cost, not a Lilo
   allocation fix.
3. Host-restricted injection via the match-pattern SPI (`ExtensionUserScripts.makeMatchingUserScript`)
   recovers only the ~20 us/frame of the two self-guarding modules (~1%); not worth the added
   private-API surface on the injection path. Not pursued.
