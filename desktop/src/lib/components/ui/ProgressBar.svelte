<script lang="ts">
  // Barre hachurée : le fond reste lisible même vide.
  let { progress, tint = 'var(--ink)', height = 8 }: { progress: number; tint?: string; height?: number } = $props();
  const clamped = $derived(Math.min(Math.max(progress, 0), 1));
</script>

<div
  class="bar"
  style:height="{height}px"
  role="progressbar"
  aria-valuenow={Math.round(clamped * 100)}
  aria-valuemin={0}
  aria-valuemax={100}
>
  <span class="fill" style:background={tint} style:width="max({clamped > 0 ? height : 0}px, {clamped * 100}%)"></span>
</div>

<style>
  .bar {
    position: relative;
    width: 100%;
    border-radius: 999px;
    overflow: hidden;
    background-color: var(--surface-sunken);
    background-image: repeating-linear-gradient(-45deg, rgb(var(--ink-rgb) / 0.08) 0 1px, transparent 1px 4px);
  }
  .fill {
    position: absolute;
    inset: 0 auto 0 0;
    border-radius: 999px;
    transition: width var(--spring-panel);
  }
</style>
