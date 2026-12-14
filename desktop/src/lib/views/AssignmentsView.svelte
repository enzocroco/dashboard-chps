<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import Inbox from '@lucide/svelte/icons/inbox';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import Menu, { type MenuItem } from '$lib/components/ui/Menu.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import AssignmentRow from '$lib/components/AssignmentRow.svelte';
  import { addDays, relativeTime, startOfWeek } from '$lib/dates';
  import { courseById, db, sortedCourses } from '$lib/stores/db.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';

  type Filter = 'À rendre' | 'Rendus' | 'Tous';
  let filter: Filter = $state('À rendre');
  let courseId: string | null = $state(null);

  const now = Date.now();
  const weekEnd = addDays(startOfWeek(now), 7);
  const scoped = $derived(
    db.assignments
      .filter((a) => (courseId ? a.courseId === courseId : true))
      .filter((a) => (filter === 'À rendre' ? !a.isSubmitted : filter === 'Rendus' ? a.isSubmitted : true))
  );
  const open = $derived(scoped.filter((a) => !a.isSubmitted).sort((a, b) => a.dueDate - b.dueDate));
  const done = $derived(scoped.filter((a) => a.isSubmitted).sort((a, b) => b.dueDate - a.dueDate));
  const groups = $derived(
    [
      { id: 'late', title: 'En retard', items: open.filter((a) => a.dueDate < now), alert: true },
      { id: 'week', title: 'Cette semaine', items: open.filter((a) => a.dueDate >= now && a.dueDate < weekEnd), alert: false },
      { id: 'later', title: 'Plus tard', items: open.filter((a) => a.dueDate >= weekEnd), alert: false },
      { id: 'done', title: 'Rendus', items: done, alert: false }
    ].filter((g) => g.items.length > 0)
  );

  const scopeItems = $derived<MenuItem[]>([
    { label: 'Toutes les UE', checked: courseId === null, action: () => (courseId = null) },
    { separator: true },
    ...sortedCourses().map((c) => ({ label: `${c.code} — ${c.title}`, checked: courseId === c.id, action: () => (courseId = c.id) }))
  ]);
  const scopeLabel = $derived(courseById(courseId)?.code ?? 'Toutes les UE');
</script>

<div class="scroll page">
  <header>
    <div class="title">
      <h1 class="t-page-title">Devoirs</h1>
      <div class="sync t-caption ink-3">
        {#if sync.status === 'syncing'}
          <RefreshCw size={12} class="spin" /> Synchronisation…
        {:else if sync.status === 'failed'}
          <span class="accent truncate" title={sync.error ?? ''}>{sync.error}</span>
        {:else if !sync.isSignedIn}
          Google Calendar non connecté · <button class="link" onclick={() => router.openSettings('calendar')}>Connecter…</button>
        {:else if sync.lastSync}
          Synchronisé {relativeTime(sync.lastSync)}
        {:else}
          Google Calendar connecté
        {/if}
      </div>
    </div>
    <div class="tools">
      <Menu items={scopeItems} label="Filtrer par UE" buttonClass="btn secondary small" align="end">
        {#snippet trigger()}{scopeLabel}{/snippet}
      </Menu>
      <PillPicker options={['À rendre', 'Rendus', 'Tous'] as Filter[]} bind:value={filter} />
      <button class="btn primary" title={shortcut('N')} onclick={() => router.newAssignment(courseId)}><Plus size={14} /> Nouveau devoir</button>
    </div>
  </header>

  {#if db.courses.length === 0}
    <div class="card">
      <EmptyState title="Ajoute d'abord une UE" message="Chaque devoir est rattaché à une matière : crée les UE de ton semestre pour commencer.">
        {#snippet icon()}<Inbox size={22} />{/snippet}
        {#snippet actions()}<button class="btn primary" onclick={() => router.newCourse()}>Créer une UE</button>{/snippet}
      </EmptyState>
    </div>
  {:else if groups.length === 0}
    <div class="card">
      <EmptyState
        title={filter === 'Rendus' ? 'Aucun devoir rendu' : 'Aucun devoir à rendre'}
        message={filter === 'Rendus' ? 'Coche un devoir pour le marquer comme rendu.' : 'Ajoute tes TP, projets et examens pour les suivre ici et dans Google Calendar.'}
      >
        {#snippet icon()}<Inbox size={22} />{/snippet}
        {#snippet actions()}<button class="btn primary" onclick={() => router.newAssignment(courseId)}><Plus size={14} /> Nouveau devoir</button>{/snippet}
      </EmptyState>
    </div>
  {:else}
    {#each groups as group (group.id)}
      <section class="card group">
        <h2 class="label" class:accent={group.alert}>{group.title} <span class="num">· {group.items.length}</span></h2>
        <div class="list">
          {#each group.items as assignment (assignment.id)}
            <AssignmentRow {assignment} />
          {/each}
        </div>
      </section>
    {/each}
  {/if}
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl);
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: var(--space-md);
    flex-wrap: wrap;
    margin-bottom: var(--space-xs);
  }
  h1,
  h2 {
    margin: 0;
  }
  .title {
    display: flex;
    flex-direction: column;
    gap: 4px;
    min-width: 0;
  }
  .sync {
    display: flex;
    align-items: center;
    gap: 4px;
    max-width: 480px;
  }
  .tools {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .group {
    padding: var(--space-md) var(--space-sm) var(--space-sm);
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
  }
  .group h2 {
    padding: 0 var(--space-sm);
  }
  .group h2.accent {
    color: var(--accent);
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--accent);
    font: inherit;
  }
</style>
