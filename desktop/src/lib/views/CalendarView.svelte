<script lang="ts">
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import LinkIcon from '@lucide/svelte/icons/link';
  import CalendarIcon from '@lucide/svelte/icons/calendar';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import TimeGrid from '$lib/components/calendar/TimeGrid.svelte';
  import MonthGrid from '$lib/components/calendar/MonthGrid.svelte';
  import { addDays, addMonths, dayMonthLong, isoWeek, monthYear, shortDate, startOfDay, startOfMonth, startOfWeek } from '$lib/dates';
  import { db } from '$lib/stores/db.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';

  type Scope = 'Jour' | 'Semaine' | 'Mois';
  let scope: Scope = $state('Semaine');
  let anchor = $state(Date.now());

  const days = $derived.by(() => {
    if (scope === 'Jour') return [startOfDay(anchor)];
    if (scope === 'Semaine') {
      const start = startOfWeek(anchor);
      return Array.from({ length: 7 }, (_, i) => addDays(start, i));
    }
    const gridStart = startOfWeek(startOfMonth(anchor));
    return Array.from({ length: 42 }, (_, i) => addDays(gridStart, i));
  });

  const range = $derived([days[0], addDays(days[days.length - 1], 1)] as const);
  const events = $derived(db.events.filter((e) => e.end > range[0] && e.start < range[1]));
  const deadlines = $derived(db.assignments.filter((a) => a.dueDate >= range[0] && a.dueDate < range[1]));

  const title = $derived.by(() => {
    if (scope === 'Jour') return dayMonthLong(anchor).replace(/^./, (c) => c.toUpperCase());
    if (scope === 'Semaine') {
      const first = days[0];
      const last = days[6];
      return `Semaine ${isoWeek(first)} · ${shortDate(first)} – ${shortDate(last)} ${new Date(last).getFullYear()}`;
    }
    return monthYear(anchor);
  });

  function step(direction: number) {
    anchor = scope === 'Jour' ? addDays(anchor, direction) : scope === 'Semaine' ? addDays(anchor, 7 * direction) : addMonths(anchor, direction);
  }

  function onkeydown(event: KeyboardEvent) {
    if (!(event.ctrlKey || event.metaKey) || router.hasSheet || router.paletteOpen) return;
    if (event.key === 'ArrowLeft') step(-1);
    else if (event.key === 'ArrowRight') step(1);
    else if (event.key.toLowerCase() === 't') anchor = Date.now();
    else return;
    event.preventDefault();
  }
</script>

<svelte:window {onkeydown} />

<div class="page">
  <header>
    <div class="nav">
      <h1 class="t-page-title num">{title}</h1>
      <div class="buttons">
        <button class="icon-btn" title="Précédent ({shortcut('←')})" aria-label="Précédent" onclick={() => step(-1)}><ChevronLeft size={16} /></button>
        <button class="btn secondary small" title={shortcut('T')} onclick={() => (anchor = Date.now())}>Aujourd'hui</button>
        <button class="icon-btn" title="Suivant ({shortcut('→')})" aria-label="Suivant" onclick={() => step(1)}><ChevronRight size={16} /></button>
      </div>
    </div>
    <div class="tools">
      <PillPicker options={['Jour', 'Semaine', 'Mois'] as Scope[]} bind:value={scope} />
      <button class="icon-btn" title="Synchroniser maintenant" aria-label="Synchroniser" disabled={sync.status === 'syncing'} onclick={() => sync.syncNow()}>
        <RefreshCw size={15} class={sync.status === 'syncing' ? 'spin' : ''} />
      </button>
      <button class="btn ghost small" onclick={() => router.openSettings('calendar')}><LinkIcon size={13} /> Connexions</button>
    </div>
  </header>

  {#if sync.status === 'failed' && sync.error}
    <p class="error t-caption">{sync.error}</p>
  {/if}

  {#if db.events.length === 0}
    <div class="hint card">
      <span class="ink-3"><CalendarIcon size={16} /></span>
      <span class="t-body ink-2">
        Aucun cours importé. Colle l'adresse iCal de ton emploi du temps ADE ou connecte Google Calendar pour voir tes cours à côté des échéances.
      </span>
      <button class="btn secondary small" onclick={() => router.openSettings('calendar')}>Ouvrir les Réglages</button>
    </div>
  {/if}

  <div class="body card">
    {#if scope === 'Mois'}
      <MonthGrid
        {days}
        month={anchor}
        {events}
        {deadlines}
        openDay={(day) => {
          anchor = day;
          scope = 'Jour';
        }}
      />
    {:else}
      <TimeGrid {days} {events} {deadlines} />
    {/if}
  </div>
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl) var(--space-xxl) var(--space-xl);
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    min-height: 0;
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-md);
    flex-wrap: wrap;
  }
  h1 {
    margin: 0;
  }
  .nav,
  .tools,
  .buttons {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .nav {
    gap: var(--space-md);
  }
  .hint {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    padding: var(--space-sm) var(--space-md);
  }
  .hint .t-body {
    flex: 1;
  }
  .error {
    margin: 0;
    color: var(--accent);
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }
</style>
