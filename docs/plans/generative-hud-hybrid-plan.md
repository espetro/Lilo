# Generative HUD hybrid plan

Plan for the fork's next arc, written 2026-12-13 against `develop`. Companion to [plugin-surface-plan.md](plugin-surface-plan.md), [agent-plugin-research.md](agent-plugin-research.md), [multi-agent-roadmap.md](multi-agent-roadmap.md) and [agents-config-and-headless.md](agents-config-and-headless.md). This is a plan only; it changes no product behavior by itself.

## Context and posture

Two facts shape everything below.

First, upstream stated in [Alexays/Lilo#533](https://github.com/Alexays/Lilo/issues/533) that v0.22 moves Lilo onto a new web engine of their own. The fork stays on WebKit/macOS for now. Once upstream's engine lands, most upstream diffs stop applying to this codebase, so the cost-benefit of upstreamable design disappears. This plan treats the fork as a hard fork: upstreamability is no longer a design constraint, though engine-agnostic upstream fixes are still cherry-picked while cheap.

Second, the product direction is a browser decomposed into three independently evolvable layers:

1. **HUD**: the chrome the user sees and arranges, rendered from declarative specifications rather than hand-written per-feature UI.
2. **Capabilities**: the composed extension surfaces, namely chrome extensions, the ACP/agent control plane, and the plugin/mod surface, unified under one capability and consent vocabulary.
3. **Engine**: WebKit on macOS today, isolated behind the existing browser-state and tab abstractions so a future engine decision does not rewrite the HUD.

The browser is agent-first in both directions: humans spawn in-app agent conversations or point external ACP/MCP harnesses at Lilo and oversee the sessions; agents use Lilo as a browser surface in place of browser-use, playwright-cli or headless Chrome CDP, including windowless runs.

External evidence: bark's mod system (manifest-declared surfaces across sidebar, toolbar, Little Arc, new tab, commands and detached windows, plus reach-diff consent and agent-managed CRUD) validates the surface-decomposition architecture. Zen Mods validate user demand for chrome customization but are CSS-only theming, a cautionary example of a surface without a real runtime. Neither uses a declarative generative-UI wire format, which leaves the json-render bet ours to prove.

## Phase 0: fork posture (docs, days)

- Record the hard-fork decision and the upstream-sync policy in one ADR-style note: cherry-pick only engine-agnostic fixes, expect upstream value to approach zero after their v0.22 engine lands, re-evaluate then.
- Update [plugin-surface-plan.md](plugin-surface-plan.md) to drop the "upstreamable shape" constraint where it conflicts with the hybrid direction.
- Engine-layer exception: upstream memory and correctness fixes to the WebKit integration are cherry-picked while they still apply, regardless of the hard-fork posture. The #354 fixes are the model case and are already landed in `develop` (`aa041527` sharing user script sources between web processes, `d43abe1f` keeping the user script cache across navigations). Both are engine-integration layer code: WebKit-specific process behavior configured at launch, untouched by HUD or capability work.

## Cross-cutting constraint: minimal WebKit-only layer, Linux-testable everything else

This plan inherits the rule [cross-platform-staged-plan.md](cross-platform-staged-plan.md) already established, and applies it as a hard gate to every phase below: logic lands framework-free by default, AppKit/WebKit code stays confined to thin adapters, and every layer's tests must run in the Linux dev loop (`make linux-checks`, containers) rather than only in macOS windowed CI. Existing proof this is the fork's direction: `AgentCore` is already split framework-free (`b04854ac`), `LiloPluginKit` is Foundation-only by design so its tests run headless on a VPS, and the MCP tool surface already runs in a WebKitGTK container.

Concrete consequences for this plan:

- json-render validation must be Linux-compatible, which weighs heavily toward depending on `JSONRenderCore` (already Linux-compatible upstream) over writing a second validator, and toward keeping `LiloPluginKit` free of Apple frameworks so the whole plugin contract test suite runs on a VPS.
- HUD surface registry, contribution resolution, capability and consent logic are framework-free core modules; the Svelte/chrome side is already platform-independent TS testable with vitest anywhere; only the final compositing and window plumbing is macOS-only.
- Plugin sidecars are host processes and can be anything. The current Tasks sidecar is JXA/osascript, which cannot even be exercised in a Linux container; its contract tests run on macOS, while protocol-level contract tests with portable stub sidecars cover the rest in `linux-checks`.
- Phase 1's headless host harness targets `swift test` in `linux-checks` from the start, not as a follow-up.

### Performance boundary of the Linux-friendly rule

Linux-friendliness is a code-organization and testability property, never a reason to grow the shipped product's resource cost. A browser is always open, so memory discipline outranks portability convenience wherever they conflict:

- Framework-free extraction is memory-neutral: the same logic in the same process, just testable elsewhere. The Linux containers and VPS runners are dev and CI infrastructure only; nothing ships in the macOS product.
- No runtime duplication for portability's sake. A portable runtime that costs resident memory per sidecar (a node or python process per plugin is tens of megabytes) is worse than a lightweight host-native one like the current JXA sidecar, which shares the system's JavaScriptCore. Sidecars already spawn lazily only when their panel or tool is used; that stays a hard rule. Linux coverage of the contract comes from portable test doubles speaking the same JSON-RPC protocol, not from forcing production plugins onto heavier runtimes.
- The declarative representation is itself the memory-efficient architecture. bark-style executable widgets run one isolated frame per mod view, each carrying a web runtime; json-render specs render inside Lilo's existing chrome web view, so a dozen plugin panels cost no additional web processes. This is a concrete reason to prefer the declarative tier as the default and to treat any future executable-component tier as opt-in for mods that genuinely need it.
- Validation and rendering stay in-process. No helper processes, no extra web views, no polling: a surface that costs memory or CPU while unused is a bug, per the project's standing efficiency rule.
- Every phase gate keeps the repo's evidence discipline: memory numbers before and after, measured with the existing bench harnesses (`dde624e3` and successors), in each PR that touches the plugin host, the renderer or surface composition.

## Phase 1: harden the existing plugin surface

The shipped plugins must work before they become the testbed for everything else. Known evidence: the Tasks sidecar passes validation and all five protocol tests, yet the production profile shows capability grants written with an empty `enabledPluginIDs`, and the user reports Tasks never appeared in the UI at all. The failure is therefore in enablement, host wiring or chrome visibility, not in the sidecar protocol itself.

1. **Reproduce live.** Run a Debug build with an isolated `LILO_APP_SUPPORT_DIR`, enable Tasks through the real Settings flow, and trace the chain: `setPluginEnabled` bridge action, `SettingsStore.enabledPluginIDs` write, `pluginPanelRows()`, `pluginPanelsChanged` event, `PluginPanelsHost` render. Fix what breaks.
2. **Make plugins independently testable.** Two harnesses:
   - a headless host harness (test target or `lilo-plugin` subcommand) that spawns a sidecar, handshakes, pushes panel updates and drives actions without the app, so every bundled plugin has an end-to-end contract test;
   - fakeHost support for plugin panels in `ui-preview`, plus a `ui-capture` scenario, so panel chrome is screenshot-testable without a running sidecar.
3. **Observability.** Surface sidecar state in the Settings row: running/stopped/crashed, last error from the captured stderr tail, last handshake latency. A plugin that fails silently today fails visibly.
4. **Fix the enable/grant flow** as root-caused in step 1, including any race between `refresh()` and panel activation.

Exit criteria: Tasks visible and usable end to end; the enable-to-panel-to-action loop covered by an automated test; a broken sidecar produces a visible error in Settings.

Status 2026-12-14: done. The root cause was chrome-side staleness, not enablement: the panels store asked once at startup while the host published only on sidecar pushes, so enabling a plugin never produced its icon in the session (`30b91213`). Tasks verified live end to end in an isolated Debug profile, including the agent-tool round trip. Panels republish on every host mutation; capture scenarios cover the collapsed and open panel in both schemes; sidecar failures surface in Settings with kind and stderr tail (`171e3691` and its row commit); the kit builds and tests green on Linux (63 portable tests, the 27 JXA end-to-end tests macOS-gated) with a `swift:6.4` container job in CI.

## Phase 2: UI representation, adopt json-render

Replace the hand-rolled six-node catalog with the json-render dependency, keeping the security posture.

1. **Spike** `@json-render/svelte` inside `lilo-ui` rendering the Tasks panel end to end, with a Lilo component catalog registered into json-render rather than the default one. Decide catalog membership by what Lilo chrome already owns (text, badge, button, input, row, column at first). **Done (3dd13332)**: pinned 0.23.2 (0.24.0 was inside the 7-day vetting window); the legacy nested tree translates to a flat `{ root, elements }` spec at the chrome boundary and renders through json-render's registry, state store and action bindings; the custom recursive renderer is deleted. Captures pixel-identical in both engines (7/8 byte-identical, one 0.06% AA noise in an unrelated sidebar strip), panel e2e tests pass unchanged, translated specs pass `validateSpec`. Measured cost: +149.1 KB embedded bundle, all in the deferred chunk (zero first-frame cost beyond 336 bytes of shared-chunk repacking). Input values bind `$bindState` to `/inputs/<name>` and ride in the action payload as before, preserving the wire contract.
2. **Validation boundary decision. Done:** `PluginCore` pins `vercel-labs/json-render` 0.23.2 and validates flat specs with `JSONRenderCore` (`validateSpecJSON` at depth 12 and 200 visits, `validateCatalog` for Lilo's six components and `panelAction`) plus narrow checks for prop types, action payloads, cycles and orphans. `repeat`, `slots` and `watch` are rejected at the catalog boundary, and an input must bind `$bindState` to `/inputs/<name>` or its typing never reaches `inputValues`. The element key `__proto__` is never valid: the chrome copies elements into a plain object, where that key would mutate the prototype instead of adding an element. The host is the enforcing boundary; the chrome only shapes untrusted data against the same contract. Unknown components and actions never reach chrome.
3. **Wire format migration. Done:** `panel.update` and `panels/<id>.json` carry `{ root, elements, state }` directly. Tasks and the chrome consume the flat spec with no shim; `translate.ts`, the legacy nested-tree validator and legacy fixtures are deleted. Live panel updates preserve in-progress typing when the input seed is unchanged and adopt deliberate seed changes.
4. **Streaming. Not adopted:** on the migrated Tasks panel (549 B static, 2,342 B at the six-task display cap), JSONL patches save 289 to 1,444 B per update, while host `SpecStreamCompiler` compilation plus the mandatory full validation costs ~2.1x a full decode and validate (0.40 ms vs 0.19 ms) and adds stateful diff, resync and JXA diffing complexity. Full-spec replacement with Svelte's keyed element diffing stays.

Exit criteria: json-render is a real dependency rendering plugin UI in the app; the custom recursive renderer is deleted; validation still happens host-side.

Status 2026-12-17: done (`b231b91a`, `6ba3fa48`). The host validates the flat contract and the chrome shapes untrusted data against it, Tasks emits specs directly, the shim is deleted, and full-spec replacement remains the update wire.

## Phase 3: HUD surface decomposition

1. **Surface registry.** Define surfaces as named, declared regions: notch slots (today), sidebar sections, command palette results, new-tab view, detached windows, settings panes. The registry owns layout rules, size constraints and lifecycle per surface.
2. **Generalize contributions.** `panel:notch` evolves toward surface contributions in the manifest, bark-style: one mod declares where it can appear, the user places or disables each view. Migration path keeps existing manifests working.
3. **Dogfood core chrome.** Migrate one piece of first-party chrome (candidates: downloads stack, meeting cards) to render through the same surface-plus-renderer pipeline as plugins. This is the proof that the HUD can be self-composing rather than a privileged second system.
4. **User customization.** Rearrange, enable and disable surface contributions in Settings. Long-term: the agent writes json-render specs for the user's own HUD, which is the generative endgame.

Exit criteria: at least two distinct surfaces accept plugin contributions; one core chrome feature renders through the shared pipeline.

## Phase 4: capability and consent model

1. **One vocabulary.** Unify the three extension systems' permission languages (chrome extension permissions, ACP client tiers, plugin capabilities) into a shared capability taxonomy with one consent UX, even though enforcement stays per-system.
2. **Reach-diff consent.** bark-style escalation: an update that expands a mod's reach (new host access, new capabilities, page JavaScript, new state lifetime) requires fresh approval; in-scope updates do not interrupt.
3. **Audit.** Extend the existing agent action log / recent-calls surfaces to plugin host-API calls, per plugin, with the same retention rules.
4. **Quotas and lifetimes.** Storage caps, state lifetimes (session vs profile), and cost readouts as first-class manifest concepts.

This phase runs mostly in parallel with phases 2-3 and is deliberately incremental: each step ships when one consumer needs it.

## Phase 5: agent-first browser

Much of this exists in pieces; the phase hardens and unifies it. [agents-config-and-headless.md](agents-config-and-headless.md) and [multi-agent-roadmap.md](multi-agent-roadmap.md) remain the detailed sources.

1. **For humans.** The spawn-and-oversee loop: in-app agent conversations, the Agents space, inbox and session oversight, plus one-click harness connection (stream A of the headless plan).
2. **For agents.** Harden `lilo-mcp`/`agent.sock` into a documented, versioned automation API positioned as a CDP alternative for WebKit: tabs, navigation, DOM read/write, screenshots, network state. Conformance fixtures external harnesses can run.
3. **Windowless operation.** Complete the background-host stream (B1-B4 of the headless plan, parts already built): `--background` in Release, notification-queued consent, resource posture. This is the piece that makes Lilo a credible replacement for playwright/chrome-headless in agent pipelines.
4. **HUD connection.** Agent sessions and their state become surface contributions, so oversight UI is itself composable rather than hardcoded.

## Sequencing and gates

Phase order is 0, 1, 2, then 3 with 4 in parallel, 5 continuous throughout. The ordering logic: phase 1 makes the existing surface a trustworthy testbed; phase 2 settles the representation before the registry multiplies consumers of it; phase 3 multiplies surfaces only once the representation is a maintained dependency rather than custom code.

Each phase gate is evidence-based per the multi-agent roadmap's operating loop: a falsifiable assumption, the cheapest artifact that can disprove it, measured numbers in each PR.

## Open questions

1. The third product bullet from the directing discussion was cut off; this plan covers the HUD-decomposition and agent-first bullets only.
2. Validation boundary: resolved in Phase 2 with `JSONRenderCore` 0.23.2 in `PluginCore` (Foundation-only, zero transitive dependencies, Linux-compatible) plus narrow Lilo catalog checks.
3. How much engine-abstraction investment is justified now, given the engine is not being swapped: the recommendation is zero beyond existing seams, revisited only when upstream's engine is inspectable.
4. Which core chrome feature dogfoods first in phase 3.3; downloads stack is the leading candidate because it is small, self-contained and already card-shaped.
5. Whether mods eventually gain a bundled-component runtime (bark-style executable UI) in addition to declarative specs, or whether json-render plus sidecar logic covers the range. Defer until phase 3 evidence exists.
