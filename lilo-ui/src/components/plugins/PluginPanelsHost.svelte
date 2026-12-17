<!-- Plugin notch panels: collapsed to user-placed icons, expanding to declarative catalog cards.
     Mounted with the deferred chrome so a browser without panels pays only this small host. -->
<script lang="ts">
  import { onMount } from "svelte";
  import { reportInteractiveZone } from "../../lib/actions/interactiveZone";
  import "../../lib/i18n/pluginCatalog";
  import { t } from "../../lib/i18n/state.svelte";
  import { getPluginPanels, loadPluginPanels, setPluginPanelOpen } from "../../stores/pluginPanels.svelte";
  import PluginPanelCard from "./PluginPanelCard.svelte";

  const panels = $derived(getPluginPanels());
  const slots = $derived([...new Set(panels.map((panel) => panel.slot))]);

  onMount(() => loadPluginPanels());
</script>

{#each slots as slot (slot)}
  <div class={`plugin-slot slot-${slot}`} use:reportInteractiveZone={{ id: `plugin-panels-${slot}` }}>
    {#each panels.filter((panel) => panel.slot === slot) as panel (panel.id)}
      <div class="panel-item">
        <button
          class="panel-icon"
          type="button"
          aria-label={t("plugins.togglePanel", { name: panel.title })}
          aria-expanded={panel.open}
          onclick={() => setPluginPanelOpen(panel, !panel.open)}
        >
          <span aria-hidden="true">{Array.from(panel.title)[0] ?? "?"}</span>
          {#if panel.badge}<span class="panel-badge" aria-hidden="true">{panel.badge}</span>{/if}
        </button>
        {#if panel.open}
          <PluginPanelCard {panel} {slot} />
        {/if}
      </div>
    {/each}
  </div>
{/each}

<style>
  .plugin-slot {
    position: fixed;
    z-index: 30;
    display: flex;
    gap: var(--space-8);
    pointer-events: auto;
  }

  .slot-footer {
    right: 16px;
    bottom: 16px;
    flex-direction: row-reverse;
  }

  .slot-address-left {
    top: 8px;
    left: 52px;
  }

  .slot-address-right {
    top: 8px;
    right: 16px;
    flex-direction: row-reverse;
  }

  .slot-sidebar-left,
  .slot-sidebar-right {
    top: 50%;
    flex-direction: column;
    transform: translateY(-50%);
  }

  .slot-sidebar-left { left: 48px; }
  .slot-sidebar-right { right: 8px; }

  .panel-item {
    position: relative;
  }

  .panel-icon {
    position: relative;
    display: grid;
    place-items: center;
    width: 32px;
    height: 32px;
    border: 1px solid var(--border);
    border-radius: 50%;
    background: var(--bg-secondary);
    color: var(--text-primary);
    box-shadow: var(--shadow-popover);
    font-size: var(--font-size-sm);
    font-weight: var(--font-weight-semibold);
    cursor: pointer;
  }

  .panel-icon:hover {
    background: var(--bg-hover);
  }

  .panel-icon:focus-visible {
    outline: var(--focus-outline);
    outline-offset: 2px;
  }

  .panel-badge {
    position: absolute;
    right: -5px;
    bottom: -4px;
    min-width: 16px;
    height: 16px;
    box-sizing: border-box;
    padding: 0 4px;
    border-radius: var(--radius-chip);
    background: var(--accent);
    color: var(--accent-text);
    font-size: var(--font-size-2xs);
    font-weight: var(--font-weight-bold);
    line-height: 16px;
    text-align: center;
  }

</style>
