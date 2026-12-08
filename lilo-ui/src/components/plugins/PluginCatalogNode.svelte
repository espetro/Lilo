<script lang="ts">
  import type { PluginCatalogNode } from "../../lib/plugins/panelModel";
  import UiBadge from "../ui/UiBadge.svelte";
  import UiButton from "../ui/UiButton.svelte";
  import PluginCatalogNodeView from "./PluginCatalogNode.svelte";

  interface Props {
    node: PluginCatalogNode;
    values: Record<string, string>;
    onaction: (action: string) => void;
    oninput: (name: string, value: string) => void;
  }

  let { node, values, onaction, oninput }: Props = $props();

  function commitInput(action: string | undefined): void {
    if (action) onaction(action);
  }
</script>

{#if node.type === "text"}
  <p class="catalog-text">{node.text}</p>
{:else if node.type === "badge"}
  <UiBadge>{node.text}</UiBadge>
{:else if node.type === "button"}
  <UiButton onclick={() => node.action && onaction(node.action)}>{node.title}</UiButton>
{:else if node.type === "input"}
  <input
    class="catalog-input"
    type="text"
    value={node.name ? (values[node.name] ?? node.value ?? "") : ""}
    placeholder={node.placeholder ?? ""}
    aria-label={node.placeholder ?? node.name}
    oninput={(event) => node.name && oninput(node.name, event.currentTarget.value)}
    onkeydown={(event) => event.key === "Enter" && commitInput(node.action)}
  />
{:else if node.children}
  <div class:catalog-row={node.type === "row"} class:catalog-column={node.type === "column"}>
    {#each node.children as child, index (index)}
      <PluginCatalogNodeView node={child} {values} {onaction} {oninput} />
    {/each}
  </div>
{/if}

<style>
  .catalog-text {
    margin: 0;
    color: var(--text-primary);
    font-size: var(--font-size-sm);
    line-height: 1.35;
    overflow-wrap: anywhere;
  }

  .catalog-row,
  .catalog-column {
    display: flex;
    gap: var(--space-8);
    min-width: 0;
  }

  .catalog-row {
    align-items: center;
  }

  .catalog-column {
    flex-direction: column;
  }

  .catalog-input {
    box-sizing: border-box;
    flex: 1 1 0;
    min-width: 0;
    min-height: var(--control-height-sm);
    border: 1px solid var(--border);
    border-radius: var(--radius-sm);
    background: var(--bg-primary);
    color: var(--text-primary);
    font: inherit;
    font-size: var(--font-size-sm);
    padding: 0 var(--space-8);
  }

  .catalog-input:focus-visible {
    outline: var(--focus-outline);
    outline-offset: 1px;
  }
</style>
