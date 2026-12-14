import { defineRegistry } from "@json-render/svelte";
import { pluginCatalog } from "./catalog";
import JrBadge from "./JrBadge.svelte";
import JrButton from "./JrButton.svelte";
import JrColumn from "./JrColumn.svelte";
import JrInput from "./JrInput.svelte";
import JrRow from "./JrRow.svelte";
import JrText from "./JrText.svelte";

export const { registry } = defineRegistry(pluginCatalog, {
	components: {
		text: JrText,
		badge: JrBadge,
		row: JrRow,
		column: JrColumn,
		button: JrButton,
		input: JrInput,
	},
});
