// Notch panel store: loaded with the deferred chrome, since the collapsed icons are chrome even
// when Settings never opens. Rows still carry no process cost — opening one is what wakes its plugin.
import { on, postMessage } from "../lib/bridge";
import { coercePluginPanelRow, type PluginPanelRow } from "../lib/plugins/panelModel";
import type { BridgePluginPanelSlot } from "../lib/bridge/protocol";

let _panels = $state.raw<PluginPanelRow[]>([]);
let _loaded = $state(false);
let _requested = false;

on("pluginPanelsChanged", (data) => {
	_panels = (Array.isArray(data.panels) ? data.panels : []).map(coercePluginPanelRow).filter((row) => row !== null);
	_loaded = true;
});

export function loadPluginPanels(): void {
	if (_requested) return;
	_requested = true;
	postMessage("getPluginPanels");
}

export const getPluginPanels = (): PluginPanelRow[] => _panels;
export const arePluginPanelsLoaded = (): boolean => _loaded;

export function setPluginPanelOpen(row: PluginPanelRow, open: boolean): void {
	postMessage("setPluginPanelState", { pluginID: row.pluginID, panelID: row.panelID, open });
}

export function setPluginPanelSlot(row: PluginPanelRow, slot: BridgePluginPanelSlot): void {
	postMessage("setPluginPanelState", { pluginID: row.pluginID, panelID: row.panelID, slot });
}

export function pluginPanelAction(row: PluginPanelRow, action: string, values: Record<string, string>): void {
	postMessage("pluginPanelAction", { pluginID: row.pluginID, panelID: row.panelID, action, values });
}
