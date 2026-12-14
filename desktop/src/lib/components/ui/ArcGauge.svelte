<script lang="ts">
  import type { Snippet } from 'svelte';
  // Jauge en arc de 270° avec graduations, comme DataViz.ArcGauge.
  let { progress, tint = 'var(--accent)', size = 160, lineWidth = 8, children }: {
    progress: number;
    tint?: string;
    size?: number;
    lineWidth?: number;
    children?: Snippet;
  } = $props();

  const span = 0.75;
  const r = $derived(size / 2 - lineWidth / 2);
  const circumference = $derived(2 * Math.PI * r);
  const clamped = $derived(Math.min(Math.max(progress, 0), 1));
  const ticks = $derived.by(() => {
    const radius = size / 2 - lineWidth - 8;
    return Array.from({ length: 37 }, (_, index) => {
      const angle = ((135 + 270 * (index / 36)) * Math.PI) / 180;
      const length = index % 6 === 0 ? 6 : 3;
      return {
        x1: size / 2 + Math.cos(angle) * radius,
        y1: size / 2 + Math.sin(angle) * radius,
        x2: size / 2 + Math.cos(angle) * (radius - length),
        y2: size / 2 + Math.sin(angle) * (radius - length)
      };
    });
  });
</script>

<div class="gauge" style:width="{size}px" style:height="{size}px">
  <svg width={size} height={size} viewBox="0 0 {size} {size}" aria-hidden="true">
    {#each ticks as t, i (i)}
      <line x1={t.x1} y1={t.y1} x2={t.x2} y2={t.y2} class="tick" />
    {/each}
    <circle
      cx={size / 2}
      cy={size / 2}
      {r}
      class="track"
      stroke-width={lineWidth}
      stroke-dasharray="{circumference * span} {circumference}"
      transform="rotate(135 {size / 2} {size / 2})"
    />
    <circle
      cx={size / 2}
      cy={size / 2}
      {r}
      class="value"
      stroke={tint}
      stroke-width={lineWidth}
      stroke-dasharray="{circumference * span * clamped} {circumference}"
      transform="rotate(135 {size / 2} {size / 2})"
      opacity={clamped > 0 ? 1 : 0}
    />
  </svg>
  <div class="center">{@render children?.()}</div>
</div>

<style>
  .gauge {
    position: relative;
    flex-shrink: 0;
  }
  svg {
    position: absolute;
    inset: 0;
  }
  .tick {
    stroke: rgb(var(--ink-rgb) / 0.26);
    stroke-width: 1;
  }
  circle {
    fill: none;
    stroke-linecap: round;
  }
  .track {
    stroke: var(--surface-sunken);
  }
  .value {
    transition: stroke-dasharray var(--spring-panel);
  }
  .center {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
  }
</style>
