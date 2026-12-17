<script lang="ts">
  import type { BaseComponentProps } from "@json-render/svelte";

  type Props = BaseComponentProps<Record<string, never>>

  let { children }: Props = $props();
</script>

<div class="catalog-row">
  {@render children?.()}
</div>

<style>
  .catalog-row {
    display: flex;
    gap: var(--space-8);
    min-width: 0;
    align-items: center;
  }
</style>
