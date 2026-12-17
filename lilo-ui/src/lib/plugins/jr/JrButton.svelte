<script lang="ts">
  import type { BaseComponentProps } from "@json-render/svelte";
  import UiButton from "../../../components/ui/UiButton.svelte";

  type Props = BaseComponentProps<{ title: string }>

  let { props, emit }: Props = $props();
</script>

<UiButton onclick={() => emit("press")}>{props.title}</UiButton>
