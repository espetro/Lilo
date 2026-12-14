<script lang="ts">
  import type { BaseComponentProps } from "@json-render/svelte";
  import UiBadge from "../../../components/ui/UiBadge.svelte";

  type Props = BaseComponentProps<{ text: string }>

  let { props }: Props = $props();
</script>

<UiBadge>{props.text}</UiBadge>
