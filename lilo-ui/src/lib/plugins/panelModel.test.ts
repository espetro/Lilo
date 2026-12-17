import assert from "node:assert/strict";
import test from "node:test";
import { coerceCatalogNode, coercePluginPanelRow } from "./panelModel";

test("the catalog keeps the five safe node kinds with their required fields", () => {
	const node = coerceCatalogNode({
		type: "column",
		children: [
			{ type: "text", text: "Two tasks left" },
			{ type: "badge", text: "2" },
			{ type: "input", name: "task", placeholder: "Add a task", action: "add" },
			{ type: "button", title: "Add", action: "add" },
		],
	});
	assert.equal(node?.type, "column");
	assert.equal(node?.children?.length, 4);
	assert.deepEqual(node?.children?.[2], { type: "input", name: "task", placeholder: "Add a task", action: "add" });
});

test("html and malformed nodes are dropped, and a valid branch survives beside one", () => {
	assert.equal(coerceCatalogNode({ type: "html", html: "<b>unsafe</b>" }), null);
	const row = coerceCatalogNode({
		type: "row",
		children: [
			{ type: "html", html: "<script>alert(1)</script>" },
			{ type: "text", text: "safe" },
		],
	});
	assert.deepEqual(row?.children, [{ type: "text", text: "safe" }]);
	assert.equal(coerceCatalogNode({ type: "button", title: "No action" }), null);
	assert.equal(coerceCatalogNode({ type: "input" }), null);
});

test("deep nesting and wide trees stop before the plugin can monopolize the chrome", () => {
	let deep: Record<string, unknown> = { type: "text", text: "bottom" };
	for (let depth = 0; depth < 20; depth += 1) deep = { type: "column", children: [deep] };
	assert.equal(coerceCatalogNode(deep), null);

	const wide = coerceCatalogNode({
		type: "column",
		children: Array.from({ length: 250 }, (_, index) => ({ type: "text", text: String(index) })),
	});
	assert.ok((wide?.children?.length ?? 0) < 250);
});

test("a panel row keeps a valid slot and badge and drops rows without a catalog", () => {
	const view = { type: "text", text: "Ready" } as const;
	const row = coercePluginPanelRow({
		id: "app.example/todo", pluginID: "app.example", panelID: "todo", title: "Tasks",
		view, badge: "3", open: true, slot: "sidebar-left",
	});
	assert.equal(row?.slot, "sidebar-left");
	assert.equal(row?.badge, "3");
	assert.equal(row?.open, true);
	assert.equal(coercePluginPanelRow({ id: "x", pluginID: "x", panelID: "x", view })?.slot, "footer");
	assert.equal(coercePluginPanelRow({ id: "x", pluginID: "x", panelID: "x", view: { type: "html" } as never }), null);
});
