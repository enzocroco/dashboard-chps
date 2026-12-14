<script lang="ts">
  // Grille horaire jour/semaine : cours en blocs, échéances en lignes orange, heure courante.
  import EventBlock from './EventBlock.svelte';
  import DeadlineChip from './DeadlineChip.svelte';
  import { lanes } from './layout';
  import { addDays, dayMonthTime, isToday, startOfDay, weekdayShort } from '$lib/dates';
  import type { Assignment, CachedEvent } from '$lib/model';
  import { courseByCode, courseById } from '$lib/stores/db.svelte';
  import { tintVar } from '$lib/model';
  import { router } from '$lib/stores/router.svelte';

  let { days, events, deadlines }: { days: number[]; events: CachedEvent[]; deadlines: Assignment[] } = $props();

  const hourHeight = 48;
  const timed = $derived(events.filter((e) => !e.isAllDay));
  const hours = $derived.by(() => {
    const starts = timed.map((e) => new Date(e.start).getHours());
    const ends = timed.map((e) => {
      const d = new Date(e.end);
      return d.getHours() + (d.getMinutes() > 0 ? 1 : 0);
    });
    const first = Math.min(8, ...starts);
    const last = Math.max(19, ...ends.map((h) => (h === 0 ? 24 : h)));
    return Array.from({ length: Math.min(last, 24) - first }, (_, i) => first + i);
  });
  const total = $derived(hours.length * hourHeight);

  let now = $state(Date.now());
  $effect(() => {
    const timer = setInterval(() => (now = Date.now()), 60_000);
    return () => clearInterval(timer);
  });

  const y = (date: number, day: number) => ((date - startOfDay(day)) / 60_000 / 60 - hours[0]) * hourHeight;
  const dayEvents = (day: number) => timed.filter((e) => e.end > day && e.start < addDays(day, 1));
  const allDay = (day: number) => events.filter((e) => e.isAllDay && e.end > day && e.start < addDays(day, 1));
  const dayDeadlines = (day: number) => deadlines.filter((a) => startOfDay(a.dueDate) === day);

  let scroller: HTMLDivElement | undefined = $state();
  $effect(() => {
    if (!scroller) return;
    const target = Math.max(0, y(Math.max(Date.now(), at8()), startOfDay(Date.now())) - 96);
    scroller.scrollTop = target;
  });
  function at8() {
    const d = new Date();
    d.setHours(8, 0, 0, 0);
    return d.getTime();
  }
</script>

<div class="grid" style:--cols={days.length}>
  <div class="head">
    <span class="gutter"></span>
    {#each days as day (day)}
      <div class="day-head" class:today={isToday(day)}>
        <span class="t-caption ink-3">{weekdayShort(day)}</span>
        <span class="t-body-em num date">{new Date(day).getDate()}</span>
      </div>
    {/each}
  </div>
  <div class="head chips">
    <span class="gutter t-caption ink-3">Rendus</span>
    {#each days as day (day)}
      <div class="chip-cell">
        {#each dayDeadlines(day) as assignment (assignment.id)}<DeadlineChip {assignment} />{/each}
        {#each allDay(day) as event (event.uid)}
          <span class="all-day t-caption truncate" title={event.title}>
            <i style:background={tintVar(courseByCode(event.courseCode)?.tint)}></i>{event.title}
          </span>
        {/each}
      </div>
    {/each}
  </div>
  <div class="scroll body" bind:this={scroller}>
    <div class="columns" style:height="{total}px">
      <div class="gutter hours">
        {#each hours as hour (hour)}
          <span class="t-caption ink-3 num" style:height="{hourHeight}px">{String(hour).padStart(2, '0')}:00</span>
        {/each}
      </div>
      {#each days as day (day)}
        <div class="column" class:today={isToday(day)}>
          {#each hours as hour (hour)}<span class="line" style:top="{(hour - hours[0]) * hourHeight}px"></span>{/each}
          {#each lanes(dayEvents(day)) as placed (placed.event.uid)}
            {@const top = Math.max(0, y(placed.event.start, day))}
            {@const bottom = Math.min(total, y(placed.event.end, day))}
            <div
              class="slot"
              style:top="{top}px"
              style:height="{Math.max(bottom - top, 20)}px"
              style:left="calc({(placed.lane / placed.laneCount) * 100}% + 4px)"
              style:width="calc({100 / placed.laneCount}% - 8px)"
            >
              <EventBlock event={placed.event} />
            </div>
          {/each}
          {#each dayDeadlines(day).filter((a) => hours.includes(new Date(a.dueDate).getHours())) as assignment (assignment.id)}
            {@const course = courseById(assignment.courseId)}
            <button
              class="deadline"
              style:top="{y(assignment.dueDate, day)}px"
              title="{assignment.kind} · {assignment.title} — {dayMonthTime(assignment.dueDate)}"
              aria-label="{course?.code ?? ''} {assignment.title}"
              onclick={() => router.editAssignment(assignment.id)}
            ></button>
          {/each}
          {#if isToday(day) && y(now, day) >= 0 && y(now, day) <= total}
            <span class="now" style:top="{y(now, day)}px"></span>
          {/if}
        </div>
      {/each}
    </div>
  </div>
</div>

<style>
  .grid {
    display: flex;
    flex-direction: column;
    height: 100%;
    min-height: 0;
  }
  .head,
  .columns {
    display: grid;
    grid-template-columns: 56px repeat(var(--cols), minmax(0, 1fr));
  }
  .head {
    border-bottom: 0.5px solid var(--hairline);
    padding-right: 10px;
  }
  .day-head {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 2px;
    padding: var(--space-xs) 0;
  }
  .date {
    display: grid;
    place-items: center;
    min-width: 24px;
    height: 24px;
    border-radius: 999px;
  }
  .today .date {
    background: var(--accent);
    color: #fff;
  }
  .chips .gutter {
    padding: 6px 0 0 8px;
  }
  .chip-cell {
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: 4px;
    min-height: 28px;
    border-left: 0.5px solid var(--hairline);
    min-width: 0;
  }
  .all-day {
    display: flex;
    align-items: center;
    gap: 4px;
    height: 20px;
    padding: 0 6px;
    border-radius: 6px;
    background: var(--hover-fill);
  }
  .all-day i {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    flex-shrink: 0;
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: scroll;
  }
  .hours {
    display: flex;
    flex-direction: column;
  }
  .hours span {
    padding: 0 0 0 8px;
    transform: translateY(-6px);
  }
  .hours span:first-child {
    transform: none;
  }
  .column {
    position: relative;
    border-left: 0.5px solid var(--hairline);
  }
  .column.today {
    background: rgb(var(--accent-rgb) / 0.025);
  }
  .line {
    position: absolute;
    left: 0;
    right: 0;
    height: 0.5px;
    background: var(--hairline);
  }
  .slot {
    position: absolute;
    padding: 1px 0;
  }
  .deadline {
    position: absolute;
    left: 0;
    right: 0;
    height: 2px;
    padding: 0;
    border: none;
    background: var(--accent);
    z-index: 2;
  }
  .deadline::before {
    content: '';
    position: absolute;
    left: -4px;
    top: -3px;
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--accent);
  }
  .deadline::after {
    content: '';
    position: absolute;
    inset: -4px 0;
  }
  .now {
    position: absolute;
    left: 0;
    right: 0;
    height: 1px;
    background: var(--ink);
    z-index: 3;
    pointer-events: none;
  }
  .now::before {
    content: '';
    position: absolute;
    left: -4px;
    top: -3.5px;
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--ink);
  }
</style>
