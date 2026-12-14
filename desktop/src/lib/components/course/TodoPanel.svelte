<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import { flip } from 'svelte/animate';
  import { fade, slide } from 'svelte/transition';
  import Card from '../ui/Card.svelte';
  import PillPicker from '../ui/PillPicker.svelte';
  import Disclosure from '../ui/Disclosure.svelte';
  import TodoRow from '../TodoRow.svelte';
  import { uid, type Course, type Todo } from '$lib/model';
  import { db } from '$lib/stores/db.svelte';

  let { course }: { course: Course } = $props();

  type Filter = 'Toutes' | 'À faire' | 'Terminées';
  let filter: Filter = $state('À faire');
  let draft = $state('');
  let focused = $state(false);
  let showUnplanned = $state(true);
  let showPlanned = $state(true);
  let showDone = $state(false);

  const todos = $derived(db.todos.filter((t) => t.courseId === course.id));
  const unplanned = $derived(todos.filter((t) => !t.isDone && t.dueDate === null).sort((a, b) => a.createdAt - b.createdAt));
  const planned = $derived(todos.filter((t) => !t.isDone && t.dueDate !== null).sort((a, b) => a.dueDate! - b.dueDate!));
  const done = $derived(todos.filter((t) => t.isDone).sort((a, b) => (b.completedAt ?? b.createdAt) - (a.completedAt ?? a.createdAt)));

  function add() {
    const title = draft.trim();
    if (!title) return;
    db.todos.push({ id: uid(), courseId: course.id, title, isDone: false, createdAt: Date.now(), completedAt: null, dueDate: null });
    draft = '';
    if (filter === 'Terminées') filter = 'À faire';
  }
</script>

{#snippet group(title: string, items: Todo[], expanded: boolean, setExpanded: ((v: boolean) => void) | null)}
  <div class="group">
    {#if setExpanded}
      <Disclosure {title} count={items.length} bind:expanded={() => expanded, (v) => setExpanded(v)} />
    {:else}
      <Disclosure {title} count={items.length} expanded={true} />
    {/if}
    {#if expanded}
      <div class="items" transition:slide={{ duration: 240 }}>
        {#each items as todo (todo.id)}
          <div animate:flip={{ duration: 300 }} in:fade={{ duration: 200 }}><TodoRow {todo} /></div>
        {/each}
      </div>
    {/if}
  </div>
{/snippet}

<Card title="À faire" subtitle="{todos.length - done.length} ouvertes · {done.length} terminées">
  {#snippet accessory()}
    <PillPicker options={['Toutes', 'À faire', 'Terminées'] as Filter[]} bind:value={filter} small />
  {/snippet}
  <div class="body">
    <label class="field input" class:focused>
      <Plus size={14} class={focused ? '' : 'ink-3'} />
      <input
        placeholder="Ajouter une tâche"
        bind:value={draft}
        onfocus={() => (focused = true)}
        onblur={() => (focused = false)}
        onkeydown={(e) => e.key === 'Enter' && add()}
      />
      {#if draft || focused}
        <span class="hint t-caption ink-3" transition:fade={{ duration: 120 }}><span class="keycap">↵</span> pour enregistrer</span>
      {/if}
    </label>

    {#if todos.length === 0}
      <div class="empty">
        <p class="t-body-em">Aucune tâche pour cette matière</p>
        <p class="t-body ink-2">
          Révisions, exercices, préparation de TP : tape une tâche ci-dessus puis ↵. Les tâches sans date restent hachurées jusqu'à ce que tu les
          planifies.
        </p>
      </div>
    {:else}
      <div class="groups">
        {#if filter !== 'Terminées'}
          {@render group('Non planifiées', unplanned, showUnplanned, (v) => (showUnplanned = v))}
          {@render group('Planifiées', planned, showPlanned, (v) => (showPlanned = v))}
        {/if}
        {#if filter !== 'À faire'}
          {@render group('Terminées', done, filter === 'Terminées' ? true : showDone, filter === 'Terminées' ? null : (v) => (showDone = v))}
        {/if}
      </div>
    {/if}
  </div>
</Card>

<style>
  .body {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  .input {
    height: 40px;
    gap: var(--space-sm);
  }
  .hint {
    display: flex;
    align-items: center;
    gap: 4px;
    white-space: nowrap;
  }
  .groups {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
  }
  .group {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .items {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .empty {
    display: flex;
    flex-direction: column;
    gap: 4px;
    padding: var(--space-xs) 0;
  }
  .empty p {
    margin: 0;
    line-height: 1.5;
  }
</style>
