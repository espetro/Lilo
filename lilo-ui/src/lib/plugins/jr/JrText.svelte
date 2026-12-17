<script lang="ts">
  import type { BaseComponentProps } from "@json-render/svelte";

  type Props = BaseComponentProps<{ text: string }>

  let { props }: Props = $props();
</script>

<p class="catalog-text">{props.text}</p>

<style>
  .catalog-text {
    margin: 0;
    color: var(--text-primary);
    font-size: var(--font-size-sm);
    line-height: 1.35;
    overflow-wrap: anywhere;
  }
</style>
