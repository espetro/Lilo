# Plugin surface plan

Implementation plan for the app-level plugin architecture argued in [agent-plugin-research.md](agent-plugin-research.md): Lilo maintains a small agent-tooling core (tabs + page tools + consent + isolation + snapshots, serving workflows A and C), and everything orchestrator-shaped grows outward as **manifest + sidecar plugins** — JSON-RPC over stdio, any language, declarative UI, manager panel like the Extensions popover. Nothing here touches browser extensions (MV3/WKWebExtension); that surface is separate and stays so.

**Status: PRs 1–7 of the original plan are merged** (fork #176–#180, #185; offered upstream as #519–#522 and closed on direction — see §Direction). This revision replaces the original phasing with the post-discussion plan: the foundation is built, what follows is the ecosystem phase, and every decision below is locked unless marked open.

## Direction (2026-11-30, locked with the owner)

Upstream closed the plugin stack as a non-goal: agents over MCP/ACP plus Chrome extensions are how upstream Lilo is extended, and a plugin host would be a third extension system. The fork takes the opposite position, stated precisely:

- **Plugins are agent-built, user-customized software** — the DeepSeek Harness / Raycast / Obsidian model. Lilo provides the foundations; users and their agents author and manage the software on top. This opens workflows and disposable software owned by users, not maintained by Lilo.
- **A Lilo plugin is the browser-side counterpart of a Claude Code plugin.** A Claude Code plugin extends a harness; a Lilo plugin extends a browser. Where the only way to give agents browser-specific capability today is to bake it into each harness (a Claude Code skill that drives Lilo's tool names), the plugin surface moves the executable half into the browser, written once, served to every harness over the same MCP tool surface.
- **Three composable surfaces, one piece of software can span them.** Chrome extensions are web-scoped (the distribution channel for browser software, implemented here as a WebKit compat layer). Agents (MCP/ACP) are OS/FS-scoped and drive the browser as a tool. Plugins sit on top: they extend the chrome, hold browser-owned state, and can orchestrate both. Trust points downward only (plugin → extension, plugin → agent); never upward.
- **The core team's payoff**: engine focus (WebKit today; the web engine may swap to Rust/CEF — the chrome stays Svelte + AppKit, GPUIX exploratory only) and agent-first browser, while the ecosystem grows the parts that are user-specific.
- **Fork-first, door open.** The fork is the home of this surface. After phase 2, package the evidence (traction numbers, the capability list, the three-surface argument) into an upstream discussion — not a PR. Nothing in the plan depends on upstream accepting the direction.

Standing rules carried from the research note: the two-plugin rule (a host capability is added only when two independent plugins need it), capabilities-not-trust, one consent choke point, lazy spawn (nothing runs when disabled), and the efficiency-first bar.

## What exists (merged, on `develop`)

| Piece | Where | Notes |
|---|---|---|
| Portable core | `Packages/LiloPluginKit` (~2.8k lines incl. tests) | AppKit-free: manifest, registry, ndjson JSON-RPC session (10 s deadline, lazy respawn), scheduler ports (coordinate adapter + clock fallback), secret-store ports, stub sidecar for tests |
| Mac host | `Lilo/Plugins/` (~530 lines) | `PluginHost`: registry scan (user + bundled roots, user shadows bundled), one lazy session per enabled plugin, persisted enabled/grants/settings, Keychain secrets, FSEvents watched folders, tabs adapter, bridge handler |
| Agent surface | `Lilo/Agent/AgentPluginTools.swift` | Plugin tools merged into `tools/list` with owner attribution; `commit`/`irreversible` tiers go through `askConsent` — no bypass, parity-tested. Reaches MCP clients and ACP conversations alike |
| Manager panel | `lilo-ui/src/lib/plugins/` + Settings section | List, enable, per-capability grant toggles, declared settings (text/password/dropdown/toggle/number; password → Keychain), rejection reasons, stop process. First-frame cost ~0 (deferred store, `pluginCatalog.ts`) |
| Bundled reference plugins | `Plugins/connectors`, `Plugins/automations` | Connectors: the harness catalog (`harnesses.json`) behind `detect`/`configure` tools — the extraction proof. Automations: timed tab runs with an `ask` approval step, agent-authored via its `SKILL.md` |

Manifest: `lilo-plugin.json`, strict load-time validation (unknown key/capability rejects with a panel-visible reason). Capabilities today: `tabs:read`, `tabs:open`, `page:read`, `page:act`, `schedule`, `settings:store`, `ui:surface` (declared, unimplemented), `files:plugin-dir`.

Known-fixed hardening: the wire escapes `/` bug (encode with `.withoutEscapingSlashes`), first-frame budget ratchet from the panel store, XCTest autoclosure awaits in plugin tests.

## Locked decisions

1. **Everything is a plugin, community-first.** The TODO list and shared memory are **community plugins in a separate repo** (e.g. `espetro/lilo-plugins`), never built in; a skill distiller belongs there too if a concrete need ever justifies it. Core ships only generic capabilities; the bundled Connectors/Automations plugins stay as reference implementations. If a flagship plugin cannot be built on the surface, the capability — not the feature — moves into core.
2. **`lilo-plugin.json` stays native.** No Claude Code layout compatibility. But the portable part adopts the open Agent Skills convention verbatim: `skills/<name>/SKILL.md` inside a plugin is the same file format the whole industry reads.
3. **Skill distribution through `~/.agents/skills`.** The neutral standard (Codex reads it at USER scope and follows symlinks; Cursor, Gemini CLI, Copilot and Windsurf read it; Claude Code lags with `.claude/skills/` — its users copy or symlink). On plugin enable, the host symlinks each `skills/<name>/` folder to `~/.agents/skills/<name>--<plugin-shortname>`; on disable, removes only the symlinks it created. Existing skills are user-owned whether a person, orca, or another tool put them there: never overwrite or delete them, and show a conflict badge if a namespaced symlink still collides. **Noted, do not ship yet** — lands with the skills phase.
4. **Panels are a chrome-owned notch layer.** A Svelte component in lilo-ui rendered above the webview (the chrome layer PiP/cursor already live in), deferred-loaded on first toggle. Anchor slots the user picks: left/right stubs beside the address field, the footer zone next to the Agent button, sidebar edges. Collapsed to icon, expanding to a floating card. Slots are user-owned real estate: persist the user's per-plugin slot choice, do no automatic arbitration, and show a small stacked indicator when several panels share a slot. Declarative catalog only in v1 (Text, Row/Column, Button, Input, Badge; Table/Chart when a second plugin needs them) — plugin-authored HTML stays out of the chrome until a sandboxed, engine-independent web layer exists. Catalog data renders identically under any chrome implementation, which is what keeps the panel design engine-swap-proof.
5. **No OS/FS capabilities and no sandboxing.** A plugin that needs OS reach either delegates (drive an agent or a coordinate job — capability as delegation) or does the work in its own sidecar, which is a normal process. Documented, not sandboxed — the same posture as ACP custom agents and as Raycast/Obsidian. Trust copy says so plainly: "what the plugin runs, it runs as you"; capability grants gate what the plugin does *inside Lilo*, nothing else. Revisit sandboxing only if a store/registry ever ships.
6. **Trust points downward only.** Plugin → agent (drive sessions) and plugin → extension (read, later curate with consent) are allowed seams. Extension → plugin and agent-into-plugin-internals are not built.
7. **Context cost is a purchase criterion.** The manager shows, per plugin: tool schema bytes (measured baseline: 35 tools ≈ 8.9k tokens/turn), resident processes, first-frame contribution, and last-used time. The Claude Code "Not used recently" pattern, applied with numbers.
8. **Marketplace = a native `catalog.json` in a git repo**, shaped like the ACP agent registry rather than Claude Code's `marketplace.json`. Reuse the `ACPAgentCatalog` machinery — registry fetch, SHA-256 checks, pinned installs — pointed at a plugin index whose entries carry capabilities, entry, checksum, and measured context-cost bytes. No hosted store, no signing infra, no moderation.
9. **Chrome stability.** The chrome stays Svelte + AppKit; the *web engine* is what may change (Rust/CEF exploration). Plugin contracts must outlive the swap: the protocol is already engine-agnostic (versioned ndjson JSON-RPC over stdio); capability meanings are defined over tabs/pages/actions/consent, not WebKit types; the tab adapter is the only engine-aware component. If the engine goes CEF, the extension compat layer and tab adapter are rewritten; plugins, panels and the chrome do not notice.

## The three-surface interaction model

| Composition | Mechanism | Status |
|---|---|---|
| Agent → plugin tools | Claude Code (or any MCP client / ACP conversation) calls a plugin's contributed tool; consent gate applies as for core tools | **Shipped** |
| Plugin → schedule/tabs | `schedule` capability arms coordinate-backed or in-process timers; fires wake the sidecar; `tabs.open` loads in background | **Shipped** |
| Plugin → OS/FS | Delegation to coordinate/agents, or the sidecar's own process (self-owned) | Design stance, nothing to build |
| Plugin → agent session | A plugin drives an ACP conversation or a harness job (e.g. a TODO item that spawns a run) | Deferred in phase 4: no demonstrated need yet; a sidecar can already launch the consent-gated MCP helper when a workflow truly needs it |
| Plugin → extensions | `extensions:read` (what's installed, what it may coordinate with); install-with-consent later | **Shipped** for read-only inventory; never downward |
| Extension → plugin | Not built | Deliberate |
| Plugin ↔ skills | Plugin's `skills/` symlinked into `~/.agents/skills`; any harness discovers them through the standard scan | Phase 1 |

A plugin skill must degrade gracefully when Lilo is not running or the plugin is disabled: its SKILL.md states "requires Lilo with \<plugin\> enabled; the tools appear on the lilo-mcp surface when it is," and the agent reports unavailability rather than improvising. Same progressive disclosure as the standard: name + description always in context, body on demand.

## Directory shape (locked)

```
lilo-plugin.json          manifest: capabilities, tools, settings, panels (Lilo-native, strict)
bin/<sidecar>             runtime; spawns on first call, idle-exits
skills/<name>/SKILL.md    open Agent Skills standard; symlinked to ~/.agents/skills/<name>--<plugin-shortname> on enable
panels/*                  declarative catalog views for the notch layer (phase 2)
```

## Phasing — traction-gated

Each phase adds the minimum capability set that makes one named user paint possible, and the next phase is bought by measured usage of the previous one (installs, unprompted tool calls, a second plugin needing the capability — the two-plugin rule applied to traction, not just design).

### Phase 0 — the door

*Paint: "I install and try a community plugin, like loading an unpacked Chrome extension."*

Sequencing: merge the three small upstream security fixes first (`c9bb4a5a`, `664f1825`, `a894abad`), then start phase 0. Defer the broad upstream merge until phase 1 has landed so the plugin-stack conflict is paid once, not twice.

- Manager UX: **Load unpacked** (folder picker), **Install from URL** (git/tarball, checksum-verified when the source supplies a digest), per-plugin **Reload** (the fingerprint-diff rescan already detects changes — expose it), developer badge for user-root plugins.
- Installs land disabled in a review state. Enabling requires the same kind of approval check Lilo and Chrome extensions already use: capabilities in plain language, what runs as you, entry binary type, and any requested settings or secrets. A checksum proves integrity against its source, not trustworthiness; the approval act is the trust decision while no registry exists.
- Ecosystem: the catalog repo (`espetro/lilo-plugins`) with Connectors published as its first installable entry. The bundled copy stays for now as a reference implementation because the settings app-connection rows still read its harness catalog; removing it is the later HarnessDefinition extraction, not part of the install door.
- *Gate:* a third-party plugin installed and used without touching the Lilo repo.

### Phase 1 — skills and state

*Paint: "agents share durable state, and a workflow I taught one harness is available to all of them."*

- Core: `storage:kv` capability (per-plugin namespaced JSON store in the plugin's support dir, host-mediated, ~100 lines); wire-fuzz round-trip test (the slash-escaping bug class); `lilo-plugin validate` dev CLI (manifest + handshake + capability probe without enabling — formalizing the repo's StubPlugin into a shipped tool).
- Core: skills symlink behavior (decision 3), and `contributes.skills` picked up by the registry.
- Ecosystem: no new flagship plugin is committed in this phase. A Skill Distiller is explicitly YAGNI until a concrete user need exists; if that need appears, it lives in the community repo and drives the user's already-selected ACP agent rather than carrying model keys or provider configuration.
- *Gate:* a plugin-distributed skill is discovered by an external harness (Codex via `~/.agents/skills`) and successfully directs that harness to the plugin's tools in Lilo.

### Phase 2 — the notch panel

*Paint: "see and manage what my agents are doing, in the browser, without leaving the page."*

- Core: `panel:notch` chrome layer, slot picker, declarative catalog renderer v1 (Text, Row/Column, Button, Input, Badge); manifest `contributes.panels`.
- Ecosystem: **TODO plugin** — deliberately small, the Lilo equivalent of the DeepSeek harness pomodoro example: one shared list, simple CRUD management and display, no project scoping, tags, private lists, or locking machinery. The sidecar owns the list over `storage:kv`; tools `todo_list/add/update/complete` (`reversible-write`); notch panel with open-count badge. Have an agent author it against `lilo-plugin validate` and the stub tests, using the rough edges it hits as dev-UX findings. Proves panel + kv + agent tools in one artifact.
- *Gate:* the panel is used daily AND a second plugin wants panels. If the TODO panel cannot be built as a plugin, `storage:kv`/panel move to core; if nobody keeps the panel open, the notch layer pauses before more catalog components get built.

### Phase 3 — memory

*Paint: "my agents remember me across sessions and surfaces."*

- Core: `hooks:session` capability (conversation lifecycle events: commit, start, end — fired over RPC, no polling). Default payloads carry ledger-grade ids and counts only. A separate high-trust `memory:transcript` capability makes the commit event additionally hand the plugin a path to the committed conversation journal — file handoff, not inline payload — with grant copy in plain words: "read your conversations when they end."
- Ecosystem: **Memory plugin** — Markdown store in its support dir, L0 summary sidecars for cheap retrieval (OpenViking-shaped: memory as readable files, not an embedding black box); semantic retrieval only if demanded, and then it is the plugin's sidecar problem (a compiled helper), not the host's. Cross-surface by construction: MCP clients and ACP conversations reach the same memory.
- *Gate:* memory read/write calls appear unprompted in the action log.

### Phase 4 — composition seams and the ROI panel

*Paint, chosen by what phases 1–3 usage actually points at:*

- Plugin → agent session driving (a TODO item that spawns an agent run) — deferred: phases 1–3 have no real-use signal yet, and the sidecar can already launch the consent-gated MCP helper when a workflow truly needs it. Revisit only when that workflow exists.
- `extensions:read` for read-only inventory. Consent-gated extension curation stays a later decision.
- Per-plugin context-cost + last-used readout in the manager (decision 7): **shipped**. It measures serialized tool-schema and first-frame bytes rather than estimating tokens.
- Scoped `fs:` capability only if a second plugin demands the same one.

## What moves out of core, and what never does

| Core today | Verdict |
|---|---|
| `HarnessDefinition` rows | Moved (Connectors plugin) |
| `AgentFlows` | Split: replay execution stays core (consent gate, action log, delta must behave identically); list/edit/share/inspect is plugin material (`flows:read` + a flows plugin) |
| `AgentActionLog`, `AgentRunLedger` | Stay core — the audit spine behind consent. Never plugin-owned |
| ACP agent catalog/installer | Candidate, late: harness-shaped (fetch, checksum, install, probe) but load-bearing for conversations |
| Checkpoints/worktrees | Candidate, late: the journal format could become a plugin contract; restore UI stays core |
| Agent settings wizards | Candidate: pure orchestrator UI |
| Cockpit / Agents Space UI | Stays core, but rebuilt over the panel surface when it exists |
| Engine, extension compat, chrome, consent, Spaces, privacy | Stay core forever — the product |

Pattern: **engine and audit stay; orchestration moves.**

## Verification

- Existing: `PluginCoreTests` (manifest, registry, session, schedulers, host API gating), `PluginHostTests` (grants, lifecycle, fire delivery), UI store/panel specs, e2e plugin specs, consent parity (a plugin `commit` tool produces an identical gate interaction to a core tool).
- Added per phase: wire-fuzz round-trip property test (phase 1); namespaced symlink create/remove on enable/disable, including collisions with pre-existing user skills and proof that foreign skills are never overwritten (phase 1); panel first-frame bytes stay inside the budget ratchet with a panel enabled (phase 2); `hooks:session` delivery observed at the sidecar, ledger-grade without the transcript grant and journal-path-only with it (phase 3).
- Every phase's extraction or capability is measured like the connectors PR was: lines left in core, and the end-to-end user flow still working.

## Open questions (decisions, not drift)

1. **Plugin tool visibility per surface.** Plugin tools enter the shared MCP list, so external harnesses see them by default. Keep per-plugin visibility knobs (in-Lilo only / external only) from day one, or add when a plugin wants them? Default: add when wanted.
2. **Plugin web views in panels.** Catalog-only until it suffocates; the escalation path (sandboxed plugin web layer) is a phase-4+ decision against real plugin UIs.
