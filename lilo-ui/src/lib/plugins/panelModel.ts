import type { BridgePluginCatalogNode, BridgePluginPanelRow, BridgePluginPanelSlot } from "../bridge/protocol";

export type PluginPanelRow = BridgePluginPanelRow;
export type PluginCatalogNode = BridgePluginCatalogNode;

export const PANEL_SLOTS: readonly BridgePluginPanelSlot[] = ["address-left", "address-right", "sidebar-left", "sidebar-right", "footer"];
export const DEFAULT_PANEL_SLOT: BridgePluginPanelSlot = "footer";

const text = (value: unknown): string => (typeof value === "string" ? value : "");
const NODE_TYPES: readonly PluginCatalogNode["type"][] = ["text", "badge", "row", "column", "button", "input"];
const MAX_DEPTH = 12;
const MAX_NODES = 200;

/** Drops a malformed node rather than letting plugin data shape the chrome outside the catalog. */
export function coerceCatalogNode(raw: unknown, depth = 0, budget = { left: MAX_NODES }): PluginCatalogNode | null {
	if (depth > MAX_DEPTH || budget.left <= 0 || typeof raw !== "object" || raw === null) return null;
	const input = raw as Record<string, unknown>;
	const type = input.type as PluginCatalogNode["type"];
	if (!NODE_TYPES.includes(type)) return null;
	budget.left -= 1;
	const node: PluginCatalogNode = { type };
	if (type === "text" || type === "badge") {
		if (!text(input.text)) return null;
		node.text = text(input.text);
	}
	if (type === "button") {
		if (!text(input.title) || !text(input.action)) return null;
		node.title = text(input.title);
		node.action = text(input.action);
	}
	if (type === "input") {
		if (!text(input.name)) return null;
		node.name = text(input.name);
		if (text(input.placeholder)) node.placeholder = text(input.placeholder);
		if (typeof input.value === "string") node.value = input.value;
		if (text(input.action)) node.action = text(input.action);
	}
	if (type === "row" || type === "column") {
		if (!Array.isArray(input.children)) return null;
		const children = input.children.map((child) => coerceCatalogNode(child, depth + 1, budget)).filter((child) => child !== null);
		if (!children.length) return null;
		node.children = children;
	}
	return node;
}

export function coercePluginPanelRow(raw: Partial<PluginPanelRow> | null | undefined): PluginPanelRow | null {
	const id = text(raw?.id);
	const pluginID = text(raw?.pluginID);
	const panelID = text(raw?.panelID);
	const view = coerceCatalogNode(raw?.view);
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
