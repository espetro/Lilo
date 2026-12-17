<script lang="ts">
  import { reportInteractiveZone } from "../../lib/actions/interactiveZone";
  import { t } from "../../lib/i18n/state.svelte";
  import { PANEL_SLOTS, type PluginPanelRow } from "../../lib/plugins/panelModel";
  import { registry } from "../../lib/plugins/jr/registry";
  import { pluginPanelAction, setPluginPanelOpen, setPluginPanelSlot } from "../../stores/pluginPanels.svelte";
  import type { BridgePluginPanelSlot } from "../../lib/bridge/protocol";
  import { JsonUIProvider, Renderer } from "@json-render/svelte";
  import Icon from "../ui/Icon.svelte";

  interface Props {
    panel: PluginPanelRow;
    slot: BridgePluginPanelSlot;
  }

  let { panel, slot }: Props = $props();
  const inputValues: Record<string, string> = {};
  let seededInputs: Record<string, string> = {};

  // Sync deliberate seed changes without clobbering live typing when an update repeats the same seed.
  $effect(() => {
    const rawInputs = panel.view.state?.inputs;
    const nextSeed: Record<string, string> = {};
    if (rawInputs && typeof rawInputs === "object") {
      for (const [name, value] of Object.entries(rawInputs)) {
        if (typeof value === "string") nextSeed[name] = value;
      }
    }
    for (const name of Object.keys(seededInputs)) {
      if (!(name in nextSeed)) delete inputValues[name];
    }
    for (const [name, value] of Object.entries(nextSeed)) {
      if (seededInputs[name] !== value) inputValues[name] = value;
    }
    seededInputs = nextSeed;
  });

  function stateChange(changes: Array<{ path: string; value: unknown }>): void {
    for (const change of changes) {
      const match = /^\/inputs\/(.+)$/.exec(change.path);
      if (match && typeof change.value === "string") inputValues[match[1]] = change.value;
    }
  }

  const handlers = {
    panelAction: (params: Record<string, unknown> | undefined) => {
      if (typeof params?.action === "string") pluginPanelAction(panel, params.action, { ...inputValues });
    },
  };

  function chooseSlot(event: Event): void {
    setPluginPanelSlot(panel, (event.currentTarget as HTMLSelectElement).value as BridgePluginPanelSlot);
  }
</script>

<div class={`panel-card float-surface pos-${slot}`} role="dialog" aria-label={panel.title} use:reportInteractiveZone={{ id: `plugin-panel-${panel.id}` }}>
  <div class="panel-header">
    <strong>{panel.title}</strong>
    <select aria-label={t("plugins.panelSlot")} value={panel.slot} onchange={chooseSlot}>
      {#each PANEL_SLOTS as slot (slot)}
        <option value={slot}>{t(`plugins.panelSlots.${slot}`)}</option>
      {/each}
    </select>
    <button class="close" type="button" aria-label={t("common.close")} onclick={() => setPluginPanelOpen(panel, false)}>
      <Icon name="close" size={12} />
    </button>
  </div>
  <div class="panel-body">
    <JsonUIProvider initialState={panel.view.state ?? {}} {handlers} onStateChange={stateChange}>
      <Renderer spec={panel.view} {registry} />
    </JsonUIProvider>
  </div>
</div>

<style>
  .panel-card {
    position: absolute;
    z-index: 4;
    width: min(320px, calc(100vw - 32px));
    max-height: min(480px, calc(100vh - 80px));
    display: grid;
    grid-template-rows: auto minmax(0, 1fr);
    overflow: hidden;
  }

  .pos-footer { bottom: 40px; right: 0; }
  .pos-address-left { top: 40px; left: 0; }
  .pos-address-right { top: 40px; right: 0; }
  .pos-sidebar-left { top: 0; left: 40px; }
  .pos-sidebar-right { top: 0; right: 40px; }

  .panel-header {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto auto;
    align-items: center;
    gap: var(--space-8);
    padding: var(--space-8) var(--space-10);
    border-bottom: 1px solid var(--border);
    color: var(--text-primary);
    font-size: var(--font-size-sm);
  }

  .panel-header strong {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .panel-header select {
    max-width: 112px;
    border: 0;
    background: transparent;
    color: var(--text-muted);
    font: inherit;
    font-size: var(--font-size-xs);
  }

  .close {
    display: grid;
    place-items: center;
    width: 22px;
    height: 22px;
    border: 0;
    border-radius: var(--radius-sm);
    background: transparent;
    color: var(--text-muted);
    cursor: pointer;
  }

  .close:hover {
    background: var(--bg-hover);
    color: var(--text-primary);
  }

  .panel-body {
    display: grid;
    gap: var(--space-8);
    padding: var(--space-10);
    overflow: auto;
  }
</style>
