<script lang="ts">
  // Rédaction d'un message (nouveau, réponse, transfert, brouillon), envoyé par le webmail URCA.
  // Portage de Features/Mail/MailComposeSheet.swift.
  import { open as openDialog } from '@tauri-apps/plugin-dialog';
  import Paperclip from '@lucide/svelte/icons/paperclip';
  import Send from '@lucide/svelte/icons/send';
  import Save from '@lucide/svelte/icons/save';
  import FileIcon from '@lucide/svelte/icons/file';
  import X from '@lucide/svelte/icons/x';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import { errorMessage, type MailComposeMode, type MailDraft } from '$lib/api';
  import { bytes } from '$lib/dates';
  import { drag } from '$lib/stores/drag.svelte';
  import { mail } from '$lib/stores/mail.svelte';
  import { shortcut } from '$lib/stores/router.svelte';

  let { mode }: { mode: MailComposeMode } = $props();

  let draft = $state<MailDraft | null>(null);
  let loadError: string | null = $state(null);
  let sendError: string | null = $state(null);
  let isSending = $state(false);
  let showsCopies = $state(false);
  let showsQuote = $state(false);
  let uploading: string[] = $state([]);
  let hovering = $state(false);

  const titles: Record<MailComposeMode['kind'], string> = {
    new: 'Nouveau message',
    reply: 'Répondre',
    replyAll: 'Répondre à tous',
    forward: 'Transférer',
    draft: 'Brouillon'
  };

  const canSend = $derived(!!draft && !isSending && uploading.length === 0 && `${draft.to}${draft.cc}${draft.bcc}`.trim().length > 0);

  $effect(() => {
    let cancelled = false;
    mail
      .composeDraft(mode)
      .then((loaded) => {
        if (cancelled) return;
        draft = loaded;
        showsCopies = !!(loaded.cc || loaded.bcc);
        queueMicrotask(() => document.querySelector<HTMLElement>(loaded.to ? '.compose-body' : '.compose-to')?.focus());
      })
      .catch((error) => {
        if (!cancelled) loadError = errorMessage(error);
      });
    return () => {
      cancelled = true;
    };
  });

  // Pendant que la feuille est ouverte, un glisser-déposer de fichiers les joint au message.
  $effect(() => {
    drag.handler = (paths) => attach(paths);
    return () => {
      drag.handler = null;
    };
  });
  $effect(() => {
    hovering = drag.active && !!draft;
  });

  function close() {
    mail.compose = null;
  }

  async function choose() {
    const selected = await openDialog({ multiple: true, directory: false, title: 'Fichiers à joindre' });
    if (selected) attach(Array.isArray(selected) ? selected : [selected]);
  }

  function attach(paths: string[]) {
    const snapshot = draft;
    if (!snapshot) return;
    for (const path of paths) {
      const name = path.split(/[\\/]/).pop() ?? path;
      uploading = [...uploading, name];
      mail
        .attach(path, snapshot)
        .then((attachment) => {
          if (draft) draft.attachments = [...draft.attachments, attachment];
        })
        .catch((error) => (sendError = errorMessage(error)))
        .finally(() => (uploading = uploading.filter((n) => n !== name)));
    }
  }

  async function remove(id: string) {
    if (!draft) return;
    const attachment = draft.attachments.find((a) => a.id === id);
    if (!attachment) return;
    try {
      await mail.removeAttachment(attachment, draft);
      draft.attachments = draft.attachments.filter((a) => a.id !== id);
    } catch (error) {
      sendError = errorMessage(error);
    }
  }

  async function send() {
    if (!draft || !canSend) return;
    isSending = true;
    sendError = null;
    try {
      await mail.send($state.snapshot(draft) as MailDraft);
      close();
    } catch (error) {
      sendError = errorMessage(error);
    } finally {
      isSending = false;
    }
  }

  async function save() {
    if (!draft || isSending || uploading.length) return;
    isSending = true;
    sendError = null;
    try {
      const id = await mail.saveDraft($state.snapshot(draft) as MailDraft);
      if (id && draft) draft.draftSaveId = id;
    } catch (error) {
      sendError = errorMessage(error);
    } finally {
      isSending = false;
    }
  }

  function onkeydown(event: KeyboardEvent) {
    const mod = event.ctrlKey || event.metaKey;
    if (mod && event.key === 'Enter') {
      event.preventDefault();
      void send();
    } else if (mod && event.key.toLowerCase() === 's') {
      event.preventDefault();
      void save();
    }
  }

  // MARK: Suggestions de destinataires (carnet du webmail)

  type FieldName = 'to' | 'cc' | 'bcc';
  let suggestionField: FieldName | null = $state(null);
  let suggestions: string[] = $state([]);
  let highlighted = $state(0);
  let suggestTimer: ReturnType<typeof setTimeout> | null = null;

  const currentToken = (text: string) => (text.split(',').pop() ?? '').trim();

  function suggest(field: FieldName) {
    if (!draft) return;
    const token = currentToken(draft[field]);
    if (suggestTimer) clearTimeout(suggestTimer);
    if (token.length < 2 || token.endsWith('>')) {
      suggestions = [];
      return;
    }
    suggestTimer = setTimeout(async () => {
      const found = await mail.autocomplete(token);
      if (draft && currentToken(draft[field]) === token) {
        suggestionField = field;
        suggestions = found.slice(0, 6);
        highlighted = 0;
      }
    }, 250);
  }

  function pick(field: FieldName, suggestion: string) {
    if (!draft) return;
    const parts = draft[field].split(',').map((p) => p.trim());
    parts.pop();
    parts.push(suggestion);
    draft[field] = parts.filter(Boolean).join(', ') + ', ';
    suggestions = [];
  }

  function fieldKeydown(event: KeyboardEvent, field: FieldName) {
    if (suggestionField !== field || !suggestions.length) return;
    if (event.key === 'ArrowDown') highlighted = Math.min(highlighted + 1, suggestions.length - 1);
    else if (event.key === 'ArrowUp') highlighted = Math.max(highlighted - 1, 0);
    else if (event.key === 'Tab' || event.key === 'Enter') pick(field, suggestions[highlighted]);
    else if (event.key === 'Escape') {
      suggestions = [];
      event.stopPropagation();
    } else return;
    event.preventDefault();
  }

  const quoteText = $derived.by(() => {
    if (!draft?.quote) return '';
    if (!draft.quoteIsHtml) return draft.quote;
    const doc = new DOMParser().parseFromString(draft.quote.replace(/<br\s*\/?>/gi, '\n').replace(/<\/(p|div|li|tr)>/gi, '\n'), 'text/html');
    return (doc.body.textContent ?? '').replace(/\n{3,}/g, '\n\n').trim();
  });
</script>

{#snippet recipient(field: FieldName, placeholder: string, extra: string)}
  {#if draft}
    <div class="recipient">
      <input
        class="plain-input {extra}"
        {placeholder}
        bind:value={draft[field]}
        oninput={() => suggest(field)}
        onkeydown={(e) => fieldKeydown(e, field)}
        onblur={() => setTimeout(() => suggestionField === field && (suggestions = []), 150)}
        autocomplete="off"
        spellcheck="false"
      />
      {#if suggestionField === field && suggestions.length}
        <div class="suggestions floating" role="listbox">
          {#each suggestions as suggestion, index (index)}
            <button role="option" aria-selected={index === highlighted} class:highlighted={index === highlighted} onmouseenter={() => (highlighted = index)} onmousedown={(e) => (e.preventDefault(), pick(field, suggestion))}>
              <span class="truncate">{suggestion}</span>
            </button>
          {/each}
        </div>
      {/if}
    </div>
  {/if}
{/snippet}

<Sheet label={titles[mode.kind]} width={720} onclose={close}>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="compose" {onkeydown}>
    <header>
      <h2 class="t-card-title">{titles[mode.kind]}</h2>
      <span class="spacer"></span>
      {#if sendError}<span class="t-caption accent error">{sendError}</span>{/if}
      <button class="btn ghost small" onclick={close}>Annuler</button>
      <button class="btn secondary small" disabled={!draft || isSending || uploading.length > 0} title="Enregistrer dans Brouillons ({shortcut('S')})" onclick={save}>
        <Save size={13} /> Brouillon
      </button>
      <button class="btn accent small" disabled={!canSend} title="Envoyer ({shortcut('↩')})" onclick={send}>
        {#if isSending}<RefreshCw size={13} class="spin" />{:else}<Send size={13} />{/if} Envoyer
      </button>
    </header>

    {#if draft}
      <div class="form" class:hovering>
        {#if draft.identities.length > 1}
          <div class="field-row">
            <span class="t-caption ink-3 key">De</span>
            <select class="plain-input" bind:value={draft.identityId}>
              {#each draft.identities as identity (identity.id)}<option value={identity.id}>{identity.label}</option>{/each}
            </select>
          </div>
        {/if}
        <div class="field-row">
          <span class="t-caption ink-3 key">À</span>
          {@render recipient('to', 'destinataire@etudiant.univ-reims.fr', 'compose-to')}
          {#if !showsCopies}<button class="btn ghost small" onclick={() => (showsCopies = true)}>Cc / Cci</button>{/if}
        </div>
        {#if showsCopies}
          <div class="field-row"><span class="t-caption ink-3 key">Cc</span>{@render recipient('cc', '', '')}</div>
          <div class="field-row"><span class="t-caption ink-3 key">Cci</span>{@render recipient('bcc', '', '')}</div>
        {/if}
        <div class="field-row">
          <span class="t-caption ink-3 key">Objet</span>
          <input class="plain-input t-body-em" bind:value={draft.subject} />
        </div>

        <textarea class="compose-body t-body" bind:value={draft.body} aria-label="Message"></textarea>

        {#if quoteText}
          <div class="quote">
            <button class="btn ghost small" onclick={() => (showsQuote = !showsQuote)}>
              {#if showsQuote}<ChevronDown size={13} /> Masquer le message d'origine{:else}<ChevronRight size={13} /> Message d'origine (joint à la suite){/if}
            </button>
            {#if showsQuote}<pre class="scroll t-body ink-2 selectable">{quoteText}</pre>{/if}
          </div>
        {/if}

        <div class="attachments">
          <button class="icon-btn" title="Joindre des fichiers (ou glisse-les ici)" aria-label="Joindre des fichiers" onclick={choose}><Paperclip size={15} /></button>
          <div class="pills">
            {#each draft.attachments as attachment (attachment.id)}
              <span class="pill">
                <FileIcon size={12} class="ink-2" />
                <span class="t-caption truncate">{attachment.name}</span>
                {#if attachment.sizeText}<span class="t-caption ink-3 num">{attachment.sizeText}</span>{/if}
                <button class="icon-btn small remove" title="Retirer" aria-label="Retirer {attachment.name}" onclick={() => remove(attachment.id)}><X size={11} /></button>
              </span>
            {/each}
            {#each uploading as name (name)}
              <span class="pill"><RefreshCw size={12} class="spin ink-3" /><span class="t-caption truncate">{name}</span><span class="t-caption ink-3">Envoi…</span></span>
            {/each}
          </div>
          {#if !draft.attachments.length && !uploading.length}
            <span class="t-caption ink-3 num">Aucune pièce jointe · {bytes(draft.maxFileSize)} max.</span>
          {/if}
        </div>

        {#if hovering}
          <div class="drop"><Paperclip size={16} /> Déposer pour joindre</div>
        {/if}
      </div>
    {:else if loadError}
      <div class="state"><p class="t-body-em">Rédaction impossible</p><p class="t-body ink-2">{loadError}</p></div>
    {:else}
      <div class="state"><RefreshCw size={16} class="spin ink-3" /></div>
    {/if}
  </div>
</Sheet>

<style>
  .compose {
    display: flex;
    flex-direction: column;
    height: min(640px, calc(100vh - 48px));
  }
  header {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    height: 52px;
    flex-shrink: 0;
    padding: 0 var(--space-lg);
    border-bottom: 0.5px solid var(--hairline);
  }
  h2,
  p {
    margin: 0;
  }
  .spacer {
    flex: 1;
  }
  .error {
    max-width: 280px;
    text-align: right;
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .form {
    position: relative;
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
  .field-row {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    min-height: 40px;
    padding: 0 var(--space-lg);
    border-bottom: 0.5px solid var(--hairline);
  }
  .key {
    width: 40px;
    flex-shrink: 0;
  }
  .recipient {
    position: relative;
    flex: 1;
    min-width: 0;
    display: flex;
  }
  .plain-input {
    flex: 1;
    min-width: 0;
    height: 32px;
    border: none;
    background: none;
    outline: none;
    font: inherit;
    font-size: 13px;
    color: var(--ink);
  }
  .suggestions {
    position: absolute;
    top: 36px;
    left: -8px;
    z-index: 5;
    width: 360px;
    padding: 4px;
    border-radius: 12px;
    border: 0.5px solid var(--hairline);
    display: flex;
    flex-direction: column;
  }
  .suggestions button {
    height: 28px;
    padding: 0 8px;
    border: none;
    border-radius: 6px;
    background: none;
    text-align: left;
    font-size: 13px;
    display: flex;
    align-items: center;
  }
  .suggestions button.highlighted {
    background: var(--hover-fill);
  }
  .compose-body {
    flex: 1;
    min-height: 120px;
    resize: none;
    border: none;
    outline: none;
    background: none;
    color: var(--ink);
    padding: var(--space-sm) var(--space-lg);
    font: inherit;
    font-size: 13px;
    line-height: 1.5;
  }
  .quote {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: var(--space-xs);
    padding: 0 var(--space-lg) var(--space-xs);
  }
  .quote pre {
    align-self: stretch;
    max-height: 160px;
    margin: 0;
    padding: var(--space-sm);
    border-radius: var(--radius-field);
    background: var(--surface-sunken);
    white-space: pre-wrap;
    font-family: var(--font-ui);
  }
  .attachments {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    height: 48px;
    flex-shrink: 0;
    padding: 0 var(--space-lg);
    border-top: 0.5px solid var(--hairline);
  }
  .pills {
    display: flex;
    gap: var(--space-xs);
    overflow-x: auto;
    min-width: 0;
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: var(--space-xs);
    flex-shrink: 0;
    max-width: 240px;
    height: 28px;
    padding: 0 4px 0 var(--space-sm);
    border-radius: 999px;
    background: var(--surface-sunken);
  }
  .pill .remove {
    opacity: 0;
    transition: opacity var(--spring-micro);
  }
  .pill:hover .remove,
  .pill .remove:focus-visible {
    opacity: 1;
  }
  .drop {
    position: absolute;
    inset: var(--space-xs);
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--space-xs);
    border: 2px dashed var(--accent);
    border-radius: var(--radius-card);
    background: color-mix(in srgb, var(--accent-soft) 40%, transparent);
    color: var(--accent);
    font-weight: 500;
    pointer-events: none;
  }
  .state {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--space-xs);
    padding: var(--space-xl);
    text-align: center;
  }
</style>
