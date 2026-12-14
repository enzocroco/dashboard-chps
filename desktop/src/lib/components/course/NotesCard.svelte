<script lang="ts">
  // Notes Obsidian d'une UE : dossier associé, note index ou tag #chps/<code>.
  import Plus from '@lucide/svelte/icons/plus';
  import FileText from '@lucide/svelte/icons/file-text';
  import Ellipsis from '@lucide/svelte/icons/ellipsis';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Card from '../ui/Card.svelte';
  import Menu, { type MenuItem } from '../ui/Menu.svelte';
  import { relativeTime } from '$lib/dates';
  import type { Course } from '$lib/model';
  import { router, shortcut } from '$lib/stores/router.svelte';
  import { vault, VaultService } from '$lib/stores/vault.svelte';
  import { errorMessage } from '$lib/api';

  let { course }: { course: Course } = $props();
  const limit = 6;
  const notes = $derived(vault.isConnected ? vault.notesFor(course) : []);
  let creating = $state(false);
  let title = $state('');

  const subtitle = $derived(
    !vault.isConnected ? 'Vault non connecté' : notes.length === 0 ? 'Aucune note' : `${notes.length} note${notes.length > 1 ? 's' : ''}`
  );

  const menuItems = $derived.by((): MenuItem[] => {
    const folders = vault.folders.slice(0, 200);
    const items: MenuItem[] = [{ header: 'Dossier du cours' }, { label: 'Aucun', checked: !course.vaultFolder, action: () => (course.vaultFolder = null) }];
    for (const folder of folders) items.push({ label: folder, checked: course.vaultFolder === folder, action: () => (course.vaultFolder = folder) });
    items.push({ separator: true }, { header: 'Note index' }, { label: 'Aucune', checked: !course.vaultIndexNote, action: () => (course.vaultIndexNote = null) });
    for (const note of notes.slice(0, 40))
      items.push({ label: note.title, checked: course.vaultIndexNote === note.path, action: () => (course.vaultIndexNote = note.path) });
    if (course.vaultIndexNote) {
      items.push({ separator: true }, { label: 'Ouvrir la note index', action: () => router.openNote(course.vaultIndexNote!) });
    }
    return items;
  });

  async function create() {
    if (!title.trim()) return;
    try {
      const path = await vault.createNote(title, course);
      title = '';
      creating = false;
      router.openNote(path, true);
    } catch (error) {
      router.announce(`Note non créée : ${errorMessage(error)}`);
    }
  }
</script>

<Card title="Notes Obsidian" {subtitle}>
  {#snippet accessory()}
    {#if vault.isConnected}
      <div class="tools">
        <button class="icon-btn small" title="Nouvelle note pour {course.code}" aria-label="Nouvelle note" onclick={() => (creating = !creating)}>
          <Plus size={14} />
        </button>
        <Menu items={menuItems} label="Associer un dossier ou une note index">
          {#snippet trigger()}<Ellipsis size={14} />{/snippet}
        </Menu>
      </div>
    {/if}
  {/snippet}

  {#if !vault.isConnected}
    <p class="t-body ink-2">Connecte ton Vault pour lire et écrire tes notes de cours depuis cette fiche.</p>
    <div><button class="btn secondary small" onclick={() => vault.choose()}>Connecter le Vault…</button></div>
  {:else}
    {#if creating}
      <label class="field">
        <input
          placeholder="Titre de la note"
          bind:value={title}
          onkeydown={(e) => {
            if (e.key === 'Enter') void create();
            if (e.key === 'Escape') creating = false;
          }}
        />
        <span class="keycap">↵</span>
      </label>
    {/if}
    {#if notes.length === 0}
      <p class="t-body ink-2">Aucune note liée. Associe un dossier (menu ⋯) ou tague tes notes #{VaultService.tag(course)}.</p>
    {:else}
      <div class="list">
        {#each notes.slice(0, limit) as note (note.path)}
          <div class="row note">
            <button class="main" onclick={() => router.openNote(note.path)}>
              <span class="icon"><FileText size={14} /></span>
              <span class="text">
                <span class="t-body-em truncate">{note.title}{#if note.path === course.vaultIndexNote}<span class="badge">index</span>{/if}</span>
                <span class="t-caption ink-3 truncate">{note.excerpt || note.path}</span>
              </span>
              <span class="t-caption ink-3 num when">{relativeTime(note.modified)}</span>
            </button>
            <button class="icon-btn small on-hover" title="Ouvrir dans Obsidian" aria-label="Ouvrir dans Obsidian" onclick={() => vault.openInObsidian(note.path)}>
              <ExternalLink size={13} />
            </button>
          </div>
        {/each}
      </div>
      {#if notes.length > limit}
        <button class="more t-caption" onclick={() => router.openLibrary('notes', course.id)}>
          + {notes.length - limit} autres notes · {shortcut('K')} pour chercher
        </button>
      {/if}
    {/if}
  {/if}
</Card>

<style>
  p {
    margin: 0;
    line-height: 1.5;
  }
  .tools {
    display: flex;
    gap: 2px;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .note {
    padding-right: var(--space-xs);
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
  .text .badge {
    margin-left: 6px;
  }
  .when {
    white-space: nowrap;
  }
  .more {
    border: none;
    background: none;
    color: var(--ink-tertiary);
    padding: 0;
    text-align: left;
  }
  .more:hover {
    color: var(--ink);
  }
</style>
