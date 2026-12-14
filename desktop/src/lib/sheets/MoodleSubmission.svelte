<script lang="ts">
  // Dépôt sur Moodle en trois temps : choix des fichiers → récapitulatif vérifié → résultat.
  // Rien n'est envoyé avant la confirmation explicite du récapitulatif.
  import { open as openDialog } from '@tauri-apps/plugin-dialog';
  import { openUrl } from '@tauri-apps/plugin-opener';
  import FileIcon from '@lucide/svelte/icons/file';
  import X from '@lucide/svelte/icons/x';
  import CircleCheck from '@lucide/svelte/icons/circle-check';
  import TriangleAlert from '@lucide/svelte/icons/triangle-alert';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import { bytes } from '$lib/dates';
  import { errorMessage, type SubmissionPlan, type SubmissionResult } from '$lib/api';
  import { drag } from '$lib/stores/drag.svelte';
  import { moodle } from '$lib/stores/moodle.svelte';
  import { router } from '$lib/stores/router.svelte';

  let { link, title }: { link: string; title: string } = $props();

  type Mode = { id: 'add' | 'replace'; name: string };
  const modes: Mode[] = [
    { id: 'add', name: 'Ajouter' },
    { id: 'replace', name: 'Remplacer tout' }
  ];
  let mode: Mode = $state(modes[0]);
  let paths: string[] = $state([]);
  let plan: SubmissionPlan | null = $state(null);
  let result: SubmissionResult | null = $state(null);
  let busy = $state(false);
  let error: string | null = $state(null);
  let accept = $state(false);
  let hovering = $state(false);

  const name = (path: string) => path.split(/[\\/]/).pop() ?? path;
  const close = () => {
    if (!busy) router.moodleSubmission = null;
  };

  function add(list: string[]) {
    const next = [...paths];
    for (const path of list) if (!next.includes(path)) next.push(path);
    paths = next;
    error = null;
  }

  // Pendant que la feuille est ouverte, un glisser-déposer alimente la liste au lieu d'importer dans une UE.
  $effect(() => {
    drag.handler = (dropped) => {
      if (!plan && !result) add(dropped);
    };
    return () => {
      drag.handler = null;
    };
  });
  $effect(() => {
    hovering = drag.active && !plan && !result;
  });

  async function choose() {
    const selected = await openDialog({ multiple: true, directory: false, title: 'Fichiers à déposer' });
    if (selected) add(Array.isArray(selected) ? selected : [selected]);
  }

  async function review() {
    busy = true;
    error = null;
    try {
      plan = await moodle.prepareSubmission(link, paths, mode.id);
      accept = false;
    } catch (e) {
      error = errorMessage(e);
    } finally {
      busy = false;
    }
  }

  async function send() {
    if (!plan) return;
    busy = true;
    error = null;
    try {
      result = await moodle.submit(plan, accept);
    } catch (e) {
      error = errorMessage(e);
    } finally {
      busy = false;
    }
  }
</script>

<Sheet label="Déposer sur Moodle" width={600} onclose={close}>
  <div class="sheet-head">
    <div class="heading">
      <h2 class="t-title">Déposer sur Moodle</h2>
      <span class="t-caption ink-3 truncate">{title}</span>
    </div>
    <button class="btn ghost small" onclick={() => openUrl(plan?.pageUrl ?? link)}><ExternalLink size={13} /> Page du devoir</button>
  </div>

  <div class="sheet-body">
    {#if result}
      <div class="result" class:draft={result.isDraft}>
        <span class="result-icon">{#if result.isDraft}<TriangleAlert size={22} />{:else}<CircleCheck size={22} />{/if}</span>
        <div>
          <p class="t-title">{result.isDraft ? 'Enregistré en brouillon seulement' : 'Dépôt confirmé sur Moodle'}</p>
          <p class="t-body ink-2">
            {result.isDraft
              ? 'Ce devoir exige une validation finale, souvent irréversible, à faire toi-même dans le navigateur.'
              : 'Les fichiers apparaissent bien sur la page du devoir.'}
          </p>
        </div>
      </div>
      {#if result.status.length}
        <dl class="status">
          {#each result.status as [label, value] (label)}<dt class="t-caption ink-3">{label}</dt><dd class="t-body">{value}</dd>{/each}
        </dl>
      {/if}
    {:else if plan}
      <p class="t-body-em">Rien n'a encore été envoyé. Vérifie ce récapitulatif avant de confirmer.</p>
      {#if plan.dates.length}
        <div class="block">{#each plan.dates as line (line)}<p class="t-caption ink-2">{line}</p>{/each}</div>
      {/if}
      {#if plan.status.length}
        <dl class="status">
          {#each plan.status as [label, value] (label)}<dt class="t-caption ink-3">{label}</dt><dd class="t-body">{value}</dd>{/each}
        </dl>
      {/if}
      <section class="block">
        <p class="label">Fichiers à envoyer</p>
        {#each plan.files as file (file.path)}
          <div class="file"><FileIcon size={14} /><span class="t-body truncate">{file.name}</span><span class="t-caption ink-3 num">{bytes(file.size)}</span></div>
        {/each}
      </section>
      {#if plan.existing.length}
        <section class="block">
          <p class="label">Déjà déposés</p>
          {#each plan.existing as file (file.filepath + file.filename)}
            <div class="file" class:struck={plan.mode === 'replace'}>
              <FileIcon size={14} /><span class="t-body truncate">{file.filename}</span><span class="t-caption ink-3 num">{bytes(file.size)}</span>
            </div>
          {/each}
          <p class="t-caption" class:accent={plan.mode === 'replace'} class:ink-3={plan.mode !== 'replace'}>
            {plan.mode === 'replace' ? 'Ils seront SUPPRIMÉS et remplacés.' : 'Ils seront conservés.'}
          </p>
        </section>
      {/if}
      {#if plan.notice}<p class="t-caption ink-2">{plan.notice}</p>{/if}
      {#if plan.statement}
        <label class="statement">
          <input type="checkbox" bind:checked={accept} />
          <span class="t-caption ink-2">{plan.statement}</span>
        </label>
      {/if}
    {:else}
      <div class="drop" class:active={hovering}>
        <p class="t-body-em">Glisse tes fichiers ici</p>
        <p class="t-caption ink-3">Un dossier doit d'abord être compressé en ZIP.</p>
        <button class="btn secondary small" onclick={choose}>Choisir des fichiers…</button>
      </div>
      {#if paths.length}
        <section class="block">
          {#each paths as path (path)}
            <div class="file">
              <FileIcon size={14} /><span class="t-body truncate" title={path}>{name(path)}</span>
              <button class="icon-btn small" title="Retirer" aria-label="Retirer {name(path)}" onclick={() => (paths = paths.filter((p) => p !== path))}><X size={13} /></button>
            </div>
          {/each}
        </section>
      {/if}
      <section class="block">
        <p class="label">Fichiers déjà déposés sur Moodle</p>
        <PillPicker options={modes} bind:value={mode} label={(m) => m.name} small />
        <p class="t-caption" class:accent={mode.id === 'replace'} class:ink-3={mode.id === 'add'}>
          {mode.id === 'add' ? 'Les fichiers déjà déposés sont conservés.' : 'Tous les fichiers déjà déposés seront supprimés et remplacés.'}
        </p>
      </section>
    {/if}
    {#if error}<p class="t-body accent" role="alert">{error}</p>{/if}
  </div>

  <div class="sheet-foot">
    {#if busy}<span class="t-caption ink-3">{plan ? 'Envoi et vérification…' : 'Vérification sur Moodle…'}</span>{/if}
    <span class="spacer"></span>
    {#if result}
      <button class="btn secondary" onclick={() => openUrl(result!.pageUrl)}>Ouvrir le devoir</button>
      <button class="btn primary" onclick={close}>Terminé</button>
    {:else if plan}
      <button class="btn secondary" disabled={busy} onclick={() => (plan = null)}>Modifier</button>
      <button class="btn accent" disabled={busy || (!!plan.statement && !accept)} onclick={send}>
        Déposer {plan.files.length} fichier{plan.files.length > 1 ? 's' : ''}
      </button>
    {:else}
      <button class="btn secondary" disabled={busy} onclick={close}>Annuler</button>
      <button class="btn primary" disabled={busy || paths.length === 0} onclick={review}>Vérifier avant envoi</button>
    {/if}
  </div>
</Sheet>

<style>
  .heading {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  p,
  dl,
  dd {
    margin: 0;
  }
  .drop {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--space-xs);
    padding: var(--space-xl);
    border: 1.5px dashed var(--stroke-strong);
    border-radius: var(--radius-card);
    transition: border-color var(--spring-micro), background-color var(--spring-micro);
  }
  .drop.active {
    border-color: var(--accent);
    background: var(--accent-soft);
  }
  .block {
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
  }
  .file {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    min-height: 28px;
    color: var(--ink-tertiary);
  }
  .file .t-body {
    flex: 1;
    color: var(--ink);
  }
  .file.struck .t-body {
    text-decoration: line-through;
    text-decoration-color: var(--accent);
  }
  .status {
    display: grid;
    grid-template-columns: max-content 1fr;
    gap: 4px var(--space-md);
    padding: var(--space-sm) var(--space-md);
    border-radius: var(--radius-row);
    background: var(--surface-sunken);
  }
  .statement {
    display: flex;
    gap: var(--space-xs);
    align-items: flex-start;
    cursor: pointer;
  }
  .statement input {
    margin-top: 2px;
    accent-color: var(--accent);
  }
  .result {
    display: flex;
    gap: var(--space-md);
    align-items: flex-start;
    color: var(--success);
  }
  .result.draft {
    color: var(--accent);
  }
  .result .t-title {
    color: var(--ink);
  }
</style>
