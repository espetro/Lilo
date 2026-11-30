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
| no script (empty user-script column, `p0`) | 62-66 | ~0.15 MB |
| 1 empty script, page world (`p1`) | 158-172 | ~0.4 MB |
| 2 / 4 / 8 empty scripts, one world (`p2`/`p4`/`p8`) | 146-172 | ~0.4 MB |
| script source 720 KB (`src720k`) | 158-172 | ~0.4 MB |
| one script per named world (`mw1`/`mw2`/`mw3`) | 152 / 114-239 / 260 | too noisy to read (see below) |
| `pw0` (toolkit + relay, two worlds) | 176-263 | 0.55 MB, wide spread |
| `pwh1` / `pwh2` (six modules each) | 361 / 300 | 0.90 / 0.75 MB, stable |
| bridges (production) | 380 | 0.95 MB, stable |
| lilo (production) | 396-401 | ~1.0 MB, stable |

- Kept blank frames RETAIN: removal releases none of it in any run (`mem after remove` equals the
  live delta). A page that keeps frames open (LinkedIn's reCAPTCHA working frames) holds ~1 MB per
  frame indefinitely. This is retention, not churn.
- **Stable and reproducible:**
  - One user script anywhere in the injection costs ~0.25 MB/frame over the no-script baseline
    (`p0` 0.15 → `p1` 0.4), whatever its size or count: script count 1-8 and source sizes 1 KB to
    720 KB all measure the same within noise. Content and count are not retained.
  - The production columns are reproducible to a few MB: `bridges` 380 twice, `lilo` 396-401,
    `pwh1` 361 twice, `pwh2` 300 twice. Module *sets* differ by far more than noise (pwh1 vs
    pwh2 = 60 MB/400 frames), so which modules are installed matters even though their bodies are
    cheap in time.
- **Unstable, treat as open:** the worlds law. `mw1` reads 152-171, `mw2` 114-239 (the first run's
  239 looks like an outlier the repeats contradicted), `mw3` has one run (260). `pw0` spread 176-263.
  "Each world adds ~180 KB/frame" was written from the first pass and the repeats did not hold it
  up. What remains true regardless: per-world overhead is implicated (`p0` costs something with no
  script at all once a script exists... actually `p0` = no scripts, and plain = no world, so the
  0.15 MB of `p0` over plain is one web view existing), and world *count* plausibly matters —
  `pwh1` (six modules) vs `pw0` (none) differ by ~0.45 MB/frame with identical script *kinds* —
  but the controlled experiment to isolate it has not converged. It needs more repetitions or a
  tighter design (e.g. vary worlds with identical scripts, several runs, outlier handling) before
  it drives a fix.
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

What is established:

- Lilo retains ~1 MB per kept blank frame (production `lilo` 396-401 MB over 400 frames), and
  removal returns none of it. Pages that keep frames open (reCAPTCHA's working frames) pay that
  per frame for the frame's whole life.
- The retained bytes do NOT come from script size or script count: 1 KB and 720 KB sources measure
  the same, and 1, 2, 4 and 8 scripts in one world measure the same. Slimming scripts cannot help.
- Which modules are installed DOES matter for memory even though their bodies are cheap in time:
  `pwh1` (six modules) 0.90 MB/frame against `pwh2` (the other six) 0.75 MB/frame, a 60 MB/400
  frames difference that reproduced across runs. That gap is unexplained by script size, so it is
  the most promising thread to pull: something about a module's *shape* (what it patches, what it
  leaves behind in the frame) retains memory.
- Production `bridges` (380) sits just below `pwh1` (361) plus the filter scripts' small gap
  (`lilo` 396 vs `bridges` 380), so the filter scripts cost ~0.05 MB/frame and the page+bridge
  world pair plus the module bodies cost the rest.

What is NOT established (do not build on it):

- The "each world adds ~180 KB/frame" law. The controlled `mw1`/`mw2`/`mw3` experiment did not
  converge (mw2: 239 in the first run, 114-117 in the repeats), and `pw0` itself spread 176-263.
  Until that experiment is repeated properly, "worlds are the lever" is a hypothesis, not a
  finding.

Next steps, in order of expected value:

1. Repeat the module-set comparison with more runs and the same single-column discipline, then
   find what the six modules of `pwh1` have in common that `pwh2`'s do not (patched prototypes?
   accessors installed on shared objects? retained closures?). This is Lilo-side and measurable.
2. Re-run the world-count experiment with several repetitions per column and outlier handling.
   If worlds are the lever, it is worth a WebKit-fork question (upstreamable per-frame realm cost);
   if not, step 1 is the only lead.
3. PR 5's extension amplification (Proton's `webRequest` + `requestBody` over every XHR) is
   churn-side only: it explains part of the allocation pressure, none of the retention. Worth one
   live session in the main profile, at low priority.

Host-restricted injection via the match-pattern SPI (`ExtensionUserScripts.makeMatchingUserScript`)
recovers only the ~20 us/frame of the two self-guarding modules (~1%); not worth the added
private-API surface on the injection path. Not pursued.

## Follow-up issues

- [#203](https://github.com/espetro/Lilo/issues/203): find why the injected module set changes a kept
  frame's retained memory (the one concrete lead).
- [#204](https://github.com/espetro/Lilo/issues/204): settle the world-count memory hypothesis with a
  converged experiment.
- [#205](https://github.com/espetro/Lilo/issues/205): measure the main profile's extension
  amplification over an XHR-heavy load.
- [#206](https://github.com/espetro/Lilo/issues/206): `xcodebuild test` hangs locally ("test runner
  hung before establishing connection"), so Swift verdicts need CI and benches need the direct
  `xctest` path.
- [#207](https://github.com/espetro/Lilo/issues/207): schedule `script-bench` as a regression gate
  for frame-injection cost.
