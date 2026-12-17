import { getByPath, resolveRepeatItemStatePath, resolveRepeatStatePath, validateSpec } from "@json-render/core";
import type { BridgePluginPanelElement, BridgePluginPanelRow, BridgePluginPanelSlot, BridgePluginPanelSpec } from "../bridge/protocol";

export type PluginPanelRow = BridgePluginPanelRow;
export type PluginPanelSpec = BridgePluginPanelSpec;

export const PANEL_SLOTS: readonly BridgePluginPanelSlot[] = ["address-left", "address-right", "sidebar-left", "sidebar-right", "footer"];
export const DEFAULT_PANEL_SLOT: BridgePluginPanelSlot = "footer";

const text = (value: unknown): string => (typeof value === "string" ? value : "");
const isObject = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);
const nonEmpty = (value: unknown): value is string => typeof value === "string" && value.length > 0;
const COMPONENT_TYPES = new Set(["text", "badge", "row", "column", "button", "input"]);
const MAX_DEPTH = 12;
const MAX_NODES = 200;

const keysWithin = (value: Record<string, unknown>, allowed: readonly string[]): boolean =>
	Object.keys(value).every((key) => allowed.includes(key));

function validEvents(on: unknown, allowed: readonly string[], required?: string): boolean {
	if (on === undefined) return required === undefined;
	if (!isObject(on)) return false;
	if (required && !(required in on)) return false;
	return Object.entries(on).every(([event, list]) => {
		if (!allowed.includes(event) || !isObject(list)) return false;
		const params = list.params;
		return keysWithin(list, ["action", "params"])
			&& list.action === "panelAction"
			&& isObject(params)
			&& Object.keys(params).length === 1
			&& nonEmpty(params.action);
	});
}

function validElement(element: BridgePluginPanelElement): boolean {
	const props = element.props;
	const noChildren = !element.children || element.children.length === 0;
	switch (element.type) {
		case "text":
		case "badge":
			return Object.keys(props).length === 1 && nonEmpty(props.text) && noChildren;
		case "row":
		case "column":
			return Object.keys(props).length === 0 && (element.children?.length ?? 0) > 0;
		case "button":
			return Object.keys(props).length === 1 && nonEmpty(props.title) && noChildren
				&& validEvents(element.on, ["press"], "press");
		case "input": {
			if (!keysWithin(props, ["name", "placeholder", "value"]) || !nonEmpty(props.name)
				|| props.name.includes("/") || props.name.includes("~") || !noChildren
				|| (props.placeholder !== undefined && typeof props.placeholder !== "string")
				|| !validEvents(element.on, ["commit"])) return false;
			if (props.value === undefined || typeof props.value === "string") return true;
			return isObject(props.value) && Object.keys(props.value).length === 1
				&& props.value.$bindState === `/inputs/${props.name}`;
		}
		default:
			return false;
	}
}

/** Drops a spec outside the panel contract rather than letting plugin data reach the renderer. */
export function coercePanelSpec(raw: unknown): PluginPanelSpec | null {
	if (!isObject(raw) || !keysWithin(raw, ["root", "elements", "state"])
		|| !nonEmpty(raw.root) || !isObject(raw.elements)
		|| Object.keys(raw.elements).length > MAX_NODES
		|| (raw.state !== undefined && !isObject(raw.state))) return null;

	const elements: Record<string, BridgePluginPanelElement> = {};
	for (const [key, element] of Object.entries(raw.elements)) {
		if (!isObject(element) || !keysWithin(element, ["type", "props", "children", "visible", "on", "repeat"])
			|| !COMPONENT_TYPES.has(element.type as string) || (element.props !== undefined && !isObject(element.props))
			|| (element.children !== undefined && (!Array.isArray(element.children) || !element.children.every((key) => typeof key === "string")))
			|| (element.repeat !== undefined && (!isObject(element.repeat) || !keysWithin(element.repeat, ["statePath", "key"])))) return null;
		elements[key] = { ...(element as unknown as BridgePluginPanelElement), props: element.props ?? {} };
	}

	const spec: PluginPanelSpec = { root: raw.root, elements, ...(raw.state !== undefined ? { state: raw.state } : {}) };
	if (!validateSpec(spec, { checkOrphans: true }).valid) return null;

	let budget = MAX_NODES;
	const reachable = new Set<string>();
	const walk = (key: string, repeatBasePath: string | null, ancestors: ReadonlySet<string>, depth: number, copies: number): boolean => {
		if (depth > MAX_DEPTH || copies <= 0 || budget < copies || ancestors.has(key)) return false;
		const element = spec.elements[key];
		if (!element || !validElement(element)) return false;
		budget -= copies;
		reachable.add(key);
		let childCopies = copies;
		let childBase = repeatBasePath;
		if (element.repeat) {
			const path = resolveRepeatStatePath(element.repeat.statePath, repeatBasePath);
			if (!path) return false;
			childBase = resolveRepeatItemStatePath(path, 0);
			if (spec.state) {
				const items = getByPath(spec.state, path);
				if (!Array.isArray(items)) return false;
				childCopies = copies * Math.max(1, items.length);
			}
		}
		const nextAncestors = new Set(ancestors).add(key);
		return (element.children ?? []).every((child) => walk(child, childBase, nextAncestors, depth + 1, childCopies));
	};

	if (!walk(spec.root, null, new Set(), 1, 1)) return null;
	return reachable.size === Object.keys(spec.elements).length ? spec : null;
}

export function coercePluginPanelRow(raw: Partial<PluginPanelRow> | null | undefined): PluginPanelRow | null {
	const id = text(raw?.id);
	const pluginID = text(raw?.pluginID);
	const panelID = text(raw?.panelID);
	const view = coercePanelSpec(raw?.view);
	if (!id || !pluginID || !panelID || !view) return null;
	const slot = PANEL_SLOTS.includes(raw?.slot as BridgePluginPanelSlot) ? raw?.slot as BridgePluginPanelSlot : DEFAULT_PANEL_SLOT;
	return {
		id,
		pluginID,
		panelID,
		title: text(raw?.title) || panelID,
		view,
		...(typeof raw?.badge === "string" && raw.badge ? { badge: raw.badge } : {}),
		open: raw?.open === true,
		slot,
	};
}
