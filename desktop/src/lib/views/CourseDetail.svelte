<script lang="ts">
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import Pencil from '@lucide/svelte/icons/pencil';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import TodoPanel from '$lib/components/course/TodoPanel.svelte';
  import UpcomingCard from '$lib/components/course/UpcomingCard.svelte';
  import AssessmentsCard from '$lib/components/course/AssessmentsCard.svelte';
  import NotesCard from '$lib/components/course/NotesCard.svelte';
  import FilesCard from '$lib/components/course/FilesCard.svelte';
  import MoodleCard from '$lib/components/course/MoodleCard.svelte';
  import { semesterLevel, tintVar, type Course } from '$lib/model';
  import { sortedAssessments } from '$lib/metrics';
  import { drag } from '$lib/stores/drag.svelte';
  import { moodle } from '$lib/stores/moodle.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  let { course }: { course: Course } = $props();
  const assessments = $derived(sortedAssessments(course).filter((a) => a.weight > 0));
</script>

<div class="scroll page" data-drop-course={course.id} class:dropping={drag.courseId === course.id} style:--tint={tintVar(course.tint)}>
  <div class="inner">
    <div>
      <button class="btn ghost small" onclick={() => router.closeCourse()} title="Retour aux matières ({shortcut('[')})">
        <ChevronLeft size={14} /> Matières
      </button>
    </div>

    <section class="card header">
      <div class="identity">
        <div class="line">
          <CourseCode code={course.code} tint={course.tint} />
          <span class="t-caption ink-3">{semesterLevel(course.semester)} · {course.semester}</span>
        </div>
        <h1 class="t-page-title">{course.title}</h1>
        <p class="t-body ink-2">
          {[course.teachers.join(', '), course.rooms.join(', ')].filter(Boolean).join(' · ') || 'Enseignants et salles à renseigner'}
        </p>
      </div>
      <div class="ects">
        <span class="t-metric num">{course.ects}</span>
        <span class="t-caption ink-3">crédits ECTS</span>
      </div>
      <button class="icon-btn" title="Modifier l'UE" aria-label="Modifier l'UE" onclick={() => router.editCourse(course.id)}><Pencil size={15} /></button>
      <div class="weights">
        {#if assessments.length}
          <div class="weight-bar">
            {#each assessments as a (a.kind)}
              <span style:flex={a.weight} class="segment {a.kind}" title="{a.kind} · {Math.round(a.weight * 100)} %"></span>
            {/each}
          </div>
          <div class="weight-legend">
            {#each assessments as a (a.kind)}
              <span class="t-caption num"><i class="segment {a.kind}"></i><b class="t-code-small">{a.kind}</b> {Math.round(a.weight * 100)} %</span>
            {/each}
          </div>
        {:else}
          <p class="t-caption ink-3">Modalités d'évaluation à renseigner</p>
        {/if}
      </div>
    </section>

    <div class="split">
      <div class="main"><TodoPanel {course} /></div>
      <div class="side">
        <UpcomingCard {course} />
        <AssessmentsCard {course} />
      </div>
    </div>

    <div class="pair">
      <NotesCard {course} />
      <FilesCard {course} />
    </div>

    {#if moodle.isConnected}<MoodleCard {course} />{/if}
  </div>
  {#if drag.courseId === course.id}
    <div class="drop-banner floating t-body-em">Déposer dans {course.code}</div>
  {/if}
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl);
    position: relative;
    transition: box-shadow var(--spring-micro);
  }
  .page.dropping {
    box-shadow: inset 0 0 0 2px var(--tint);
  }
  .inner {
    max-width: 1280px;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: var(--space-xl);
  }
  .inner > div:first-child {
    margin-bottom: calc(-1 * var(--space-xs));
  }
  h1,
  p {
    margin: 0;
  }
  .header {
    display: grid;
    grid-template-columns: 1fr auto auto;
    gap: var(--space-md) var(--space-xl);
    padding: var(--space-xl);
    align-items: start;
  }
  .identity {
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
    min-width: 0;
  }
  .line {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .ects {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
  }
  .weights {
    grid-column: 1 / -1;
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
  }
  .weight-bar {
    display: flex;
    gap: 4px;
    height: 8px;
  }
  .weight-bar .segment {
    border-radius: 999px;
  }
  .weight-legend {
    display: flex;
    gap: var(--space-md);
  }
  .weight-legend span {
    display: flex;
    align-items: center;
    gap: 6px;
    color: var(--ink-secondary);
  }
  .weight-legend i {
    width: 8px;
    height: 8px;
    border-radius: 50%;
  }
  .segment.CC {
    background: var(--tint);
  }
  .segment.TP {
    background: color-mix(in srgb, var(--tint) 55%, transparent);
  }
  .segment.CT {
    background: var(--ink);
  }
  .split {
    display: grid;
    grid-template-columns: minmax(0, 1fr) 344px;
    gap: var(--space-md);
    align-items: start;
  }
  .side {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  .pair {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(320px, 1fr));
    gap: var(--space-md);
    align-items: start;
  }
  @media (max-width: 1080px) {
    .split {
      grid-template-columns: 1fr;
    }
  }
  .drop-banner {
    position: fixed;
    bottom: 32px;
    left: calc(50% + 124px);
    translate: -50% 0;
    padding: 12px 20px;
    border-radius: 999px;
    color: var(--tint);
    border: 1.5px dashed var(--tint);
    pointer-events: none;
  }
</style>
