import { expect, type Page } from "@playwright/test";

import type { FakeHostWorld } from "../e2e/fakeHost";
import type { BridgeLittleState } from "../src/lib/bridge";
import { initialWorld, installFakeHost, pluginFixtures, pluginPanelFixtures, pressAndLift, SPACE_1, SPACE_2, splitWorld, tab, treeItem } from "./support";

export interface CaptureScenario {
	name: string;
	world?: FakeHostWorld;
	colorScheme?: "light" | "dark";
	locale?: string;
	run: (page: Page) => Promise<void>;
}

// Deterministic chrome-UI scenarios for PR-review media. Each one runs against the fake host,
// so the output only changes when the interface does.
const idle = async () => {};
const sidebarAt = (sidebarWidth: number): FakeHostWorld => ({ ...initialWorld(), sidebarWidth });

export const scenarios: CaptureScenario[] = [
	// The sidebar at its narrow, default and wide widths, in both color schemes.
	{ name: "sidebar-narrow-light", world: sidebarAt(200), run: idle },
	{ name: "sidebar-default-light", run: idle },
	{ name: "sidebar-wide-light", world: sidebarAt(400), run: idle },
	{ name: "sidebar-narrow-dark", world: sidebarAt(200), colorScheme: "dark", run: idle },
	// The divider's actions only show on hover: at 200 px the search and sort buttons give way.
	{
		name: "sidebar-narrow-divider-hover-light",
		world: sidebarAt(200),
		run: async (page: Page) => {
			await page.locator(".tab-list-shell").hover();
			await page.waitForTimeout(300);
		},
	},
	{
		name: "sidebar-narrow-divider-hover-dark",
		world: sidebarAt(200),
		colorScheme: "dark",
		run: async (page: Page) => {
			await page.locator(".tab-list-shell").hover();
			await page.waitForTimeout(300);
		},
	},
	{ name: "sidebar-default-dark", colorScheme: "dark", run: idle },
	{ name: "sidebar-wide-dark", world: sidebarAt(400), colorScheme: "dark", run: idle },
	{
		name: "sidebar-pinned-folded-light",
		world: { ...initialWorld(), settings: { [`sidebarPinnedFolded.${SPACE_1}`]: "true" } },
		run: idle,
	},
	{
		name: "sidebar-pinned-folded-dark",
		world: { ...initialWorld(), settings: { [`sidebarPinnedFolded.${SPACE_1}`]: "true" } },
		colorScheme: "dark",
		run: idle,
	},
	{
		name: "sidebar-pinned-fold-toggle-light",
		run: async (page: Page) => {
			const head = page.locator(".pinned-head").first();
			await head.waitFor({ state: "visible", timeout: 5000 });
			await head.click();
			await page.waitForTimeout(600);
		},
	},
	{
		name: "sidebar-pinned-fold-toggle-dark",
		colorScheme: "dark",
		run: async (page: Page) => {
			const head = page.locator(".pinned-head").first();
			await head.waitFor({ state: "visible", timeout: 5000 });
			await head.click();
			await page.waitForTimeout(600);
		},
	},
	{
		name: "sidebar-spaces",
		run: async (page: Page) => {
			await page.locator(`[data-space-dnd-id="${SPACE_2}"] .space-icon-btn`).click();
			await expect(page.locator('.space-pane [data-tab-id="tab-zeta"]')).toHaveCount(1);
		},
	},
	{
		name: "command-bar",
		run: commandBar,
	},
	{
		name: "command-bar-dark",
		colorScheme: "dark",
		run: commandBar,
	},
];

// Ends with the bar open on a query, so the screenshot shows it.
async function commandBar(page: Page) {
	await page.evaluate(() => window.__lilo!.receive({ event: "openCommandBar" }));
	const input = page.locator(".command-bar-input");
	await input.pressSequentially("beta");
	await expect(page.locator(".command-bar-result.selected")).toContainText("Beta Mail");
}

// A long agent catalog with a featured group, the crowd the picker had to lay out without overlap.
const agentNames = [
	["claude-acp", "Claude Agent", "ACP wrapper for Anthropic's Claude", true],
	["codex-acp", "Codex", "ACP adapter for OpenAI's coding assistant", true],
	["gemini", "Gemini CLI", "Google's official CLI for Gemini", true],
	["github-copilot-cli", "Copilot", "AI pair programmer", true],
	["agoragentic-acp", "Agoragentic", "Agent marketplace with capabilities settled in USDC"],
	["amp-acp", "Amp", "ACP wrapper for Amp"],
	["auggie", "Auggie CLI", "Augment Code's software agent"],
	["autohand", "Autohand Code", "Autohand Code CLI with ACP support"],
	["bob", "Bob", "A development partner"],
	["cline", "Cline", "Coding agent for the editor"],
	["codebuddy-code", "CodeBuddy Code", "An intelligent coding tool"],
	["crow-cli", "crow-cli", "Minimal ACP coding agent"],
	["deepagents", "DeepAgents", "Agent harness for general tasks"],
	["dimcode", "DimCode", "A coding agent that puts models at your command"],
	["dirac", "Dirac", "Reduces API costs with caching"],
	["devin", "Devin", "The software engineer from Cognition"],
	["goose", "goose", "An open source agent that automates tasks"],
	["junie", "Junie", "An autonomous coding agent"],
	["kilo", "Kilo Code", "Open source coding assistant"],
	["kimi", "Kimi", "A coding assistant"],
	["mistral-vibe", "Mistral Vibe", "A coding agent"],
	["opencode", "OpenCode", "Terminal-based coding agent"],
	["qwen-code", "Qwen Code", "A coding CLI"],
	["vtcode", "VT Code", "Semantic code analysis agent"],
] as const;
const agentCatalog = agentNames.map(([id, name, description, featured]) => ({
	id,
	name,
	description,
	...(featured ? { featured: true } : {}),
}));

function receive(page: Page, messages: Record<string, unknown>[]): Promise<void> {
	return page.evaluate((list) => {
		for (const message of list) window.__lilo!.receive(message as never);
	}, messages);
}

// The ask bar's Agent menu open on the crowded catalog. Steps that only exist after a change
// are guarded, so the same scenario still records the earlier layout at a merge base.
async function openAgentPicker(page: Page, query?: string) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{ event: "openAskBar", selection: "" },
		{ event: "agentCatalog", agents: agentCatalog, projects: ["/Users/example/Code/acme"], home: "/Users/example" },
	]);
	const bar = page.locator(".ask-bar");
	await bar.waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	await bar.getByRole("button", { name: "Agent", exact: true }).click({ timeout: 5000 }).catch(() => {});
	if (query) await page.locator("[role='menu'] input[type='search']").fill(query, { timeout: 5000 }).catch(() => {});
}

// A web tab split with an agent tab: the conversation pane's header carries its controls.
function agentSplitWorld(): FakeHostWorld {
	const world = splitWorld();
	world.tabsBySpace[SPACE_1].push(
		tab("tab-agent", SPACE_1, { title: "Summarize", url: "", kind: "agent", agentId: "codex-acp" } as never),
	);
	world.foldersBySpace![SPACE_1][0].splitLayout = {
		vertical: false,
		first: { tabId: "tab-alpha" },
		second: { tabId: "tab-agent" },
	};
	world.treeItemsBySpace[SPACE_1] = world.treeItemsBySpace[SPACE_1].filter((item) => item.itemId !== "tab-beta");
	world.treeItemsBySpace[SPACE_1].push(treeItem("tab-agent", SPACE_1, 4, "unpinned", "tab", "folder-split"));
	return world;
}

async function agentSplit(page: Page) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{ event: "agentCatalog", agents: [{ id: "codex-acp", name: "Codex", description: "" }], projects: [], home: "/Users/example" },
		{
			event: "splitPanesChanged",
			panes: [
				{ tabId: "tab-alpha", x: 0, y: 0, width: 0.5, height: 1 },
				{ tabId: "tab-agent", x: 0.5, y: 0, width: 0.5, height: 1 },
			],
		},
		{
			event: "conversationsChanged",
			conversations: [
				{ tabId: "tab-agent", agentId: "codex-acp", title: "Summarize", state: "idle", unread: false, spaceId: SPACE_1, spaceName: "Work", running: false },
			],
		},
		{ event: "conversationOpened", tabId: "tab-agent", agentId: "codex-acp", cwd: "/Users/example/Code/acme", state: "idle", checkpoints: [], updates: [] },
	]);
	await page.locator(".conversation").waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
}

// A full split grid: the command bar's split hint turns into its "full" note.
async function fullSplitHint(page: Page) {
	await receive(page, [
		{
			event: "splitPanesChanged",
			panes: [
				{ tabId: "tab-alpha", x: 0, y: 0, width: 0.5, height: 0.5 },
				{ tabId: "tab-beta", x: 0.5, y: 0, width: 0.5, height: 0.5 },
				{ tabId: "tab-gamma", x: 0, y: 0.5, width: 0.5, height: 0.5 },
				{ tabId: "tab-wiki", x: 0.5, y: 0.5, width: 0.5, height: 0.5 },
			],
		},
		{ event: "openCommandBar" },
	]);
}

// A pane dragged by its handle onto another pane's center: the drop zone offers the swap.
// The drag is native, so the scenario replays the bridge events it would stream.
async function dragPaneToSwap(page: Page) {
	await receive(page, [
		{
			event: "splitPanesChanged",
			panes: [
				{ tabId: "tab-alpha", x: 0, y: 0, width: 0.5, height: 1 },
				{ tabId: "tab-beta", x: 0.5, y: 0, width: 0.5, height: 1 },
			],
		},
	]);
	for (const [x, y] of [[0.3, 0.5], [0.45, 0.5], [0.58, 0.5], [0.7, 0.5], [0.75, 0.5]] as const) {
		await receive(page, [{ event: "splitPaneDrag", tabId: "tab-alpha", phase: "move", x, y }]);
		await page.waitForTimeout(150);
	}
}

// Dragging a sidebar row over a full split: the drop zone's center target offers the swap.
async function dragOntoSplit(page: Page) {
	await receive(page, [
		{
			event: "splitPanesChanged",
			panes: [
				{ tabId: "tab-alpha", x: 0, y: 0, width: 0.5, height: 1 },
				{ tabId: "tab-beta", x: 0.5, y: 0, width: 0.5, height: 1 },
			],
		},
	]);
	const row = page.locator('.tab-list [data-tab-id="tab-gamma"]');
	await row.waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	if (!(await row.count())) return;
	await pressAndLift(page, '.tab-list [data-tab-id="tab-gamma"]');
	for (const [x, y] of [[560, 430], [660, 420], [760, 415], [850, 412]] as const) {
		await page.mouse.move(x, y, { steps: 8 });
		await page.waitForTimeout(120);
	}
}

// A sleeping tab beside a kept-loaded one: the dotted ring and the solid one.
async function sleepAndKeptLoaded(page: Page) {
	const world = initialWorld();
	const [sleeping, kept] = [world.tabsBySpace[SPACE_1][1], world.tabsBySpace[SPACE_1][2]];
	await receive(page, [
		{
			event: "browserStatePatch",
			operations: [
				{ kind: "tabUpdated", spaceId: SPACE_1, tab: { ...sleeping, isSleeping: true } },
				{ kind: "tabUpdated", spaceId: SPACE_1, tab: { ...kept, neverSleep: true } },
			],
		},
	]);
}

// A second pinned tab, so Command-click can build a pinned multi-selection.
function twoPinnedWorld(): FakeHostWorld {
	const world = initialWorld();
	world.tabsBySpace[SPACE_1].push(tab("tab-pin2", SPACE_1, { title: "Pinned Tasks", isPinned: true }));
	world.treeItemsBySpace[SPACE_1].splice(2, 0, treeItem("tab-pin2", SPACE_1, 2, "pinned"));
	return world;
}

async function pinnedMultiSelect(page: Page) {
	const alpha = page.locator('.tab-item[data-tab-id="tab-alpha"]');
	const home = page.locator('.tab-item[data-tab-id="tab-home"]');
	const pin2 = page.locator('.tab-item[data-tab-id="tab-pin2"]');
	await pin2.waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	if (!(await pin2.count())) return;
	await alpha.click();
	await home.click({ modifiers: ["Meta"] });
	await pin2.click({ modifiers: ["Meta"] });
}

async function openCommandBarIdle(page: Page) {
	await page.evaluate(() => window.__lilo!.receive({ event: "openCommandBar" }));
	await page.locator(".command-bar-input").waitFor();
}

const compactWorld = (): FakeHostWorld => ({ ...initialWorld(), settings: { commandBarLayout: "compact" } });

// Favorites pinned at the top of a glass Space: the strip lets the material through.
const favoritesGlassWorld = (): FakeHostWorld => {
	const world = initialWorld();
	world.spaces[0].material = "glass";
	const favorites = Array.from({ length: 4 }, (_, index) => `tab-favorite-${index}`);
	world.tabsBySpace[SPACE_1].push(...favorites.map((id) => tab(id, SPACE_1, { isBookmarked: true })));
	world.treeItemsBySpace[SPACE_1].push(...favorites.map((id, index) => treeItem(id, SPACE_1, 10 + index, "bookmarked")));
	return world;
};

// A glass Space scrolled so tabs run under the pinned favorites: the strip needs its near-opaque layer.
const favoritesGlassScrolledWorld = (): FakeHostWorld => {
	const world = favoritesGlassWorld();
	const tabs = Array.from({ length: 40 }, (_, index) => `tab-extra-${index}`);
	world.tabsBySpace[SPACE_1].push(...tabs.map((id) => tab(id, SPACE_1)));
	world.treeItemsBySpace[SPACE_1].push(...tabs.map((id, index) => treeItem(id, SPACE_1, 100 + index)));
	return world;
};

const scrollFavoritesOverTabs = async (page: Page) => {
	await page.locator(".space-pane").first().locator(".space-scroll").evaluate((el) => el.scrollTo({ top: 120 }));
	await expect(page.locator(".space-pane").first().locator(".favorites-section")).toHaveClass(/scrolled/);
};

// An agent asking consent for an action: a click, or a plugin's tool call asked by its title.
async function agentActionAsk(page: Page, action: Record<string, unknown>) {
	await receive(page, [
		{
			event: "agentControlRequested",
			requestId: "req-plugin-tool",
			clientName: "Price Watcher",
			executable: "",
			profileName: "",
			action,
		},
	]);
	await page.waitForTimeout(400);
}

const agentToolAsk = (page: Page) =>
	agentActionAsk(page, { kind: "tool", label: "archive_listings", site: "market.example.com", tab: "Saved listings" });
const agentClickAsk = (page: Page) =>
	agentActionAsk(page, { kind: "click", label: "Place bid", site: "market.example.com", tab: "Saved listings" });

// Settings > Agents with agent control on, scrolled to the agent access switches.
const agentAccessWorld = (): FakeHostWorld => ({ ...initialWorld(), settings: { agentControlEnabled: "true" } });

async function agentAccessSettings(page: Page) {
	await page.evaluate(() => window.__lilo!.receive({ event: "openSettings" }));
	await page.locator(".section-nav-button").filter({ hasText: "Agents" }).click();
	await page.locator("[data-setting-id='agentControl']").scrollIntoViewIfNeeded();
}

// One agent in each state a probe leaves it in. A merge base ignores the readiness and draws a plain menu.
const readinessAgents = [
	{ id: "claude-acp", name: "Claude Agent", description: "", featured: true, readiness: { state: "ready", probedAt: 1, modelConfigId: "model", currentModel: "opus", models: [
		{ id: "opus", name: "Opus", description: "Most capable for complex work" },
		{ id: "sonnet", name: "Sonnet", description: "Best for everyday tasks" },
		{ id: "haiku", name: "Haiku", description: "Fastest for quick answers" },
	] } },
	{ id: "codex-acp", name: "Codex", description: "", featured: true, readiness: { state: "needsSignIn", probedAt: 1, authMethods: [{ id: "chatgpt", name: "Sign in with ChatGPT", type: "agent" }] } },
	{ id: "gemini", name: "Gemini CLI", description: "", featured: true, readiness: { state: "unavailable", probedAt: 1, reason: "Gemini CLI needs Node.js: install it from nodejs.org, then try again." } },
	{ id: "auggie", name: "Auggie CLI", description: "Augment Code's software agent", featured: true },
];

async function readinessPicker(page: Page, openModels: boolean) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true", agentsLastAgent: "claude-acp" } },
		{ event: "openAskBar", selection: "" },
		{ event: "agentCatalog", agents: readinessAgents, projects: ["/Users/example/Code/acme"], home: "/Users/example" },
	]);
	const bar = page.locator(".ask-bar");
	await bar.waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	const name = openModels ? "Model" : "Agent";
	await bar.getByRole("button", { name, exact: true }).click({ timeout: 5000 }).catch(() => {});
	await page.locator("[role='menu']").waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(400);
}

const readinessWorld = (): FakeHostWorld => ({ ...initialWorld(), settings: { agentsEnabled: "true" } });

async function readinessSettings(page: Page) {
	await receive(page, [{ event: "openSettings" }, { event: "agentCatalog", agents: readinessAgents, projects: [], home: "/Users/example" }]);
	await page.locator(".section-nav-button").filter({ hasText: "Agents" }).click();
	await page.locator("[data-setting-id='agentList'] .ui-link-row").click();
	await page.locator(".settings-section-content .ui-list-row").first().waitFor({ state: "visible", timeout: 5000 });
	await page.waitForTimeout(400);
}

scenarios.push(
	{ name: "agent-readiness-picker-light", run: (page) => readinessPicker(page, false) },
	{ name: "agent-readiness-picker-dark", colorScheme: "dark", run: (page) => readinessPicker(page, false) },
	{ name: "agent-readiness-models-light", run: (page) => readinessPicker(page, true) },
	{ name: "agent-readiness-models-dark", colorScheme: "dark", run: (page) => readinessPicker(page, true) },
	{ name: "agent-readiness-settings-light", world: readinessWorld(), run: readinessSettings },
	{ name: "agent-readiness-settings-dark", colorScheme: "dark", world: readinessWorld(), run: readinessSettings },
);

scenarios.push(
	{ name: "agent-picker-light", run: (page) => openAgentPicker(page) },
	{ name: "agent-picker-dark", colorScheme: "dark", run: (page) => openAgentPicker(page) },
	{ name: "agent-picker-search-light", run: (page) => openAgentPicker(page, "gem") },
	{ name: "agent-picker-search-dark", colorScheme: "dark", run: (page) => openAgentPicker(page, "gem") },
	{ name: "split-agent-light", world: agentSplitWorld(), run: agentSplit },
	{ name: "split-agent-dark", colorScheme: "dark", world: agentSplitWorld(), run: agentSplit },
	{ name: "split-full-hint-light", run: fullSplitHint },
	{ name: "split-full-hint-dark", colorScheme: "dark", run: fullSplitHint },
	{ name: "split-dnd-tab-light", world: splitWorld(), run: dragOntoSplit },
	{ name: "split-dnd-tab-dark", colorScheme: "dark", world: splitWorld(), run: dragOntoSplit },
	{ name: "split-dnd-pane-light", world: splitWorld(), run: dragPaneToSwap },
	{ name: "split-dnd-pane-dark", colorScheme: "dark", world: splitWorld(), run: dragPaneToSwap },
	{ name: "tabs-rings-light", run: sleepAndKeptLoaded },
	{ name: "tabs-rings-dark", colorScheme: "dark", run: sleepAndKeptLoaded },
	{ name: "tabs-pinned-multi-light", world: twoPinnedWorld(), run: pinnedMultiSelect },
	{ name: "tabs-pinned-multi-dark", colorScheme: "dark", world: twoPinnedWorld(), run: pinnedMultiSelect },
	{ name: "cmdbar-scopes-light", run: openCommandBarIdle },
	{ name: "cmdbar-scopes-dark", colorScheme: "dark", run: openCommandBarIdle },
	{ name: "cmdbar-compact-light", world: compactWorld(), run: openCommandBarIdle },
	{ name: "cmdbar-compact-dark", colorScheme: "dark", world: compactWorld(), run: openCommandBarIdle },
	{ name: "settings-agent-access-light", world: agentAccessWorld(), run: agentAccessSettings },
	{ name: "settings-agent-access-dark", colorScheme: "dark", world: agentAccessWorld(), run: agentAccessSettings },
	{ name: "agent-click-ask-light", run: agentClickAsk },
	{ name: "agent-click-ask-dark", colorScheme: "dark", run: agentClickAsk },
	{ name: "agent-tool-ask-light", run: agentToolAsk },
	{ name: "agent-tool-ask-dark", colorScheme: "dark", run: agentToolAsk },
	{ name: "favorites-glass-light", world: favoritesGlassWorld(), run: idle },
	{ name: "favorites-glass-dark", colorScheme: "dark", world: favoritesGlassWorld(), run: idle },
	{ name: "favorites-glass-overlap-light", world: favoritesGlassScrolledWorld(), run: scrollFavoritesOverTabs },
	{ name: "favorites-glass-overlap-dark", colorScheme: "dark", world: favoritesGlassScrolledWorld(), run: scrollFavoritesOverTabs },
	{ name: "responsive-toolbar-light", run: (page) => deviceToolbar(page, false) },
	{ name: "responsive-toolbar-dark", colorScheme: "dark", run: (page) => deviceToolbar(page, false) },
	{ name: "responsive-toolbar-phone-light", run: (page) => deviceToolbar(page, true) },
	{ name: "responsive-toolbar-phone-dark", colorScheme: "dark", run: (page) => deviceToolbar(page, true) },
);

// The device toolbar over the page: the preset, the size, the pixel ratio and the mobile user agent.
async function deviceToolbar(page: Page, mobile: boolean) {
	await receive(page, [
		{
			event: "responsiveModeChanged",
			active: true,
			width: mobile ? 393 : 1280,
			height: mobile ? 852 : 800,
			deviceScaleFactor: mobile ? 3 : 0,
			mobileUserAgent: mobile,
		},
	]);
	await page.locator(".device-toolbar").waitFor({ state: "visible", timeout: 5000 });
	await page.waitForTimeout(200);
}

// The Agents popover's MCP clients section: one acting on a tab, one waiting for an approval, one
// connected with nothing of its own to show yet.
async function agentsPopoverMcp(page: Page) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{
			event: "agentClientsLoaded",
			clients: [{ id: "claudeCode", configured: true, icon: null }],
			allowed: [
				{ name: "claude-code", displayName: "Claude Code", lastSeen: null, client: "claudeCode" },
				{ name: "research-bot", displayName: "research-bot", lastSeen: null, client: null },
			],
			permissions: {},
		},
		{
			event: "agentActivity",
			moods: {},
			clients: [
				{ name: "claude-code", busy: true, actingTabIds: ["tab-alpha"], spaceIds: [SPACE_1], waitingForUser: false },
				{ name: "research-bot", busy: false, actingTabIds: [], spaceIds: [SPACE_1], waitingForUser: true },
				{ name: "quiet-script", busy: false, actingTabIds: [], spaceIds: [], waitingForUser: false },
			],
			agentsSpaceIds: [],
			agentsProfileId: "",
			hiddenAgentsSpaceIds: [],
		},
	]);
	await page.locator(".agents-button").first().click({ timeout: 5000 }).catch(() => {});
	await page.locator(".float-popover").waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	await page.waitForTimeout(400);
}

scenarios.push(
	{ name: "agents-popover-mcp-light", run: agentsPopoverMcp },
	{ name: "agents-popover-mcp-dark", colorScheme: "dark", run: agentsPopoverMcp },
);

// Settings > Plugins on the made-up plugins: one running, one idle, one off with a setting of each type, one rejected.
// Steps that only exist after a change are guarded, so the same scenarios still record Settings at a merge base,
// which has no Plugins section.
const pluginsWorld = (): FakeHostWorld => ({ ...initialWorld(), plugins: pluginFixtures() });

async function pluginsSection(page: Page) {
	await receive(page, [{ event: "openSettings" }]);
	await page.locator(".section-nav-button").filter({ hasText: "Plugins" }).click({ timeout: 3000 }).catch(() => {});
	await page.locator(".plugin-row").first().waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
}

async function pluginsList(page: Page) {
	await pluginsSection(page);
	await page.waitForTimeout(400);
}

async function pluginDetail(page: Page) {
	await pluginsSection(page);
	await page.locator(".plugin-row").filter({ hasText: "Reading List" }).locator(".row-main").click({ timeout: 3000 }).catch(() => {});
	await page.getByRole("textbox", { name: "Keep at most" }).waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(400);
}

// Switching a plugin on: the permissions sheet first, then the row running.
async function pluginEnable(page: Page, finish: boolean) {
	await pluginsSection(page);
	const toggle = page.locator(".ui-toggle", { has: page.getByRole("checkbox", { name: "Enable Reading List" }) });
	await toggle.click({ timeout: 3000 }).catch(() => {});
	await page.getByRole("dialog").waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(500);
	if (!finish) return;
	await page.getByRole("button", { name: "Enable", exact: true }).click({ timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(600);
}

scenarios.push(
	{ name: "plugins-list-light", world: pluginsWorld(), run: pluginsList },
	{ name: "plugins-list-dark", colorScheme: "dark", world: pluginsWorld(), run: pluginsList },
	{ name: "plugins-detail-light", world: pluginsWorld(), run: pluginDetail },
	{ name: "plugins-detail-dark", colorScheme: "dark", world: pluginsWorld(), run: pluginDetail },
	{ name: "plugins-grants-light", world: pluginsWorld(), run: (page) => pluginEnable(page, false) },
	{ name: "plugins-grants-dark", colorScheme: "dark", world: pluginsWorld(), run: (page) => pluginEnable(page, false) },
	{ name: "plugins-enable-light", world: pluginsWorld(), run: (page) => pluginEnable(page, true) },
	{ name: "plugins-enable-dark", colorScheme: "dark", world: pluginsWorld(), run: (page) => pluginEnable(page, true) },
);

// A notch panel in the footer slot: collapsed to its badged icon, then expanded into its card.
// Waits are guarded so the same scenarios still record at a merge base without the panels host.
const pluginPanelsWorld = (): FakeHostWorld => ({ ...initialWorld(), pluginPanels: pluginPanelFixtures() });

async function pluginPanelCollapsed(page: Page) {
	await page.getByRole("button", { name: "Toggle Tasks panel" }).waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(400);
}

async function pluginPanelOpen(page: Page) {
	await pluginPanelCollapsed(page);
	await page.getByRole("button", { name: "Toggle Tasks panel" }).click({ timeout: 3000 }).catch(() => {});
	await page.getByRole("dialog", { name: "Tasks" }).waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
	await page.waitForTimeout(400);
}

scenarios.push(
	{ name: "plugin-panel-collapsed-light", world: pluginPanelsWorld(), run: pluginPanelCollapsed },
	{ name: "plugin-panel-collapsed-dark", colorScheme: "dark", world: pluginPanelsWorld(), run: pluginPanelCollapsed },
	{ name: "plugin-panel-open-light", world: pluginPanelsWorld(), run: pluginPanelOpen },
	{ name: "plugin-panel-open-dark", colorScheme: "dark", world: pluginPanelsWorld(), run: pluginPanelOpen },
);

// A favorite and a tab each with a Peek open, and Shift held over a link.
const peekWorld = (sidebarRail = false): FakeHostWorld => {
	const world = initialWorld();
	const favorites = Array.from({ length: 4 }, (_, index) => `tab-favorite-${index}`);
	world.tabsBySpace[SPACE_1].push(...favorites.map((id) => tab(id, SPACE_1, { isBookmarked: true })));
	world.treeItemsBySpace[SPACE_1].push(...favorites.map((id, index) => treeItem(id, SPACE_1, 10 + index, "bookmarked")));
	const peeking = { hasPopup: true, hasPeek: true };
	world.tabsBySpace[SPACE_1] = world.tabsBySpace[SPACE_1].map((entry) =>
		entry.id === "tab-beta" || entry.id === "tab-favorite-1" ? { ...entry, ...peeking } : entry,
	);
	return { ...world, sidebarRail };
};

async function shiftHoverLink(page: Page) {
	await receive(page, [
		{ event: "hoveredLinkChanged", href: "https://example.com/article" },
		{ event: "linkModifiersChanged", command: false, shift: true },
	]);
	await expect(page.locator(".hover-link-bar")).toBeVisible();
	await page.waitForTimeout(600);
}

scenarios.push(
	{ name: "peek-marks-light", world: peekWorld(), run: shiftHoverLink },
	{ name: "peek-marks-dark", colorScheme: "dark", world: peekWorld(), run: shiftHoverLink },
	{ name: "peek-marks-rail-light", world: peekWorld(true), run: shiftHoverLink },
	{ name: "peek-marks-rail-dark", colorScheme: "dark", world: peekWorld(true), run: shiftHoverLink },
);

// The Agents popover's Past section: closed conversations, searchable and reopenable.
const pastWorld = (): FakeHostWorld => initialWorld();

async function agentsPopoverPast(page: Page) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{ event: "agentCatalog", agents: [{ id: "codex-acp", name: "Codex", description: "" }], projects: [], home: "/Users/example" },
		{
			event: "conversationsChanged",
			conversations: [],
			past: [
				{ tabId: "past-1", agentId: "codex-acp", title: "Migrate the build", cwd: "/Users/example/Code/acme", spaceId: SPACE_1, spaceName: "Work", lastActivity: Date.now() - 3_600_000 },
				{ tabId: "past-2", agentId: "codex-acp", title: "Trim the sidebar", cwd: "/Users/example/Code/lilo", spaceId: SPACE_2, spaceName: "Play", lastActivity: Date.now() - 86_400_000 },
				{ tabId: "past-3", agentId: "codex-acp", title: "", cwd: "/Users/example", lastActivity: Date.now() - 172_800_000 },
			],
		},
	]);
	await page.locator(".agents-button").first().click({ timeout: 5000 }).catch(() => {});
	await page.locator(".float-popover").waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	await page.waitForTimeout(400);
}

scenarios.push(
	{ name: "agents-popover-past-light", world: pastWorld(), run: agentsPopoverPast },
	{ name: "agents-popover-past-dark", world: pastWorld(), colorScheme: "dark", run: agentsPopoverPast },
);

// Space 1 with an agent conversation folder holding tab-agent, neither pinned nor bookmarked.
function conversationWorld(): FakeHostWorld {
	const world = initialWorld();
	world.tabsBySpace[SPACE_1].push(
		tab("tab-agent", SPACE_1, { title: "Fix the flaky test", url: "", kind: "agent", agentId: "codex-acp" } as never),
	);
	world.foldersBySpace = {
		[SPACE_1]: [
			{
				id: "folder-chat",
				spaceId: SPACE_1,
				name: "Fix the flaky test",
				color: "#795ceb",
				isCollapsed: false,
				conversationTabId: "tab-agent",
			},
		],
	};
	world.treeItemsBySpace[SPACE_1] = [
		...world.treeItemsBySpace[SPACE_1],
		treeItem("folder-chat", SPACE_1, 5, "unpinned", "folder"),
		treeItem("tab-agent", SPACE_1, 6, "unpinned", "tab", "folder-chat"),
	];
	world.activeTabBySpace[SPACE_1] = "tab-agent";
	return world;
}

// The conversation header's rename field open on a new name.
async function conversationRename(page: Page) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{ event: "agentCatalog", agents: [{ id: "codex-acp", name: "Codex", description: "" }], projects: [], home: "/Users/example" },
		{
			event: "conversationsChanged",
			conversations: [
				{ tabId: "tab-agent", agentId: "codex-acp", title: "Fix the flaky test", state: "idle", unread: false, spaceId: SPACE_1, spaceName: "Work", running: false },
			],
		},
		{ event: "conversationOpened", tabId: "tab-agent", agentId: "codex-acp", cwd: "/Users/example/Code/acme", state: "idle", checkpoints: [], updates: [] },
	]);
	const view = page.locator(".conversation");
	await view.waitFor({ state: "visible", timeout: 5000 }).catch(() => {});
	await view.getByRole("button", { name: "Rename conversation" }).click({ timeout: 5000 }).catch(() => {});
	const input = view.locator("input.rename");
	await input.fill("Flaky test hunt", { timeout: 5000 }).catch(() => {});
	await page.waitForTimeout(300);
}

scenarios.push(
	{ name: "conversation-rename-light", world: conversationWorld(), run: conversationRename },
	{ name: "conversation-rename-dark", world: conversationWorld(), colorScheme: "dark", run: conversationRename },
);
