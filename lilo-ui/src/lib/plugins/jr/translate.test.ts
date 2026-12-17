import assert from "node:assert/strict";
import test from "node:test";
import { translateLegacyView } from "./translate";
import { validateSpec } from "@json-render/core";

test("a nested legacy tree becomes a flat spec that passes json-render validation", () => {
	const translated = translateLegacyView({
		type: "column",
		children: [
			{ type: "text", text: "One task open" },
			{ type: "input", name: "task", placeholder: "Add a task", action: "add" },
			{ type: "button", title: "Add", action: "add" },
		],
	});
	assert.ok(translated);
	const result = validateSpec(translated.spec);
	assert.equal(result.valid, true, JSON.stringify(result.issues));
});

test("button presses carry the plugin action string in the panelAction binding", () => {
	const translated = translateLegacyView({ type: "button", title: "Done", action: "toggle:42" });
	assert.ok(translated);
	const key = Object.keys(translated.spec.elements)[0];
	const element = translated.spec.elements[key] as unknown as { on: unknown };
	assert.deepEqual(element.on, {
		press: { action: "panelAction", params: { action: "toggle:42" } },
	});
});

test("inputs bind to /inputs/<name> and seed the initial state", () => {
	const translated = translateLegacyView({
		type: "input",
		name: "task",
		placeholder: "Add a task",
		value: "seeded",
		action: "add",
	});
	assert.ok(translated);
	const key = Object.keys(translated.spec.elements)[0];
	const element = translated.spec.elements[key] as { props: Record<string, unknown>; on: unknown };
	assert.deepEqual(element.props.value, { $bindState: "/inputs/task" });
	assert.equal(element.props.placeholder, "Add a task");
	assert.deepEqual(element.on, { commit: { action: "panelAction", params: { action: "add" } } });
	assert.deepEqual(translated.initialState, { inputs: { task: "seeded" } });
});

test("containers reference children by key and empty containers drop out", () => {
	const translated = translateLegacyView({
		type: "row",
		children: [
			{ type: "column", children: [{ type: "text", text: "deep" }] },
			{ type: "badge", text: "1" },
		],
	});
	assert.ok(translated);
	const root = translated.spec.elements[translated.spec.root];
	assert.equal(root.type, "row");
	assert.equal(root.children?.length, 2);
	const column = translated.spec.elements[root.children?.[0] ?? ""];
	assert.equal(column.type, "column");
	assert.equal((translated.spec.elements[column.children?.[0] ?? ""].props as { text: string }).text, "deep");
});

test("an unknown or malformed tree translates to null", () => {
	assert.equal(translateLegacyView({ type: "row", children: [] } as never), null);
});
