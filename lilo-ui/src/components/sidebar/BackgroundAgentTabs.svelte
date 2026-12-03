<script lang="ts">
  import { fly } from "svelte/transition";
  import { prefersReducedMotion } from "../../lib/motion/reducedMotion";
  import { closeBackgroundAgentTab, getBackgroundAgentTabs } from "../../stores/agents.svelte";
  import { t } from "../../lib/i18n/state.svelte";
  import { tooltip } from "../../lib/tooltip";

  const tabs = $derived(getBackgroundAgentTabs());

  function close(id: string): void {
    closeBackgroundAgentTab(id);
  }
</script>

{#if tabs.length > 0}
  <section
    class="background-tabs"
    transition:fly={{ y: 8, duration: prefersReducedMotion() ? 0 : 200 }}
    aria-label={t("agentTabs.background")}
  >
    <header class="head">
      <span class="label">{t("agentTabs.background")}</span>
      <button
        class="close-all"
        use:tooltip={t("agentTabs.closeAll")}
        aria-label={t("agentTabs.closeAll")}
        onclick={() => tabs.forEach((tab) => close(tab.id))}
      >
        {t("agentTabs.closeAll")}
      </button>
    </header>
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
  .label {
    font-size: var(--font-size-xs);
    font-weight: 600;
    color: var(--text-secondary);
    text-transform: uppercase;
    letter-spacing: 0.02em;
  }
  .close-all {
    border: none;
    background: none;
    padding: 1px 4px;
    border-radius: var(--radius-xs);
    font-size: var(--font-size-xs);
    color: var(--text-secondary);
    cursor: default;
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
