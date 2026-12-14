<script lang="ts">
  import FileIcon from '@lucide/svelte/icons/file-text';
  import ImageIcon from '@lucide/svelte/icons/image';
  import TriangleAlert from '@lucide/svelte/icons/triangle-alert';
  import Ellipsis from '@lucide/svelte/icons/ellipsis';
  import Menu, { type MenuItem } from './ui/Menu.svelte';
  import CourseCode from './ui/CourseCode.svelte';
  import { bytes, shortDate } from '$lib/dates';
  import { FILE_CATEGORIES, type ImportedFile } from '$lib/model';
  import { courseById } from '$lib/stores/db.svelte';
  import { library } from '$lib/stores/library.svelte';
  import { router } from '$lib/stores/router.svelte';
  import { confirmAction } from '$lib/confirm';

  let { file, selected = false, showsCourse = false, onselect }: { file: ImportedFile; selected?: boolean; showsCourse?: boolean; onselect: () => void } =
    $props();

  const missing = $derived(library.missing.has(file.id));
  const course = $derived(courseById(file.courseId));

  const items = $derived<MenuItem[]>([
    { label: 'Aperçu rapide', action: () => (router.preview = { fileId: file.id }), disabled: missing },
    { label: 'Ouvrir', action: () => library.openExternally(file), disabled: missing },
    { label: "Afficher dans l'explorateur", action: () => library.reveal(file), disabled: missing },
    { separator: true },
    { header: 'Catégorie' },
    ...FILE_CATEGORIES.map((category) => ({ label: category, checked: file.category === category, action: () => (file.category = category) })),
    { separator: true },
    {
      label: 'Mettre à la corbeille',
      danger: true,
      action: async () => {
        if (await confirmAction(`Mettre « ${file.fileName} » à la corbeille ?`, 'Mettre à la corbeille')) await library.moveToTrash(file);
      }
    }
  ]);

  function onkeydown(event: KeyboardEvent) {
    if (event.key === ' ' && !missing) {
      event.preventDefault();
      router.preview = { fileId: file.id };
    } else if (event.key === 'Enter' && !missing) {
      void library.openExternally(file);
    }
  }
</script>

<div
  class="row file"
  class:selected
  class:missing
  role="option"
  aria-selected={selected}
  tabindex="0"
  onclick={onselect}
  ondblclick={() => !missing && library.openExternally(file)}
  onfocus={onselect}
  {onkeydown}
>
  <span class="icon">{#if file.kind === 'image'}<ImageIcon size={15} />{:else}<FileIcon size={15} />{/if}</span>
  <span class="text">
    <span class="t-body truncate">{file.fileName}</span>
    <span class="t-caption ink-3 num">
      {file.category} · {bytes(file.byteSize)}{file.pageCount ? ` · ${file.pageCount} page${file.pageCount > 1 ? 's' : ''}` : ''} · {shortDate(file.importedAt)}
    </span>
  </span>
  {#if missing}
    <span class="warn" title="Fichier introuvable (Vault déconnecté ou fichier déplacé)"><TriangleAlert size={14} /></span>
  {/if}
  {#if showsCourse && course}<CourseCode code={course.code} tint={course.tint} />{/if}
  <span class="on-hover"><Menu {items} label="Actions">{#snippet trigger()}<Ellipsis size={14} />{/snippet}</Menu></span>
</div>

<style>
  .file {
    padding: var(--space-xs) var(--space-sm);
    outline: none;
  }
  .file.selected {
    background: var(--surface-raised);
    box-shadow: 0 0 0 0.5px var(--stroke-strong);
  }
  .file:focus-visible {
    box-shadow: 0 0 0 2px rgb(var(--accent-rgb) / 0.5);
  }
  .file.missing .text {
    opacity: 0.5;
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
  .warn {
    color: var(--accent);
    display: grid;
  }
</style>
