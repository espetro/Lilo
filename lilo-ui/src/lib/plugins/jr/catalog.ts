import { defineCatalog } from "@json-render/core";
import { schema } from "@json-render/svelte/schema";
import { z } from "zod";

/**
 * The plugin panel catalog: the only components a sidecar may render.
 * Mirrors the legacy six-node catalog one-to-one so existing panels translate.
 */
export const pluginCatalog = defineCatalog(schema, {
	components: {
		text: {
			props: z.object({ text: z.string() }),
			slots: [],
			description: "A paragraph of text",
		},
		badge: {
			props: z.object({ text: z.string() }),
			slots: [],
			description: "A small status badge",
		},
		row: {
			props: z.object({}),
			slots: ["default"],
			description: "A horizontal flex container for children",
		},
		column: {
			props: z.object({}),
			slots: ["default"],
			description: "A vertical flex container for children",
		},
		button: {
			props: z.object({ title: z.string() }),
			slots: [],
			description: "A button; pressing it emits the press event",
		},
		input: {
			props: z.object({
				name: z.string(),
				placeholder: z.string().optional(),
				value: z.string().optional(),
			}),
			slots: [],
			description: "A text input; Enter emits the commit event",
		},
	},
	actions: {
		panelAction: {
			params: z.object({ action: z.string() }),
			description: "Forward an action string, with the input values, to the owning plugin",
		},
	},
});
