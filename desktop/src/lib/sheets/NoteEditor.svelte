<script lang="ts">
  // Lecture / édition d'une note du Vault. Ctrl/⌘+E bascule, Ctrl/⌘+S enregistre.
  import { convertFileSrc } from '@tauri-apps/api/core';
  import { openUrl } from '@tauri-apps/plugin-opener';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import X from '@lucide/svelte/icons/x';
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import { renderMarkdown, toggleTask } from '$lib/markdown';
  import { relativeTime } from '$lib/dates';
  import { errorMessage } from '$lib/api';
  import { db } from '$lib/stores/db.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';
  import { vault } from '$lib/stores/vault.svelte';
  import { confirmAction } from '$lib/confirm';

  let { path, startEditing = false }: { path: string; startEditing?: boolean } = $props();

  type Mode = 'Lecture' | 'Édition';
  // svelte-ignore state_referenced_locally
  let mode: Mode = $state(startEditing ? 'Édition' : 'Lecture');
  let text = $state('');
  let saved = $state('');
  let loading = $state(true);
  let error: string | null = $state(null);
  let saving = $state(false);
  let lastSaved: number | null = $state(null);
  let editor: HTMLTextAreaElement | undefined = $state();

  const note = $derived(vault.note(path));
  const title = $derived(note?.title ?? path.split('/').pop()?.replace(/\.md$/, '') ?? path);
  const dirty = $derived(text !== saved);
  // La feuille est recréée à chaque note ({#key}) : le chemin initial suffit.
  // svelte-ignore state_referenced_locally
  const folder = path.includes('/') ? path.slice(0, path.lastIndexOf('/')) : '';

  function imageSrc(relative: string): string | null {
    const root = db.settings.vaultPath;
    if (!root) return null;
    const separator = root.includes('\\') ? '\\' : '/';
    return convertFileSrc(`${root.replace(/[\\/]+$/, '')}${separator}${relative.split('/').join(separator)}`);
  }

  const html = $derived(
    mode === 'Lecture' && !loading
      ? renderMarkdown(text, {
          imageSrc,
          noteFolder: folder,
          attachmentsFolder: db.settings.attachmentsFolder,
          exists: (target) => vault.resolve(target) !== null
        })
      : ''
  );

  $effect(() => {
    vault
      .read(path)
      .then((content) => {
        text = content;
        saved = content;
      })
      .catch((e) => (error = errorMessage(e)))
      .finally(() => {
        loading = false;
        if (mode === 'Édition') queueMicrotask(() => editor?.focus());
      });
  });

  async function save() {
    if (!dirty || saving) return;
    saving = true;
    try {
      const content = text;
      await vault.write(path, content);
      saved = content;
      lastSaved = Date.now();
      error = null;
      void vault.reindex(new Set([path]));
    } catch (e) {
      error = `Enregistrement impossible : ${errorMessage(e)}`;
    } finally {
      saving = false;
    }
  }

  async function close() {
    if (dirty) {
      const discard = await confirmAction('Des modifications ne sont pas enregistrées.', 'Fermer sans enregistrer', 'Enregistre avec ' + shortcut('S') + ' pour les garder.');
      if (!discard) return;
    }
    router.noteEditor = null;
  }

  function onclick(event: MouseEvent) {
    const target = event.target as HTMLElement;
    const checkbox = target.closest<HTMLInputElement>('input[data-task]');
    if (checkbox) {
      event.preventDefault();
      text = toggleTask(text, Number(checkbox.dataset.task));
      void save();
      return;
    }
    const wikilink = target.closest<HTMLElement>('[data-wikilink]');
    if (wikilink) {
      event.preventDefault();
      const resolved = vault.resolve(wikilink.dataset.wikilink!);
      if (resolved) router.openNote(resolved.path);
      else router.announce(`Note « ${wikilink.dataset.wikilink} » introuvable dans le Vault.`);
      return;
    }
    const anchor = target.closest<HTMLAnchorElement>('a[data-external]');
    if (anchor) {
      event.preventDefault();
      const href = anchor.getAttribute('href') ?? '';
      if (/^(https?:|mailto:|obsidian:)/i.test(href)) void openUrl(href);
    }
  }

  /** Images incorporées : essaie les autres emplacements possibles (dossier des pièces jointes, dossier de la note). */
  function onerror(event: Event) {
    const img = event.target as HTMLImageElement;
    if (img.tagName !== 'IMG' || !img.dataset.fallbacks) return;
    const [next, ...rest] = img.dataset.fallbacks.split('|');
    img.dataset.fallbacks = rest.join('|');
    if (next) img.src = next;
  }

  function onkeydown(event: KeyboardEvent) {
    if (!(event.ctrlKey || event.metaKey)) return;
    const key = event.key.toLowerCase();
    if (key === 's') {
      event.preventDefault();
      void save();
    } else if (key === 'e') {
      event.preventDefault();
      mode = mode === 'Lecture' ? 'Édition' : 'Lecture';
      if (mode === 'Édition') queueMicrotask(() => editor?.focus());
    }
  }

  /** Tabulation dans l'éditeur : indentation (deux espaces), comme dans Obsidian. */
  function editorKeydown(event: KeyboardEvent) {
    if (event.key !== 'Tab' || !editor) return;
    event.preventDefault();
    event.stopPropagation();
    const { selectionStart: start, selectionEnd: end } = editor;
    text = text.slice(0, start) + '  ' + text.slice(end);
    queueMicrotask(() => editor?.setSelectionRange(start + 2, start + 2));
  }
</script>

<svelte:window {onkeydown} />

<Sheet label={title} width={880} onclose={close}>
  <div class="sheet-head">
    <div class="heading">
      <h2 class="t-title truncate">{title}</h2>
      <span class="t-caption ink-3 truncate">
        {path}{#if note} · modifiée {relativeTime(note.modified)}{/if}{#if lastSaved} · enregistrée{/if}{#if dirty} · modifications non enregistrées{/if}
      </span>
    </div>
    <PillPicker options={['Lecture', 'Édition'] as Mode[]} bind:value={mode} small />
    <button class="icon-btn" title="Ouvrir dans Obsidian" aria-label="Ouvrir dans Obsidian" onclick={() => vault.openInObsidian(path)}><ExternalLink size={15} /></button>
    <button class="icon-btn" title="Fermer (Échap)" aria-label="Fermer" onclick={close}><X size={15} /></button>
  </div>
  {#if error}<p class="error t-caption">{error}</p>{/if}
  <div class="content">
    {#if loading}
      <p class="t-body ink-3 pad">Lecture de la note…</p>
    {:else if mode === 'Lecture'}
      <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
      <article class="markdown selectable" {onclick} onerrorcapture={onerror}>
        {@html html}
      </article>
    {:else}
      <textarea bind:this={editor} class="source" bind:value={text} spellcheck="true" onkeydown={editorKeydown} aria-label="Contenu Markdown"></textarea>
    {/if}
  </div>
  <div class="sheet-foot">
    <span class="t-caption ink-3">{shortcut('E')} : lecture / édition · {shortcut('S')} : enregistrer</span>
    <span class="spacer"></span>
    <button class="btn primary small" disabled={!dirty || saving} onclick={save}>{saving ? 'Enregistrement…' : 'Enregistrer'}</button>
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
  .error {
    margin: 0 var(--space-xl) var(--space-xs);
    color: var(--accent);
  }
  .content {
    height: min(70vh, 720px);
    display: flex;
    flex-direction: column;
    border-top: 0.5px solid var(--hairline);
  }
  .pad {
    padding: var(--space-xl);
  }
  .markdown {
    flex: 1;
    overflow: auto;
    padding: var(--space-lg) var(--space-xxl) var(--space-xxl);
    font-size: 14px;
    line-height: 1.65;
    color: var(--ink);
  }
  .source {
    flex: 1;
    border: none;
    outline: none;
    resize: none;
    padding: var(--space-lg) var(--space-xxl);
    background: var(--surface);
    color: var(--ink);
    font-family: var(--font-mono);
    font-size: 13px;
    line-height: 1.6;
    tab-size: 2;
  }
  .markdown :global(h1),
  .markdown :global(h2),
  .markdown :global(h3),
  .markdown :global(h4) {
    line-height: 1.3;
    margin: 1.4em 0 0.5em;
  }
  .markdown :global(h1) {
    font-size: 24px;
  }
  .markdown :global(h2) {
    font-size: 19px;
  }
  .markdown :global(h3) {
    font-size: 16px;
  }
  .markdown :global(> :first-child) {
    margin-top: 0;
  }
  .markdown :global(p),
  .markdown :global(ul),
  .markdown :global(ol),
  .markdown :global(blockquote),
  .markdown :global(table) {
    margin: 0 0 0.9em;
  }
  .markdown :global(ul),
  .markdown :global(ol) {
    padding-left: 1.4em;
  }
  .markdown :global(li:has(> input[type='checkbox'])) {
    list-style: none;
    margin-left: -1.3em;
  }
  .markdown :global(input[type='checkbox']) {
    accent-color: var(--accent);
    margin-right: 6px;
    cursor: pointer;
  }
  .markdown :global(a) {
    color: var(--accent);
    text-decoration: none;
    cursor: pointer;
  }
  .markdown :global(a:hover) {
    text-decoration: underline;
  }
  .markdown :global(a.wikilink.missing) {
    opacity: 0.6;
    text-decoration: underline dotted;
  }
  .markdown :global(.tag) {
    font-size: 12px;
    padding: 1px 6px;
    border-radius: var(--radius-badge);
    background: var(--accent-soft);
    color: var(--accent);
  }
  .markdown :global(blockquote) {
    padding: 4px 0 4px var(--space-md);
    border-left: 3px solid var(--stroke-strong);
    color: var(--ink-secondary);
  }
  .markdown :global(code) {
    font-family: var(--font-mono);
    font-size: 0.88em;
    padding: 1px 4px;
    border-radius: 4px;
    background: var(--hover-fill);
  }
  .markdown :global(pre.code) {
    position: relative;
    margin: 0 0 1em;
    padding: var(--space-md);
    border-radius: var(--radius-row);
    background: var(--surface-sunken);
    border: 0.5px solid var(--hairline);
    overflow: auto;
  }
  .markdown :global(pre.code code) {
    padding: 0;
    background: none;
    font-size: 12.5px;
    line-height: 1.55;
  }
  .markdown :global(.code-lang) {
    position: absolute;
    top: 6px;
    right: 10px;
    font-family: var(--font-mono);
    font-size: 11px;
    color: var(--ink-tertiary);
  }
  .markdown :global(.math-block) {
    overflow-x: auto;
    margin: 0 0 1em;
  }
  .markdown :global(img) {
    max-width: 100%;
    border-radius: var(--radius-row);
  }
  .markdown :global(table) {
    border-collapse: collapse;
    font-variant-numeric: tabular-nums;
  }
  .markdown :global(th),
  .markdown :global(td) {
    padding: 6px 12px;
    border: 0.5px solid var(--stroke-strong);
  }
  .markdown :global(th) {
    background: var(--hover-fill);
    text-align: left;
  }
  .markdown :global(hr) {
    border: none;
    border-top: 0.5px solid var(--stroke-strong);
    margin: 1.5em 0;
  }
</style>
