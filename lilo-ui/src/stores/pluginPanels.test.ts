import assert from "node:assert/strict";
import test from "node:test";
import { freshStores, stubBridgeWindow } from "./testHarness";

type LiloWindow = { window: { __lilo: { receive(msg: Record<string, unknown>): void } } };
const receive = (msg: Record<string, unknown>): void => (globalThis as unknown as LiloWindow).window.__lilo.receive(msg);

const panel = (id: string, overrides: Record<string, unknown> = {}) => ({
	id: `app.example/${id}`,
	pluginID: "app.example",
	panelID: id,
	title: id,
	view: { root: "root", elements: { root: { type: "text", props: { text: "Ready" } } } },
	open: false,
	slot: "footer",
	...overrides,
});

async function setup() {
	const posted = stubBridgeWindow();
	const loadStore = await freshStores();
	const store = await loadStore("/src/stores/pluginPanels.svelte.ts");
	return { posted, store };
}

test("panels load once and malformed rows are dropped", async () => {
	const { posted, store } = await setup();
	assert.equal(store.arePluginPanelsLoaded(), false);
	store.loadPluginPanels();
	store.loadPluginPanels();
	assert.deepEqual(posted, [{ action: "getPluginPanels", payload: {} }]);

	receive({ event: "pluginPanelsChanged", panels: [panel("todo"), panel("bad", { view: { type: "html" } })] });
	assert.equal(store.arePluginPanelsLoaded(), true);
	assert.deepEqual(store.getPluginPanels().map((row: { panelID: string }) => row.panelID), ["todo"]);
});

test("open, slot and action commands use the bridge contract", async () => {
	const { posted, store } = await setup();
	receive({ event: "pluginPanelsChanged", panels: [panel("todo")] });
	const row = store.getPluginPanels()[0];

	store.setPluginPanelOpen(row, true);
	store.setPluginPanelSlot(row, "sidebar-right");
	store.pluginPanelAction(row, "add", { task: "Ship panels" });
	assert.deepEqual(posted, [
		{ action: "setPluginPanelState", payload: { pluginID: "app.example", panelID: "todo", open: true } },
		{ action: "setPluginPanelState", payload: { pluginID: "app.example", panelID: "todo", slot: "sidebar-right" } },
		{ action: "pluginPanelAction", payload: { pluginID: "app.example", panelID: "todo", action: "add", values: { task: "Ship panels" } } },
	]);
});
