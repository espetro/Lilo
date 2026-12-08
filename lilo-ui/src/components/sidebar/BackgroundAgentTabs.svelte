<script lang="ts">
  import { fly } from "svelte/transition";
  import { prefersReducedMotion } from "../../lib/motion/reducedMotion";
  import { closeBackgroundAgentTab, getBackgroundAgentTabs } from "../../stores/agents.svelte";
  import { getSetting, setSetting } from "../../stores/settings.svelte";
  import { t } from "../../lib/i18n/state.svelte";
  import { tooltip } from "../../lib/tooltip";

  let { spaceId }: { spaceId: string } = $props();

  const tabs = $derived(getBackgroundAgentTabs().filter((tab) => tab.spaceId === spaceId));
  const label = $derived(t("agentTabs.background"));
  // A reminder, not part of the tab list: folded until the user opens it, the choice kept per space.
  const folded = $derived(getSetting(`sidebarFoldedBackgroundTabs.${spaceId}`, "true") !== "false");

  function toggleFolded(): void {
    setSetting(`sidebarFoldedBackgroundTabs.${spaceId}`, folded ? "false" : "true");
  }

  function handleKeydown(event: KeyboardEvent): void {
    if (event.key === "Enter" || event.key === " ") toggleFolded();
    else if (event.key === "ArrowRight" && folded) setSetting(`sidebarFoldedBackgroundTabs.${spaceId}`, "false");
    else if (event.key === "ArrowLeft" && !folded) setSetting(`sidebarFoldedBackgroundTabs.${spaceId}`, "true");
    else return;
    event.preventDefault();
    event.stopPropagation();
  }

  function close(id: string): void {
    closeBackgroundAgentTab(id);
  }
</script>

{#if tabs.length > 0}
  <section
    class="background-tabs"
    class:folded
    transition:fly={{ y: 8, duration: prefersReducedMotion() ? 0 : 200 }}
    aria-label={label}
  >
    <div class="head">
      <button
        class="toggle"
        aria-expanded={!folded}
        onclick={toggleFolded}
        onkeydown={handleKeydown}
      >
        <span class="chevron" aria-hidden="true">
          <svg width="10" height="10" viewBox="0 0 10 10" fill="none">
            <path d="M3.75 2.25 6.5 5 3.75 7.75" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" />
          </svg>
        </span>
        <span class="label">{label}</span>
        <span class="count">{tabs.length}</span>
      </button>
      <button
        class="close-all"
        use:tooltip={t("agentTabs.closeAll")}
        aria-label={t("agentTabs.closeAll")}
        onclick={() => tabs.forEach((tab) => close(tab.id))}
      >
        {t("agentTabs.closeAll")}
      </button>
    </div>
    {#if !folded}
      <ul role="list">
        {#each tabs as tab (tab.id)}
          <li class="row" title={tab.client ? `${tab.title} — ${tab.client}` : tab.title}>
            <!-- Loaded on demand: the group shows only once an agent parks a tab, so the first frame goes without. -->
            {#await import("./AgentMascot.svelte") then { default: AgentMascot }}
              <span class="glyph" aria-hidden="true"><AgentMascot ghost /></span>
            {/await}
            <span class="text">
              <span class="title">{tab.title}</span>
              {#if tab.host}<span class="host">{tab.host}</span>{/if}
            </span>
            <button
              class="close"
              use:tooltip={t("agentTabs.close")}
              aria-label={t("agentTabs.close")}
              onclick={() => close(tab.id)}
            >
              <svg width="12" height="12" viewBox="0 0 12 12" fill="none" aria-hidden="true">
                <path d="M3 3l6 6M9 3l-6 6" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" />
              </svg>
            </button>
          </li>
        {/each}
      </ul>
    {/if}
  </section>
{/if}

<style>
  .background-tabs {
    flex-shrink: 0;
    margin: 0 var(--sidebar-right-pad, 8px) 4px 8px;
    border-radius: var(--radius-md);
    background: color-mix(in srgb, var(--agents) 9%, transparent);
    padding: 4px;
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 4px 2px;
  }
  .toggle {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
    border: none;
    background: none;
    padding: 3px 4px;
    margin: -3px -4px;
    border-radius: var(--radius-xs);
    font: inherit;
    color: inherit;
    cursor: default;
  }
  .toggle:hover {
    background: color-mix(in srgb, var(--text-primary) 6%, transparent);
  }
  .toggle:focus-visible {
    outline: var(--focus-outline);
    outline-offset: -2px;
  }
  .chevron {
    flex: none;
    display: grid;
    place-items: center;
    width: 12px;
    height: 12px;
    color: var(--text-muted);
    transform: rotate(90deg);
    transition: transform var(--motion-duration-normal) var(--motion-ease-spring);
  }
  .folded .chevron {
    transform: none;
  }
  @media (prefers-reduced-motion: reduce) {
    .chevron {
      transition: none;
    }
  }
  .label {
    font-size: var(--font-size-xs);
    font-weight: 600;
    color: var(--text-secondary);
    text-transform: uppercase;
    letter-spacing: 0.02em;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .count {
    font-size: var(--font-size-xs);
    font-weight: var(--font-weight-regular);
    font-variant-numeric: tabular-nums;
    color: var(--text-muted);
  }
  .close-all {
    border: none;
    background: none;
    padding: 1px 4px;
    border-radius: var(--radius-xs);
    font-size: var(--font-size-xs);
    color: var(--text-secondary);
    cursor: default;
    flex: none;
  }
  .close-all:hover,
  .row:hover .close {
    background: color-mix(in srgb, var(--text-primary) 10%, transparent);
  }
  ul {
    margin: 0;
    padding: 0;
    list-style: none;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 6px;
    padding: 3px 4px;
    border-radius: var(--radius-xs);
    min-width: 0;
  }
  .row:hover {
    background: color-mix(in srgb, var(--text-primary) 6%, transparent);
  }
  .glyph {
    flex-shrink: 0;
    width: 16px;
    height: 16px;
    display: grid;
    place-items: center;
    opacity: 0.8;
  }
  .text {
    display: flex;
    flex-direction: column;
    min-width: 0;
    flex: 1;
  }
  .title {
    font-size: var(--font-size-sm);
    color: var(--text-primary);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .host {
    font-size: var(--font-size-2xs);
    color: var(--text-secondary);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .close {
    flex-shrink: 0;
    border: none;
    background: none;
    padding: 3px;
    border-radius: var(--radius-xs);
    color: var(--text-secondary);
    cursor: default;
    opacity: 0;
    transition: opacity var(--motion-duration-fast) ease;
  }
  .row:hover .close,
  .close:focus-visible {
    opacity: 1;
  }
  @media (prefers-reduced-motion: reduce) {
    .close {
      transition: none;
    }
  }
</style>
