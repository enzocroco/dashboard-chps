<script lang="ts">
  import { dayMonthTime, time } from '$lib/dates';
  import type { Assignment } from '$lib/model';
  import { courseById } from '$lib/stores/db.svelte';
  import { router } from '$lib/stores/router.svelte';

  let { assignment, showsTime = true }: { assignment: Assignment; showsTime?: boolean } = $props();
  const course = $derived(courseById(assignment.courseId));
</script>

<button
  class="chip t-caption"
  class:done={assignment.isSubmitted}
  title="{course?.code ?? ''} · {assignment.kind} · {assignment.title} — {dayMonthTime(assignment.dueDate)}"
  onclick={(e) => {
    e.stopPropagation();
    router.editAssignment(assignment.id);
  }}
>
  <i></i>
  {#if showsTime}<span class="num">{time(assignment.dueDate)}</span>{/if}
  <span class="truncate">{assignment.title}</span>
</button>

<style>
  .chip {
    display: flex;
    align-items: center;
    gap: 4px;
    width: 100%;
    min-height: 20px;
    padding: 0 6px;
    border: none;
    border-radius: 6px;
    background: var(--accent-soft);
    color: var(--accent);
    text-align: left;
    transition: filter var(--spring-micro);
  }
  .chip:hover {
    filter: brightness(0.95);
  }
  .chip.done {
    background: var(--hover-fill);
    color: var(--ink-tertiary);
    text-decoration: line-through;
  }
  i {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: currentColor;
    flex-shrink: 0;
  }
</style>
