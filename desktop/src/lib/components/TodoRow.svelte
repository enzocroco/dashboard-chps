<script lang="ts">
  // Ligne de tâche : case animée, hachures si non planifiée, actions révélées au survol.
  import CalendarIcon from '@lucide/svelte/icons/calendar';
  import Trash from '@lucide/svelte/icons/trash-2';
  import Checkbox from './ui/Checkbox.svelte';
  import CourseCode from './ui/CourseCode.svelte';
  import Menu from './ui/Menu.svelte';
  import { addDays, at, relativeDay, startOfDay } from '$lib/dates';
  import { isTodoOverdue } from '$lib/metrics';
  import { tintVar, type Todo } from '$lib/model';
  import { courseById, db } from '$lib/stores/db.svelte';
  import { router } from '$lib/stores/router.svelte';

  let { todo, showsCourse = false }: { todo: Todo; showsCourse?: boolean } = $props();

  const course = $derived(courseById(todo.courseId));
  /** État visuel immédiat ; le modèle change après le tracé de la coche. */
  let displayed: boolean | null = $state(null);
  const done = $derived(displayed ?? todo.isDone);
  let timer: ReturnType<typeof setTimeout> | null = null;

  function toggle() {
    const target = !done;
    displayed = target;
    if (timer) clearTimeout(timer);
    timer = setTimeout(() => {
      todo.isDone = target;
      todo.completedAt = target ? Date.now() : null;
      displayed = null;
    }, 420);
  }

  function schedule(offset: number) {
    todo.dueDate = at(addDays(startOfDay(Date.now()), offset), 18);
  }

  function remove() {
    if (timer) clearTimeout(timer);
    db.todos = db.todos.filter((t) => t.id !== todo.id);
  }

  $effect(() => () => {
    if (timer) clearTimeout(timer);
  });

  const scheduleItems = $derived([
    { label: "Aujourd'hui", action: () => schedule(0) },
    { label: 'Demain', action: () => schedule(1) },
    { label: 'Dans une semaine', action: () => schedule(7) },
    ...(todo.dueDate !== null ? [{ separator: true as const }, { label: 'Retirer la date', action: () => (todo.dueDate = null) }] : [])
  ]);
</script>

<div class="row todo" class:hatch={todo.dueDate === null && !done}>
  <Checkbox checked={done} tint={tintVar(course?.tint)} onclick={toggle} />
  <span class="title truncate" class:done>{todo.title}</span>
  <span class="on-hover actions">
    <Menu items={scheduleItems} label="Planifier">
      {#snippet trigger()}<CalendarIcon size={13} />{/snippet}
    </Menu>
    <button class="icon-btn small" title="Supprimer" aria-label="Supprimer" onclick={remove}><Trash size={13} /></button>
  </span>
  {#if showsCourse && course}
    <button class="plain" onclick={() => router.openCourse(course.id)} title="Ouvrir {course.code}">
      <CourseCode code={course.code} tint={course.tint} />
    </button>
  {/if}
  {#if todo.dueDate !== null}
    <span class="due t-caption num" class:overdue={isTodoOverdue(todo)}>{relativeDay(todo.dueDate)}</span>
  {/if}
</div>

<style>
  .todo {
    height: 36px;
    padding: 0 var(--space-sm);
  }
  .title {
    flex: 1;
    transition: color var(--spring-micro);
  }
  .title.done {
    color: var(--ink-tertiary);
    text-decoration: line-through;
  }
  .actions {
    display: flex;
    gap: 4px;
  }
  .due {
    min-width: 72px;
    text-align: right;
    color: var(--ink-tertiary);
  }
  .due.overdue {
    color: var(--accent);
  }
  .plain {
    border: none;
    background: none;
    padding: 0;
  }
</style>
