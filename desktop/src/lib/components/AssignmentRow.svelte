<script lang="ts">
  // Ligne de devoir : rendu coché, échéance, état Google, actions au survol.
  import { openUrl } from '@tauri-apps/plugin-opener';
  import Upload from '@lucide/svelte/icons/upload';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Pencil from '@lucide/svelte/icons/pencil';
  import Trash from '@lucide/svelte/icons/trash-2';
  import CloudCheck from '@lucide/svelte/icons/cloud-check';
  import CloudAlert from '@lucide/svelte/icons/cloud-alert';
  import CloudUpload from '@lucide/svelte/icons/cloud-upload';
  import Checkbox from './ui/Checkbox.svelte';
  import CourseCode from './ui/CourseCode.svelte';
  import { dayMonthTime, relativeDay, time } from '$lib/dates';
  import { isUrgent } from '$lib/metrics';
  import { tintVar, type Assignment } from '$lib/model';
  import { courseById, db } from '$lib/stores/db.svelte';
  import { isAssignmentLink, router } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';
  import { confirmAction } from '$lib/confirm';

  let { assignment, showsCourse = true, compact = false }: { assignment: Assignment; showsCourse?: boolean; compact?: boolean } = $props();

  const course = $derived(courseById(assignment.courseId));
  const overdue = $derived(!assignment.isSubmitted && assignment.dueDate < Date.now());
  const urgent = $derived(!assignment.isSubmitted && isUrgent(assignment));

  function toggleSubmitted() {
    assignment.isSubmitted = !assignment.isSubmitted;
    sync.assignmentDidChange(assignment);
  }

  async function remove() {
    if (!(await confirmAction(`Supprimer « ${assignment.title} » ?`))) return;
    sync.assignmentWillBeDeleted(assignment);
    db.assignments = db.assignments.filter((a) => a.id !== assignment.id);
  }

  const syncTitle = $derived(
    assignment.syncState === 'synced'
      ? 'Synchronisé avec Google Calendar'
      : assignment.syncState === 'failed'
        ? `Échec de synchronisation : ${assignment.lastSyncError ?? ''}`
        : 'En attente de synchronisation'
  );
</script>

<div class="row assignment" class:compact>
  <Checkbox checked={assignment.isSubmitted} tint={tintVar(course?.tint)} label={assignment.isSubmitted ? 'Rendu' : 'À rendre'} onclick={toggleSubmitted} />
  <button class="main" onclick={() => router.editAssignment(assignment.id)}>
    <span class="title truncate" class:done={assignment.isSubmitted}>
      {#if assignment.priority === 2 && !assignment.isSubmitted}<span class="priority" title="Priorité haute">!</span>{/if}
      {assignment.title}
    </span>
    <span class="meta t-caption ink-3">
      <span>{assignment.kind}</span>
      {#if assignment.moodleKey}<span>· Moodle</span>{/if}
    </span>
  </button>
  <span class="on-hover actions">
    {#if isAssignmentLink(assignment.submitURL)}
      <button class="icon-btn small" title="Déposer des fichiers sur Moodle…" aria-label="Déposer sur Moodle" onclick={() => router.submitToMoodle(assignment.submitURL, assignment.title)}>
        <Upload size={13} />
      </button>
    {/if}
    {#if assignment.submitURL}
      <button class="icon-btn small" title="Ouvrir le lien de rendu" aria-label="Ouvrir le lien de rendu" onclick={() => openUrl(assignment.submitURL!)}>
        <ExternalLink size={13} />
      </button>
    {/if}
    <button class="icon-btn small" title="Modifier" aria-label="Modifier" onclick={() => router.editAssignment(assignment.id)}><Pencil size={13} /></button>
    <button class="icon-btn small" title="Supprimer" aria-label="Supprimer" onclick={remove}><Trash size={13} /></button>
  </span>
  {#if assignment.syncToCalendar}
    <span class="sync" class:failed={assignment.syncState === 'failed'} title={syncTitle}>
      {#if assignment.syncState === 'synced'}<CloudCheck size={14} />{:else if assignment.syncState === 'failed'}<CloudAlert size={14} />{:else}<CloudUpload size={14} />{/if}
    </span>
  {/if}
  {#if showsCourse && course}
    <button class="plain" onclick={() => router.openCourse(course.id)} title="Ouvrir {course.code}"><CourseCode code={course.code} tint={course.tint} /></button>
  {/if}
  <span class="due t-caption num" class:accent={overdue || urgent} title={dayMonthTime(assignment.dueDate)}>
    {relativeDay(assignment.dueDate)} · {time(assignment.dueDate)}
  </span>
</div>

<style>
  .assignment {
    min-height: 44px;
    padding: 0 var(--space-sm);
  }
  .assignment.compact {
    min-height: 40px;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: 2px;
    border: none;
    background: none;
    padding: 4px 0;
    text-align: left;
  }
  .title {
    max-width: 100%;
  }
  .title.done {
    color: var(--ink-tertiary);
    text-decoration: line-through;
  }
  .priority {
    color: var(--accent);
    font-weight: 700;
    margin-right: 4px;
  }
  .meta {
    display: flex;
    gap: 4px;
  }
  .compact .meta {
    display: none;
  }
  .actions {
    display: flex;
    gap: 2px;
  }
  .sync {
    display: grid;
    place-items: center;
    width: 18px;
    color: var(--ink-tertiary);
  }
  .sync.failed {
    color: var(--accent);
  }
  .due {
    min-width: 112px;
    text-align: right;
    color: var(--ink-secondary);
  }
  .due.accent {
    color: var(--accent);
  }
  .plain {
    border: none;
    background: none;
    padding: 0;
  }
</style>
