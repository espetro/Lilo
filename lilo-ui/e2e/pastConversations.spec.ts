// Past conversations in the Agents popover and renaming any conversation, pinned or not.
import { expect, test, type Page } from "@playwright/test";
import { bootChrome, sentCommands, type FakeHostWorld } from "./fakeHost";
import { initialWorld, SPACE_1, SPACE_2 } from "./fixtures";
import { tab, treeItem } from "../src/stores/testFixtures";

const agents = [{ id: "codex-acp", name: "Codex", description: "" }];

function receive(page: Page, messages: Record<string, unknown>[]) {
	return page.evaluate((list) => {
		for (const message of list) window.__lilo!.receive(message as never);
	}, messages);
}

async function enableAgents(page: Page) {
	await receive(page, [
		{ event: "settingsLoaded", settings: { agentsEnabled: "true" } },
		{ event: "agentCatalog", agents, projects: [], home: "/Users/example" },
	]);
}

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

const pastConversations = [
	{
		event: "conversationsChanged",
		conversations: [],
		past: [
			{ tabId: "past-1", agentId: "codex-acp", title: "Migrate the build", cwd: "/Users/example/Code/acme", spaceId: SPACE_1, spaceName: "Work", lastActivity: Date.now() - 3_600_000 },
			{ tabId: "past-2", agentId: "codex-acp", title: "Trim the sidebar", cwd: "/Users/example/Code/lilo", spaceId: SPACE_2, spaceName: "Play", lastActivity: Date.now() - 86_400_000 },
			{ tabId: "past-3", agentId: "codex-acp", title: "Fix the flaky test", cwd: "/Users/example/Code/acme", spaceId: SPACE_1, spaceName: "Work", lastActivity: Date.now() - 172_800_000 },
		],
	},
];

test("the Agents popover lists past conversations and reopens one in its Space", async ({ page }) => {
	await bootChrome(page, initialWorld());
	await enableAgents(page);
	await receive(page, pastConversations);

	await page.locator(".agents-button").first().click();
	const popover = page.locator(".float-popover");
	await expect(popover).toBeVisible();
	await expect(popover.locator(".section-label")).toHaveText(["Past"]);
	await expect(popover.getByText("Migrate the build")).toBeVisible();
	await expect(popover.getByText("Trim the sidebar")).toBeVisible();

	await popover.getByRole("button", { name: /Trim the sidebar/ }).click();

	const commands = await sentCommands(page);
	expect(commands.filter((command) => command.action === "switchSpace").at(-1)?.payload).toMatchObject({ id: SPACE_2 });
	expect(commands.filter((command) => command.action === "openPastConversation").at(-1)?.payload).toEqual({ tabId: "past-2" });
});

test("the Agents popover's past search narrows the list", async ({ page }) => {
	await bootChrome(page, initialWorld());
	await enableAgents(page);
	await receive(page, pastConversations);

	await page.locator(".agents-button").first().click();
	const popover = page.locator(".float-popover");
	await popover.locator(".search").fill("sidebar");

	await expect(popover.getByText("Trim the sidebar")).toBeVisible();
	await expect(popover.getByText("Migrate the build")).toHaveCount(0);
});

test("a conversation row renames on double-click without pinning", async ({ page }) => {
	await bootChrome(page, conversationWorld());
	await enableAgents(page);

	const row = page.locator(".conversation-row").first();
	await row.locator(".title").dblclick();
	const input = row.locator("input.rename");
	await input.fill("Release checklist");
	await input.press("Enter");

	const renames = (await sentCommands(page)).filter((command) => command.action === "renameConversation");
	expect(renames.at(-1)?.payload).toEqual({ tabId: "tab-agent", title: "Release checklist" });
});

test("the conversation header's rename button names an unpinned conversation", async ({ page }) => {
	await bootChrome(page, conversationWorld());
	await enableAgents(page);
	await receive(page, [
		{
			event: "conversationsChanged",
			conversations: [
				{ tabId: "tab-agent", agentId: "codex-acp", title: "Fix the flaky test", state: "idle", unread: false, spaceId: SPACE_1, spaceName: "Work", running: false },
			],
		},
		{ event: "conversationOpened", tabId: "tab-agent", agentId: "codex-acp", cwd: "/Users/example/Code/acme", state: "idle", checkpoints: [], updates: [] },
	]);

	const view = page.locator(".conversation");
	await view.waitFor({ state: "visible", timeout: 5000 });
	await view.getByRole("button", { name: "Rename conversation" }).click();
	const input = view.locator("input.rename");
	await input.fill("Flaky test hunt");
	await input.press("Enter");

	const renames = (await sentCommands(page)).filter((command) => command.action === "renameConversation");
	expect(renames.at(-1)?.payload).toEqual({ tabId: "tab-agent", title: "Flaky test hunt" });
});
