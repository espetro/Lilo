import type { Spec } from "@json-render/core";
import type { PluginCatalogNode } from "../panelModel";

export interface TranslatedPanel {
	spec: Spec;
	initialState: Record<string, unknown>;
}

const MAX_NODES = 200;

/**
 * Translates the legacy nested catalog tree into a json-render flat spec.
 * Input values bind to `/inputs/<name>` in the renderer state so action
 * payloads keep carrying every input value, as the legacy renderer did.
 */
export function translateLegacyView(root: PluginCatalogNode): TranslatedPanel | null {
	const elements: Record<string, unknown> = {};
	const inputs: Record<string, string> = {};
	let count = 0;
	let budget = MAX_NODES;

	function visit(node: PluginCatalogNode): string | null {
		if (budget <= 0) return null;
		budget -= 1;
		const key = `e${count++}`;
		switch (node.type) {
			case "text":
			case "badge":
				elements[key] = { type: node.type, props: { text: node.text ?? "" }, children: [] };
				break;
			case "button":
				elements[key] = {
					type: "button",
					props: { title: node.title ?? "" },
					children: [],
					on: { press: { action: "panelAction", params: { action: node.action ?? "" } } },
				};
				break;
			case "input": {
				const name = node.name ?? "";
				inputs[name] = node.value ?? "";
				const element: Record<string, unknown> = {
					type: "input",
					props: {
						name,
						...(node.placeholder ? { placeholder: node.placeholder } : {}),
						value: { $bindState: `/inputs/${name}` },
					},
					children: [],
				};
				if (node.action) {
					element.on = { commit: { action: "panelAction", params: { action: node.action } } };
				}
				elements[key] = element;
				break;
			}
			case "row":
			case "column": {
				const children = (node.children ?? []).map(visit).filter((child): child is string => child !== null);
				if (!children.length) return null;
				elements[key] = { type: node.type, props: {}, children };
				break;
			}
			default:
				return null;
		}
		return key;
	}

	const rootKey = visit(root);
	if (!rootKey) return null;
	return {
		spec: { root: rootKey, elements: elements as Spec["elements"] },
		initialState: { inputs },
	};
}
