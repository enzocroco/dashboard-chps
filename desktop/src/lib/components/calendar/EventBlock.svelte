<script lang="ts">
  // Bloc de cours dans la grille ; clic : fiche détaillée en popover.
  import Clock from '@lucide/svelte/icons/clock';
  import MapPin from '@lucide/svelte/icons/map-pin';
  import CalendarIcon from '@lucide/svelte/icons/calendar';
  import CourseCode from '../ui/CourseCode.svelte';
  import { dayMonth, timeRange } from '$lib/dates';
  import { tintVar, type CachedEvent } from '$lib/model';
  import { courseByCode } from '$lib/stores/db.svelte';
  import { router } from '$lib/stores/router.svelte';

  let { event }: { event: CachedEvent } = $props();
  const course = $derived(courseByCode(event.courseCode));
  let open = $state(false);
  let anchor: HTMLButtonElement | undefined = $state();
  let position = $state({ top: 0, left: 0 });

  function toggle() {
    if (!anchor) return;
    const rect = anchor.getBoundingClientRect();
    const width = 288;
    const left = rect.right + 8 + width > window.innerWidth ? rect.left - width - 8 : rect.right + 8;
    position = { top: Math.min(rect.top, window.innerHeight - 260), left: Math.max(8, left) };
    open = !open;
  }

  $effect(() => {
    if (!open) return;
    const close = (e: Event) => {
      if (e instanceof KeyboardEvent && e.key !== 'Escape') return;
      open = false;
    };
    const t = setTimeout(() => {
      window.addEventListener('mousedown', close);
      window.addEventListener('keydown', close);
    });
    return () => {
      clearTimeout(t);
      window.removeEventListener('mousedown', close);
      window.removeEventListener('keydown', close);
    };
  });
</script>

<button bind:this={anchor} class="block" style:--c={tintVar(course?.tint)} onclick={toggle} title={event.title}>
  <span class="t-caption title">{event.title}</span>
  <span class="t-caption num ink-2">{timeRange(event.start, event.end)}</span>
  {#if event.location}<span class="t-caption ink-3 truncate">{event.location}</span>{/if}
</button>

{#if open}
  <div class="detail floating t-body" style:top="{position.top}px" style:left="{position.left}px" role="dialog" tabindex="-1" aria-label={event.title} onmousedown={(e) => e.stopPropagation()}>
    {#if course}
      <button class="plain" onclick={() => { open = false; router.openCourse(course.id); }}>
        <CourseCode code={course.code} tint={course.tint} />
        <span class="t-caption ink-3">Ouvrir la fiche</span>
      </button>
    {/if}
    <p class="t-card-title">{event.title}</p>
    <p class="line num"><Clock size={13} /> {dayMonth(event.start)} · {timeRange(event.start, event.end)}</p>
    {#if event.location}<p class="line"><MapPin size={13} /> {event.location}</p>{/if}
    <p class="line ink-2"><CalendarIcon size={13} /> {event.calendarName}</p>
    {#if event.notes}<p class="notes t-caption ink-2 selectable">{event.notes}</p>{/if}
  </div>
{/if}

<style>
  .block {
    position: relative;
    width: 100%;
    height: 100%;
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: 1px;
    overflow: hidden;
    padding: 4px 6px 4px 12px;
    border: none;
    border-radius: 8px;
    background: color-mix(in srgb, var(--c) 16%, var(--surface));
    text-align: left;
    transition: filter var(--spring-micro), transform var(--spring-micro);
  }
  .block::before {
    content: '';
    position: absolute;
    left: 4px;
    top: 4px;
    bottom: 4px;
    width: 3px;
    border-radius: 2px;
    background: var(--c);
  }
  .block:hover {
    filter: brightness(0.97);
  }
  .block:active {
    transform: scale(0.98);
  }
  .title {
    font-weight: 600;
    color: var(--ink);
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .detail {
    position: fixed;
    z-index: 60;
    width: 288px;
    padding: var(--space-md);
    border-radius: 16px;
    border: 0.5px solid var(--hairline);
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .detail p {
    margin: 0;
  }
  .line {
    display: flex;
    align-items: center;
    gap: 8px;
  }
  .notes {
    max-height: 120px;
    overflow: auto;
    white-space: pre-wrap;
  }
  .plain {
    display: flex;
    align-items: center;
    gap: 8px;
    border: none;
    background: none;
    padding: 0;
  }
</style>
