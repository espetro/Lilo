<script lang="ts">
  import type { BaseComponentProps } from "@json-render/svelte";

  type Props = BaseComponentProps<Record<string, never>>

  let { children }: Props = $props();
</script>

<div class="catalog-column">
  {@render children?.()}
</div>

<style>
  .catalog-column {
    display: flex;
    gap: var(--space-8);
    min-width: 0;
    flex-direction: column;
  }
</style>
