<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import Card from '../ui/Card.svelte';
  import AssignmentRow from '../AssignmentRow.svelte';
  import { upcomingAssignments } from '$lib/metrics';
  import type { Course } from '$lib/model';
  import { db } from '$lib/stores/db.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  let { course }: { course: Course } = $props();
  const upcoming = $derived(upcomingAssignments(db.assignments.filter((a) => a.courseId === course.id)));
</script>

<Card title="Devoirs à venir">
  {#snippet accessory()}
    <button class="icon-btn small" title="Nouveau devoir pour {course.code} ({shortcut('N')})" aria-label="Nouveau devoir" onclick={() => router.newAssignment(course.id)}>
      <Plus size={14} />
    </button>
  {/snippet}
  {#if upcoming.length === 0}
    <p class="t-body ink-2">Rien à rendre pour l'instant.</p>
  {:else}
    <div class="list">
      {#each upcoming as assignment (assignment.id)}
        <AssignmentRow {assignment} showsCourse={false} compact />
      {/each}
    </div>
  {/if}
</Card>

<style>
  p {
    margin: 0;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .list :global(.due) {
    min-width: 0;
  }
</style>
