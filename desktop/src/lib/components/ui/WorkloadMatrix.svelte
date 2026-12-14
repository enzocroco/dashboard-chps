<script lang="ts">
  import { dayMonth } from '$lib/dates';
  import type { WorkloadDay } from '$lib/metrics';
  // Matrice de charge sur 4 semaines : intensité = nombre d'échéances du jour.
  let { weeks, dotSize = 16 }: { weeks: WorkloadDay[][]; dotSize?: number } = $props();
  const symbols = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

  function fill(load: number) {
    if (load === 0) return 'var(--surface-sunken)';
    if (load === 1) return 'rgb(var(--accent-rgb) / 0.35)';
    if (load === 2) return 'rgb(var(--accent-rgb) / 0.65)';
    return 'var(--accent)';
  }
  function help(day: WorkloadDay) {
    const date = dayMonth(day.date);
    return day.load === 0 ? `${date} — rien de prévu` : day.load === 1 ? `${date} — 1 échéance` : `${date} — ${day.load} échéances`;
  }
</script>

<div class="matrix" style:--dot="{dotSize}px">
  <span></span>
  {#each symbols as symbol, i (i)}<span class="t-caption ink-3 head">{symbol}</span>{/each}
  {#each weeks as week, index (index)}
    <span class="t-caption ink-3 num">{index === 0 ? 'Sem.' : `+${index}`}</span>
    {#each week as day (day.date)}
      <span
        class="dot"
        class:today={day.isToday}
        class:past={day.isPast && !day.isToday}
        style:background={fill(day.load)}
        title={help(day)}
        aria-label={help(day)}
      ></span>
    {/each}
  {/each}
</div>

<style>
  .matrix {
    display: grid;
    grid-template-columns: auto repeat(7, var(--dot));
    gap: 8px;
    align-items: center;
  }
  .head {
    text-align: center;
  }
  .dot {
    width: var(--dot);
    height: var(--dot);
    border-radius: 50%;
    position: relative;
  }
  .dot.past {
    opacity: 0.45;
  }
  .dot.today::after {
    content: '';
    position: absolute;
    inset: -3px;
    border-radius: 50%;
    border: 1.5px solid var(--ink);
  }
</style>
