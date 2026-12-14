<script lang="ts">
  // Bibliothèque : tous les fichiers de cours et toutes les notes du Vault, par UE.
  import Search from '@lucide/svelte/icons/search';
  import Upload from '@lucide/svelte/icons/upload';
  import Plus from '@lucide/svelte/icons/plus';
  import FileText from '@lucide/svelte/icons/file-text';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import FolderOpen from '@lucide/svelte/icons/folder-open';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import Menu, { type MenuItem } from '$lib/components/ui/Menu.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import FileRow from '$lib/components/FileRow.svelte';
  import { relativeTime } from '$lib/dates';
  import { FILE_CATEGORIES, tintVar, type Course, type FileCategory } from '$lib/model';
  import { courseById, db, sortedCourses } from '$lib/stores/db.svelte';
  import { library } from '$lib/stores/library.svelte';
  import { drag } from '$lib/stores/drag.svelte';
  import { router, type LibraryMode } from '$lib/stores/router.svelte';
  import { vault } from '$lib/stores/vault.svelte';
  import { errorMessage, type VaultNote } from '$lib/api';

  type Sort = 'Récents' | 'Nom';
  const modes: { id: LibraryMode; name: string }[] = [
    { id: 'files', name: 'Fichiers' },
    { id: 'notes', name: 'Notes' }
  ];
  let mode = $state(modes.find((m) => m.id === router.libraryMode)!);
  $effect(() => {
    router.libraryMode = mode.id;
  });
  let query = $state('');
  let sort: Sort = $state('Récents');
  let category: FileCategory | null = $state(null);
  let selected: string | null = $state(null);
  let creatingNote = $state(false);
  let noteTitle = $state('');

  const courses = $derived(sortedCourses());
  const scope = $derived(router.libraryCourseId);
  const needle = $derived(query.trim().toLowerCase());

  const files = $derived(
    db.files
      .filter((f) => (scope ? f.courseId === scope : true))
      .filter((f) => (category ? f.category === category : true))
      .filter((f) => !needle || f.fileName.toLowerCase().includes(needle) || (courseById(f.courseId)?.code.toLowerCase().includes(needle) ?? false))
      .sort((a, b) => (sort === 'Nom' ? a.fileName.localeCompare(b.fileName, 'fr') : b.importedAt - a.importedAt))
  );

  /** Notes du Vault rattachées à une UE ; les autres vont dans « Hors UE ». */
  const noteOwner = $derived.by(() => {
    const owner = new Map<string, Course>();
    for (const course of courses) for (const note of vault.notesFor(course)) if (!owner.has(note.path)) owner.set(note.path, course);
    return owner;
  });
  const notes = $derived(
    vault.notes
      .filter((n) => (scope ? noteOwner.get(n.path)?.id === scope : true))
      .filter((n) => !needle || n.title.toLowerCase().includes(needle) || n.path.toLowerCase().includes(needle) || n.excerpt.toLowerCase().includes(needle) || n.tags.some((t) => t.includes(needle)))
      .sort((a, b) => (sort === 'Nom' ? a.title.localeCompare(b.title, 'fr') : b.modified - a.modified))
  );

  const countFor = (course: Course | null) =>
    mode.id === 'files'
      ? db.files.filter((f) => (course ? f.courseId === course.id : true)).length
      : course
        ? vault.notes.filter((n) => noteOwner.get(n.path)?.id === course.id).length
        : vault.notes.length;

  const sortItems = $derived<MenuItem[]>(
    (['Récents', 'Nom'] as Sort[]).map((s) => ({ label: s, checked: sort === s, action: () => (sort = s) }))
  );
  const categoryItems = $derived<MenuItem[]>([
    { label: 'Toutes les catégories', checked: category === null, action: () => (category = null) },
    { separator: true },
    ...FILE_CATEGORIES.map((c) => ({ label: c, checked: category === c, action: () => (category = c) }))
  ]);

  async function createNote() {
    const course = courseById(scope);
    if (!course || !noteTitle.trim()) return;
    try {
      const path = await vault.createNote(noteTitle, course);
      noteTitle = '';
      creatingNote = false;
      router.openNote(path, true);
    } catch (error) {
      router.announce(`Note non créée : ${errorMessage(error)}`);
    }
  }

  function onkeydown(event: KeyboardEvent) {
    if (router.hasSheet || router.paletteOpen) return;
    const target = event.target as HTMLElement;
    if (target.closest('input, textarea')) return;
    if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return;
    const ids = mode.id === 'files' ? files.map((f) => f.id) : notes.map((n) => n.path);
    if (!ids.length) return;
    event.preventDefault();
    const index = selected ? ids.indexOf(selected) : -1;
    const next = ids[Math.min(Math.max(index + (event.key === 'ArrowDown' ? 1 : -1), 0), ids.length - 1)];
    selected = next;
    document.querySelector<HTMLElement>(`[data-row-id="${CSS.escape(next)}"] [tabindex="0"], [data-row-id="${CSS.escape(next)}"] button`)?.focus();
  }
</script>

<svelte:window {onkeydown} />

<div class="page">
  <header>
    <div>
      <h1 class="t-page-title">Bibliothèque</h1>
      <p class="t-caption ink-3 num">
        {db.files.length} fichier{db.files.length > 1 ? 's' : ''} · {vault.isConnected ? `${vault.notes.length} notes dans ${vault.vaultName}` : 'Vault non connecté'}
      </p>
    </div>
    <div class="tools">
      <label class="field search">
        <Search size={14} class="ink-3" />
        <input placeholder={mode.id === 'files' ? 'Rechercher un fichier' : 'Rechercher une note'} bind:value={query} onkeydown={(e) => e.key === 'Escape' && (query = '')} />
      </label>
      <PillPicker options={modes} bind:value={mode} label={(m) => m.name} />
      <Menu items={sortItems} label="Trier" buttonClass="btn secondary small" align="end">{#snippet trigger()}{sort}{/snippet}</Menu>
      {#if mode.id === 'files'}
        <Menu items={categoryItems} label="Catégorie" buttonClass="btn secondary small" align="end">{#snippet trigger()}{category ?? 'Catégories'}{/snippet}</Menu>
        {#if scope}
          <button class="btn primary small" onclick={() => { const c = courseById(scope); if (c) void library.chooseAndImport(c); }}><Upload size={13} /> Importer…</button>
        {/if}
      {:else if scope && vault.isConnected}
        <button class="btn primary small" onclick={() => (creatingNote = !creatingNote)}><Plus size={13} /> Nouvelle note</button>
      {/if}
    </div>
  </header>

  <div class="body">
    <nav class="scopes card" aria-label="UE">
      <button class="scope" class:active={scope === null} onclick={() => (router.libraryCourseId = null)}>
        <span class="t-body-em">Tout</span><span class="t-caption ink-3 num">{countFor(null)}</span>
      </button>
      {#each courses as course (course.id)}
        <button
          class="scope"
          class:active={scope === course.id}
          class:dropping={drag.courseId === course.id}
          data-drop-course={mode.id === 'files' ? course.id : undefined}
          style:--tint={tintVar(course.tint)}
          onclick={() => (router.libraryCourseId = course.id)}
        >
          <span class="dot"></span>
          <span class="t-code-small">{course.code}</span>
          <span class="t-caption ink-3 truncate grow">{course.title}</span>
          <span class="t-caption ink-3 num">{countFor(course)}</span>
        </button>
      {/each}
      {#if scope}
        <div class="scope-actions">
          <button class="btn ghost small" onclick={() => router.openCourse(scope)}>Fiche UE</button>
        </div>
      {/if}
    </nav>

    <section class="list card" data-drop-course={mode.id === 'files' && scope ? scope : undefined}>
      {#if mode.id === 'files'}
        {#if db.files.length === 0}
          <EmptyState title="Aucun fichier" message="Glisse des PDF ou des images sur une UE à gauche, ou importe-les depuis une fiche matière.">
            {#snippet icon()}<FolderOpen size={22} />{/snippet}
            {#snippet actions()}
              {#if scope}<button class="btn primary" onclick={() => { const c = courseById(scope); if (c) void library.chooseAndImport(c); }}>Importer des fichiers…</button>{/if}
            {/snippet}
          </EmptyState>
        {:else if files.length === 0}
          <EmptyState title="Aucun résultat" message="Aucun fichier ne correspond à ces filtres.">
            {#snippet icon()}<Search size={22} />{/snippet}
            {#snippet actions()}<button class="btn secondary" onclick={() => { query = ''; category = null; router.libraryCourseId = null; }}>Effacer les filtres</button>{/snippet}
          </EmptyState>
        {:else}
          <div class="rows scroll" role="listbox" aria-label="Fichiers">
            {#each files as file (file.id)}
              <div data-row-id={file.id}>
                <FileRow {file} showsCourse={!scope} selected={selected === file.id} onselect={() => (selected = file.id)} />
              </div>
            {/each}
          </div>
          <p class="foot t-caption ink-3">↑↓ : parcourir · Espace : aperçu rapide · ↵ ou double-clic : ouvrir · glisser des fichiers sur une UE pour les ajouter</p>
        {/if}
      {:else if !vault.isConnected}
        <EmptyState title="Vault Obsidian non connecté" message="Connecte ton Vault pour parcourir, lire et modifier tes notes de cours.">
          {#snippet icon()}<FileText size={22} />{/snippet}
          {#snippet actions()}<button class="btn primary" onclick={() => vault.choose()}>Connecter le Vault…</button>{/snippet}
        </EmptyState>
      {:else}
        {#if creatingNote}
          <label class="field create">
            <input
              placeholder="Titre de la note"
              bind:value={noteTitle}
              onkeydown={(e) => {
                if (e.key === 'Enter') void createNote();
                if (e.key === 'Escape') creatingNote = false;
              }}
            />
            <span class="keycap">↵</span>
          </label>
        {/if}
        {#if notes.length === 0}
          <EmptyState title="Aucune note" message={needle ? 'Aucune note ne correspond à cette recherche.' : `Aucune note rattachée. Associe un dossier depuis la fiche UE ou ajoute un tag #chps/<code>.`}>
            {#snippet icon()}<FileText size={22} />{/snippet}
            {#snippet actions()}{#if needle}<button class="btn secondary" onclick={() => (query = '')}>Effacer la recherche</button>{/if}{/snippet}
          </EmptyState>
        {:else}
          <div class="rows scroll">
            {#each notes.slice(0, 400) as note (note.path)}
              {@render noteRow(note)}
            {/each}
          </div>
        {/if}
      {/if}
    </section>
  </div>
</div>

{#snippet noteRow(note: VaultNote)}
  {@const owner = noteOwner.get(note.path)}
  <div class="row note" class:selected={selected === note.path} data-row-id={note.path}>
    <button class="main" onclick={() => router.openNote(note.path)} onfocus={() => (selected = note.path)}>
      <span class="icon"><FileText size={15} /></span>
      <span class="text">
        <span class="t-body-em truncate">{note.title}</span>
        <span class="t-caption ink-3 truncate">{note.excerpt || note.path}</span>
      </span>
    </button>
    {#if owner && !scope}<CourseCode code={owner.code} tint={owner.tint} />{/if}
    <span class="t-caption ink-3 num when">{relativeTime(note.modified)}</span>
    <span class="on-hover actions">
      <button class="btn ghost small" onclick={() => router.openNote(note.path, true)}>Modifier</button>
      <button class="icon-btn small" title="Ouvrir dans Obsidian" aria-label="Ouvrir dans Obsidian" onclick={() => vault.openInObsidian(note.path)}>
        <ExternalLink size={13} />
      </button>
    </span>
  </div>
{/snippet}

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl) var(--space-xxl) var(--space-xl);
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    min-height: 0;
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: var(--space-md);
    flex-wrap: wrap;
  }
  h1,
  p {
    margin: 0;
  }
  .tools {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    flex-wrap: wrap;
  }
  .search {
    width: 240px;
    height: 32px;
    gap: var(--space-xs);
  }
  .body {
    flex: 1;
    min-height: 0;
    display: grid;
    grid-template-columns: 248px minmax(0, 1fr);
    gap: var(--space-md);
  }
  .scopes {
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: var(--space-xs);
    overflow: auto;
  }
  .scope {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    min-height: 32px;
    padding: 0 var(--space-sm);
    border: none;
    border-radius: var(--radius-row);
    background: none;
    text-align: left;
    color: var(--ink);
    transition: background-color var(--spring-micro);
  }
  .scope:hover {
    background: var(--hover-fill);
  }
  .scope.active {
    background: var(--surface-raised);
    box-shadow: 0 0 0 0.5px var(--stroke-strong);
  }
  .scope:first-child {
    justify-content: space-between;
  }
  .grow {
    flex: 1;
    min-width: 0;
  }
  .dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--tint);
    flex-shrink: 0;
  }
  .scope-actions {
    margin-top: auto;
    padding: var(--space-xs);
  }
  .scope.dropping {
    box-shadow: inset 0 0 0 1.5px var(--tint);
    background: color-mix(in srgb, var(--tint) 10%, transparent);
  }
  .list {
    display: flex;
    flex-direction: column;
    min-height: 0;
    padding: var(--space-xs);
  }
  .rows {
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .foot {
    padding: var(--space-xs) var(--space-sm) 0;
    border-top: 0.5px solid var(--hairline);
  }
  .create {
    margin: var(--space-xs);
  }
  .note {
    padding-right: var(--space-sm);
  }
  .note.selected {
    background: var(--surface-raised);
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    border: none;
    background: none;
    padding: var(--space-xs) var(--space-sm);
    text-align: left;
  }
  .icon {
    width: 18px;
    display: grid;
    place-items: center;
    color: var(--ink-tertiary);
  }
  .text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .when {
    white-space: nowrap;
  }
  .actions {
    display: flex;
    align-items: center;
    gap: 2px;
  }
</style>
