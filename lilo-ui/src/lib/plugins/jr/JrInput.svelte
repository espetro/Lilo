<script lang="ts">
  import { getBoundProp, type BaseComponentProps } from "@json-render/svelte";

  type Props = BaseComponentProps<{ name: string; placeholder?: string; value?: string }>

  let { props, emit, bindings }: Props = $props();

  const bound = getBoundProp(
    () => props.value,
    () => bindings?.value,
  );
</script>

<input
  class="catalog-input"
  type="text"
  value={bound.current ?? ""}
  placeholder={props.placeholder ?? ""}
  aria-label={props.placeholder ?? props.name}
  oninput={(event) => (bound.current = event.currentTarget.value)}
  onkeydown={(event) => event.key === "Enter" && emit("commit")}
/>

<style>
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
