import assert from "node:assert/strict";
import test from "node:test";
import { coercePanelSpec, coercePluginPanelRow } from "./panelModel";

const leaf = (type: "text" | "badge" = "text", text = "Ready") => ({ type, props: { text } });

const tasksSpec = () => ({
	root: "root",
	elements: {
		root: { type: "column", children: ["inputRow", "summary"] },
		inputRow: { type: "row", children: ["taskInput", "addButton"] },
		taskInput: {
			type: "input",
			props: { name: "task", placeholder: "Add a task", value: { $bindState: "/inputs/task" } },
			on: { commit: { action: "panelAction", params: { action: "add" } } },
		},
		addButton: {
			type: "button",
			props: { title: "Add" },
			on: { press: { action: "panelAction", params: { action: "add" } } },
		},
		summary: { type: "badge", props: { text: "2 tasks open" } },
	},
	state: { inputs: { task: "" } },
});

test("coercePanelSpec accepts a flat json-render spec with the six panel components and state", () => {
	const spec = coercePanelSpec(tasksSpec());
	assert.equal(spec?.root, "root");
	assert.equal(spec?.elements.inputRow?.children?.length, 2);
	assert.deepEqual(spec?.state, { inputs: { task: "" } });
	assert.deepEqual(coercePanelSpec({ root: "root", elements: { root: leaf() } })?.state, undefined);
});

test("coercePanelSpec rejects the legacy nested tree, unknown components and unknown actions", () => {
	assert.equal(coercePanelSpec({ type: "text", text: "Ready" }), null);
	assert.equal(coercePanelSpec({ root: "root", elements: { root: { type: "html", props: { html: "<b>hi</b>" } } } }), null);

	const spec = tasksSpec();
	assert.equal(coercePanelSpec({
		...spec,
		elements: {
			...spec.elements,
			addButton: { type: "button", props: { title: "Add" }, on: { press: { action: "runScript", params: { action: "add" } } } },
		},
	}), null);
});

test("coercePanelSpec enforces the panel prop and event contract", () => {
	assert.equal(coercePanelSpec({ root: "root", elements: { root: leaf("text", "") } }), null);
	assert.equal(coercePanelSpec({ root: "root", elements: { root: { type: "row", children: [] } } }), null);
	assert.equal(coercePanelSpec({ root: "root", elements: { root: { type: "button", props: { title: "Add" } } } }), null);
	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "button", props: { title: "Add" }, on: { press: { action: "panelAction", params: { action: "" } } } } },
	}), null);
	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "input", props: { name: "task", value: { $bindState: "/other/task" } } } },
	}), null);

	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "input", props: { name: "task", value: "literal" } } },
	}), null);
	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "input", props: { name: "task", placeholder: "Add" } } },
	}), null);

	const watched = tasksSpec();
	assert.equal(coercePanelSpec({
		...watched,
		elements: {
			...watched.elements,
			taskInput: {
				...watched.elements.taskInput,
				watch: { "/inputs/task": { action: "panelAction", params: { action: "add" } } },
			},
		},
	}), null);
});

test("coercePanelSpec rejects cycles, orphans and missing children", () => {
	assert.equal(coercePanelSpec({
		root: "a",
		elements: {
			a: { type: "column", children: ["b"] },
			b: { type: "column", children: ["a"] },
		},
	}), null);
	assert.equal(coercePanelSpec({ root: "root", elements: { root: leaf(), orphan: leaf() } }), null);
	assert.equal(coercePanelSpec({ root: "root", elements: { root: { type: "column", children: ["missing"] } } }), null);
});

test("coercePanelSpec rejects an input named __proto__", () => {
	// Upstream refuses to write a state path with a __proto__ segment, so such an input would
	// type locally and never reach inputValues.
	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "input", props: { name: "__proto__", value: { $bindState: "/inputs/__proto__" } } } },
	}), null);
});

test("coercePanelSpec rejects a __proto__ element key", () => {
	// The chrome copies elements into a plain object, where the key __proto__ would mutate the
	// prototype instead of adding an element, so it is never a valid element key.
	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: leaf(), ["__proto__"]: leaf() },
	}), null);

	assert.equal(coercePanelSpec({
		root: "root",
		elements: { root: { type: "column", children: ["__proto__"] }, ["__proto__"]: leaf() },
	}), null);

	assert.ok(coercePanelSpec({ root: "root", elements: { root: leaf() } }));
});

test("coercePanelSpec rejects repeat (including the nested bypass)", () => {
	assert.equal(coercePanelSpec({
		root: "root",
		elements: {
			root: { type: "column", children: ["row"] },
			row: { type: "row", repeat: { statePath: "/items" }, children: ["label"] },
			label: leaf(),
		},
		state: { items: [1, 2, 3] },
	}), null);

	// The nested shape is the bypass a repeat accounting walk would miss: the first outer item
	// holds an empty array and the later ones hold a hundred each.
	const inner = Array.from({ length: 100 }, () => 1);
	const groups = [{ items: [] }, ...Array.from({ length: 9 }, () => ({ items: inner }))];
	assert.equal(coercePanelSpec({
		root: "root",
		elements: {
			root: { type: "column", children: ["outer"] },
			outer: { type: "row", repeat: { statePath: "/groups" }, children: ["inner"] },
			inner: { type: "row", repeat: { statePath: { $item: "items" } }, children: ["label"] },
			label: leaf(),
		},
		state: { groups },
	}), null);
});

test("deep nesting, wide trees stop before the chrome", () => {
	const chain: Record<string, unknown> = {};
	for (let level = 1; level <= 12; level += 1) {
		chain[`n${level}`] = level === 12 ? leaf() : { type: "column", children: [`n${level + 1}`] };
	}
	assert.ok(coercePanelSpec({ root: "n1", elements: chain }));
	chain.n13 = leaf();
	chain.n12 = { type: "column", children: ["n13"] };
	assert.equal(coercePanelSpec({ root: "n1", elements: chain }), null);

	const wide: Record<string, unknown> = {};
	for (let index = 0; index < 199; index += 1) wide[`t${index}`] = leaf();
	wide.root = { type: "column", children: Array.from({ length: 199 }, (_, index) => `t${index}`) };
	assert.ok(coercePanelSpec({ root: "root", elements: wide }));
	wide.t199 = leaf();
	wide.root = { type: "column", children: Array.from({ length: 200 }, (_, index) => `t${index}`) };
	assert.equal(coercePanelSpec({ root: "root", elements: wide }), null);
});

test("shared element references exceeding node cap are rejected", () => {
	// The same leaf under two columns is 302 visits, over the node budget of 200.
	const wide: Record<string, unknown> = {};
	for (let index = 0; index < 150; index += 1) wide[`t${index}`] = leaf();
	wide.root2 = { type: "column", children: Array.from({ length: 150 }, (_, index) => `t${index}`) };
	wide.root = { type: "column", children: ["root2", ...Array.from({ length: 150 }, (_, index) => `t${index}`)] };
	assert.equal(coercePanelSpec({ root: "root", elements: wide }), null);
});

test("a panel row keeps a valid slot and badge and drops rows without a flat spec", () => {
	const view = { root: "root", elements: { root: leaf() } };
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
