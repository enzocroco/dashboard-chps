<script lang="ts">
  // Fichiers d'une UE : liste, aperçu (Espace), ouverture (double-clic), glisser-déposer.
  import Upload from '@lucide/svelte/icons/upload';
  import Card from '../ui/Card.svelte';
  import FileRow from '../FileRow.svelte';
  import { bytes } from '$lib/dates';
  import type { Course } from '$lib/model';
  import { db } from '$lib/stores/db.svelte';
  import { drag } from '$lib/stores/drag.svelte';
  import { library } from '$lib/stores/library.svelte';

  let { course }: { course: Course } = $props();
  const files = $derived(db.files.filter((f) => f.courseId === course.id).sort((a, b) => b.importedAt - a.importedAt));
  const total = $derived(files.reduce((s, f) => s + f.byteSize, 0));
  let selected: string | null = $state(null);
</script>

<Card title="Fichiers" subtitle={files.length ? `${files.length} fichier${files.length > 1 ? 's' : ''} · ${bytes(total)}` : 'PDF et images'}>
  {#snippet accessory()}
    <button class="btn secondary small" onclick={() => library.chooseAndImport(course)}><Upload size={13} /> Importer…</button>
  {/snippet}
  {#if files.length === 0}
    <div class="drop" class:active={drag.courseId === course.id}>
      <p class="t-body-em">{drag.courseId === course.id ? `Déposer dans ${course.code}` : 'Dépose ici des PDF ou des images'}</p>
      <p class="t-caption ink-3">Cours, sujets de TP, articles, schémas… rangés dans le dossier de l'UE.</p>
    </div>
  {:else}
    <div class="list" role="listbox" aria-label="Fichiers de {course.code}">
      {#each files as file (file.id)}
        <FileRow {file} selected={selected === file.id} onselect={() => (selected = file.id)} />
      {/each}
    </div>
    <p class="t-caption ink-3">Espace : aperçu rapide · double-clic : ouvrir · glisser-déposer pour ajouter</p>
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
    max-height: 360px;
    overflow: auto;
  }
  .drop {
    display: flex;
    flex-direction: column;
    gap: 4px;
    align-items: center;
    text-align: center;
    padding: var(--space-xl);
    border-radius: var(--radius-row);
    border: 1.5px dashed var(--stroke-strong);
    transition: border-color var(--spring-micro), background-color var(--spring-micro);
  }
  .drop.active {
    border-color: var(--tint, var(--accent));
    background: var(--accent-soft);
  }
</style>
