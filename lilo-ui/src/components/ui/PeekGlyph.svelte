<!-- A card over a page (uix:map-overlay, MIT). Apart from icons.ts: the sidebar draws it before that table loads. -->
<script lang="ts">
  let { size = 12 }: { size?: number } = $props();
</script>

<svg
  class="peek-glyph"
  width={size}
  height={size}
  viewBox="0 0 24 24"
  fill="none"
  stroke="currentColor"
  stroke-width={36 / size}
  stroke-linejoin="round"
  aria-hidden="true"
>
  <rect x="2.5" y="2.5" width="13" height="13" rx="3.5" />
  <rect x="8.5" y="8.5" width="13" height="13" rx="3.5" />
</svg>

<style>
  .peek-glyph {
    flex: none;
  }
</style>
