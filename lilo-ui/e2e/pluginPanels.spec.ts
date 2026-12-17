import { expect, test } from "@playwright/test";
import { bootChrome, sentCommands } from "./fakeHost";
import { initialWorld } from "./fixtures";
import { pluginPanelFixtures } from "./pluginFixtures";

const boot = async (page: import("@playwright/test").Page) => {
	await bootChrome(page, { ...initialWorld(), pluginPanels: pluginPanelFixtures() });
	await expect(page.getByRole("button", { name: "Toggle Tasks panel" })).toBeVisible();
};

test("a panel starts collapsed with its badge and expands through the host state", async ({ page }) => {
	await boot(page);
	const toggle = page.getByRole("button", { name: "Toggle Tasks panel" });
	await expect(toggle.locator(".panel-badge")).toHaveText("2");
	await expect(toggle).toHaveAttribute("aria-expanded", "false");

	await toggle.click();
	expect((await sentCommands(page)).filter((command) => command.action === "setPluginPanelState").map((command) => command.payload))
		.toEqual([{ pluginID: "com.example.automations", panelID: "tasks", open: true }]);
	await expect(toggle).toHaveAttribute("aria-expanded", "true");
	await expect(page.getByRole("dialog", { name: "Tasks" })).toBeVisible();
	await expect(page.getByText("Ship the notch")).toBeVisible();
});

test("catalog input and button send one action with the current values", async ({ page }) => {
	await boot(page);
	await page.getByRole("button", { name: "Toggle Tasks panel" }).click();
	const input = page.getByRole("textbox", { name: "Add a task" });
	await input.fill("Write the release note");
	await page.getByRole("button", { name: "Add", exact: true }).click();

	expect((await sentCommands(page)).filter((command) => command.action === "pluginPanelAction").map((command) => command.payload))
		.toEqual([{ pluginID: "com.example.automations", panelID: "tasks", action: "add", values: { task: "Write the release note" } }]);
});

test("live updates keep in-progress typing unless the spec changes the input seed", async ({ page }) => {
	await boot(page);
	await page.getByRole("button", { name: "Toggle Tasks panel" }).click();
	const input = page.getByRole("textbox", { name: "Add a task" });
	await input.fill("Draft release");

	const pushPanel = async (seed: string, badge: string) => {
		const panel = pluginPanelFixtures()[0];
		panel.open = true;
		panel.badge = badge;
		panel.view.state = { inputs: { task: seed } };
		await page.evaluate((panels) => window.__lilo?.receive({ event: "pluginPanelsChanged", panels }), [panel]);
	};

	await pushPanel("", "3");
	await expect(input).toHaveValue("Draft release");
	await page.getByRole("button", { name: "Add", exact: true }).click();
	expect((await sentCommands(page)).filter((command) => command.action === "pluginPanelAction").map((command) => command.payload))
		.toEqual([{ pluginID: "com.example.automations", panelID: "tasks", action: "add", values: { task: "Draft release" } }]);

	await pushPanel("Seeded task", "4");
	await expect(input).toHaveValue("Seeded task");
	await page.getByRole("button", { name: "✓" }).click();
	expect((await sentCommands(page)).filter((command) => command.action === "pluginPanelAction").map((command) => command.payload)[1])
		.toEqual({ pluginID: "com.example.automations", panelID: "tasks", action: "toggle:task-one", values: { task: "Seeded task" } });
});

test("the user owns the panel slot and can close the panel", async ({ page }) => {
	await boot(page);
	await page.getByRole("button", { name: "Toggle Tasks panel" }).click();
	await page.getByRole("combobox", { name: "Panel position" }).selectOption("sidebar-right");
	expect((await sentCommands(page)).filter((command) => command.action === "setPluginPanelState").map((command) => command.payload))
		.toContainEqual({ pluginID: "com.example.automations", panelID: "tasks", slot: "sidebar-right" });
	await expect(page.locator(".slot-sidebar-right").getByRole("button", { name: "Toggle Tasks panel" })).toBeVisible();

	await page.getByRole("button", { name: "Close", exact: true }).click();
	expect((await sentCommands(page)).filter((command) => command.action === "setPluginPanelState").map((command) => command.payload))
		.toContainEqual({ pluginID: "com.example.automations", panelID: "tasks", open: false });
	await expect(page.getByRole("dialog", { name: "Tasks" })).toHaveCount(0);
});
