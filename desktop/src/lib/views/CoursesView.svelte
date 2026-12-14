<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import Pencil from '@lucide/svelte/icons/pencil';
  import Library from '@lucide/svelte/icons/library-big';
  import ProgressBar from '$lib/components/ui/ProgressBar.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import { dayMonthTime } from '$lib/dates';
  import { isUrgent, openTodos, todoProgress, upcomingAssignments } from '$lib/metrics';
  import { EXPECTED_ECTS, semesterLevel, tintVar } from '$lib/model';
  import { coursesOfSemester, db } from '$lib/stores/db.svelte';
  import { drag } from '$lib/stores/drag.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  const courses = $derived(coursesOfSemester(router.semester));
  const ects = $derived(courses.reduce((sum, c) => sum + c.ects, 0));
</script>

<div class="scroll page">
  <header>
    <div>
      <h1 class="t-page-title">Matières</h1>
      <p class="t-caption ink-3 num">{semesterLevel(router.semester)} · {courses.length} UE · {ects} / {EXPECTED_ECTS} ECTS</p>
    </div>
    <button class="btn primary" onclick={() => router.newCourse()} title={shortcut('N', true)}><Plus size={14} /> Nouvelle UE</button>
  </header>

  {#if courses.length === 0}
    <div class="card">
      <EmptyState title="Aucune UE en {router.semester}" message="Ajoute les unités d'enseignement de ce semestre pour suivre tâches et rendus.">
        {#snippet icon()}<Library size={22} />{/snippet}
        {#snippet actions()}<button class="btn primary" onclick={() => router.newCourse()}><Plus size={14} /> Ajouter une UE</button>{/snippet}
      </EmptyState>
    </div>
  {:else}
    <div class="grid">
      {#each courses as course (course.id)}
        {@const todos = db.todos.filter((t) => t.courseId === course.id)}
        {@const next = upcomingAssignments(db.assignments.filter((a) => a.courseId === course.id))[0]}
        <div class="course card" class:dropping={drag.courseId === course.id} data-drop-course={course.id} style:--tint={tintVar(course.tint)}>
          <button class="open" onclick={() => router.openCourse(course.id)} aria-label="Ouvrir {course.code}"></button>
          <div class="top">
            <CourseCode code={course.code} tint={course.tint} />
            <span class="t-caption ink-3 num">{course.ects} ECTS</span>
            <button class="icon-btn small edit" title="Modifier l'UE" aria-label="Modifier l'UE" onclick={() => router.editCourse(course.id)}>
              <Pencil size={13} />
            </button>
          </div>
          <h2 class="t-card-title title">{course.title}</h2>
          <p class="t-caption ink-3 truncate">
            {[course.teachers.join(', '), course.rooms[0]].filter(Boolean).join(' · ') || ' '}
          </p>
          <div class="bottom">
            <p class="t-caption num" class:accent={next && isUrgent(next)} class:ink-3={!next}>
              {next ? `${next.kind} · ${dayMonthTime(next.dueDate)}` : 'Aucun rendu à venir'}
            </p>
            <div class="progress">
              <ProgressBar progress={todoProgress(todos)} tint={tintVar(course.tint)} height={6} />
              <span class="t-caption ink-3 num">{openTodos(todos).length} à faire</span>
            </div>
          </div>
          {#if drag.courseId === course.id}<span class="drop t-caption">Déposer dans {course.code}</span>{/if}
        </div>
      {/each}
    </div>
  {/if}
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl);
    display: flex;
    flex-direction: column;
    gap: var(--space-lg);
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
  }
  h1,
  h2,
  p {
    margin: 0;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
    gap: var(--space-md);
  }
  .course {
    position: relative;
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
    padding: var(--space-lg);
    min-height: 184px;
    transition: transform var(--spring-micro), border-color var(--spring-micro), background-color var(--spring-micro);
  }
  .course:hover {
    border-color: var(--stroke-strong);
    background: var(--surface-raised);
  }
  .course:active {
    transform: scale(0.99);
  }
  .course.dropping {
    border: 1.5px dashed var(--tint);
    background: color-mix(in srgb, var(--tint) 8%, var(--surface));
  }
  .open {
    position: absolute;
    inset: 0;
    border: none;
    background: none;
    border-radius: inherit;
  }
  .top {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .edit {
    margin-left: auto;
    position: relative;
    opacity: 0;
    transition: opacity var(--spring-micro);
  }
  .course:hover .edit,
  .edit:focus-visible {
    opacity: 1;
  }
  .title {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .bottom {
    margin-top: auto;
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
    pointer-events: none;
  }
  .progress {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
  }
  .progress span {
    white-space: nowrap;
  }
  .drop {
    position: absolute;
    right: var(--space-md);
    bottom: var(--space-md);
    color: var(--tint);
  }
</style>
