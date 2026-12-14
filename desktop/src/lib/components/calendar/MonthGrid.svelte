<script lang="ts">
  import DeadlineChip from './DeadlineChip.svelte';
  import { addDays, isToday, startOfDay } from '$lib/dates';
  import { tintVar, type Assignment, type CachedEvent } from '$lib/model';
  import { courseByCode } from '$lib/stores/db.svelte';

  let { days, month, events, deadlines, openDay }: {
    days: number[];
    month: number;
    events: CachedEvent[];
    deadlines: Assignment[];
    openDay: (day: number) => void;
  } = $props();

  const weekdays = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
  const limit = 3;
  const currentMonth = $derived(new Date(month).getMonth());
</script>

<div class="month">
  <div class="weekdays">
    {#each weekdays as label (label)}<span class="t-caption ink-3">{label}</span>{/each}
  </div>
  <div class="cells">
    {#each days as day (day)}
      {@const dayDeadlines = deadlines.filter((a) => startOfDay(a.dueDate) === day)}
      {@const dayEvents = events.filter((e) => e.end > day && e.start < addDays(day, 1)).sort((a, b) => a.start - b.start)}
      {@const overflow = dayDeadlines.length + dayEvents.length - limit}
      <div
        class="cell"
        class:outside={new Date(day).getMonth() !== currentMonth}
        class:today={isToday(day)}
        role="button"
        tabindex="0"
        onclick={() => openDay(day)}
        onkeydown={(e) => e.key === 'Enter' && openDay(day)}
      >
        <span class="t-body-em num date">{new Date(day).getDate()}</span>
        {#each dayDeadlines.slice(0, limit) as assignment (assignment.id)}<DeadlineChip {assignment} showsTime={false} />{/each}
        {#each dayEvents.slice(0, Math.max(0, limit - dayDeadlines.length)) as event (event.uid)}
          <span class="event t-caption truncate" title={event.title}>
            <i style:background={tintVar(courseByCode(event.courseCode)?.tint)}></i>{event.title}
          </span>
        {/each}
        {#if overflow > 0}<span class="t-caption ink-3 num">+ {overflow}</span>{/if}
      </div>
    {/each}
  </div>
</div>

<style>
  .month {
    display: flex;
    flex-direction: column;
    height: 100%;
    min-height: 0;
  }
  .weekdays,
  .cells {
    display: grid;
    grid-template-columns: repeat(7, minmax(0, 1fr));
  }
  .weekdays {
    padding: var(--space-xs) 0;
    border-bottom: 0.5px solid var(--hairline);
  }
  .weekdays span {
    padding: 0 var(--space-sm);
  }
  .cells {
    flex: 1;
    grid-auto-rows: minmax(104px, 1fr);
    overflow: auto;
  }
  .cell {
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: 6px;
    min-width: 0;
    border-right: 0.5px solid var(--hairline);
    border-bottom: 0.5px solid var(--hairline);
    transition: background-color var(--spring-micro);
    outline: none;
  }
  .cell:hover,
  .cell:focus-visible {
    background: var(--hover-fill);
  }
  .cell.outside {
    opacity: 0.45;
  }
  .date {
    display: grid;
    place-items: center;
    min-width: 24px;
    width: fit-content;
    height: 24px;
    padding: 0 4px;
    border-radius: 999px;
  }
  .today .date {
    background: var(--accent);
    color: #fff;
  }
  .event {
    display: flex;
    align-items: center;
    gap: 4px;
    min-height: 20px;
  }
  .event i {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    flex-shrink: 0;
  }
</style>
