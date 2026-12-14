<script module lang="ts">
  const mac = typeof navigator !== 'undefined' && /Mac/i.test(navigator.platform);
  const isMacLabel = () => (mac ? '⌥⌘N' : 'Ctrl+Alt+N');
  const isMacDelete = () => (mac ? '⌘⌫' : 'Suppr');
</script>

<script lang="ts">
  // Section Mails (Ctrl+7) : webmail étudiant URCA en trois colonnes (dossiers, messages, lecture).
  // Portage de Features/Mail/MailView.swift.
  import { openUrl } from '@tauri-apps/plugin-opener';
  import Inbox from '@lucide/svelte/icons/inbox';
  import FileText from '@lucide/svelte/icons/file-text';
  import Send from '@lucide/svelte/icons/send';
  import Ban from '@lucide/svelte/icons/ban';
  import Trash from '@lucide/svelte/icons/trash-2';
  import Archive from '@lucide/svelte/icons/archive';
  import FolderIcon from '@lucide/svelte/icons/folder';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import SquarePen from '@lucide/svelte/icons/square-pen';
  import Search from '@lucide/svelte/icons/search';
  import X from '@lucide/svelte/icons/x';
  import Paperclip from '@lucide/svelte/icons/paperclip';
  import Flag from '@lucide/svelte/icons/flag';
  import FlagOff from '@lucide/svelte/icons/flag-off';
  import Mail from '@lucide/svelte/icons/mail';
  import MailOpen from '@lucide/svelte/icons/mail-open';
  import Reply from '@lucide/svelte/icons/reply';
  import ReplyAll from '@lucide/svelte/icons/reply-all';
  import Forward from '@lucide/svelte/icons/forward';
  import Pencil from '@lucide/svelte/icons/pencil';
  import FolderInput from '@lucide/svelte/icons/folder-input';
  import Download from '@lucide/svelte/icons/download';
  import ImageOff from '@lucide/svelte/icons/image-off';
  import FileIcon from '@lucide/svelte/icons/file';
  import FileArchive from '@lucide/svelte/icons/file-archive';
  import FileCode from '@lucide/svelte/icons/file-code';
  import ImageIcon from '@lucide/svelte/icons/image';
  import MailWarning from '@lucide/svelte/icons/mail-warning';
  import Menu, { type MenuItem } from '$lib/components/ui/Menu.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import ProgressBar from '$lib/components/ui/ProgressBar.svelte';
  import MoodleLogin from '$lib/components/moodle/MoodleLogin.svelte';
  import MailBody from '$lib/components/mail/MailBody.svelte';
  import type { MailAddress, MailFolder, MailMessage, MailSummary } from '$lib/api';
  import { displayAddress, formattedAddress, mail, peopleText, summaryId } from '$lib/stores/mail.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  const folderIcons: Record<MailFolder['role'], typeof Inbox> = {
    inbox: Inbox,
    drafts: FileText,
    sent: Send,
    junk: Ban,
    trash: Trash,
    archive: Archive,
    other: FolderIcon
  };

  let query = $state('');
  let list: HTMLDivElement | undefined = $state();
  const summary = $derived(mail.selectedSummary);
  const message = $derived(
    summary && mail.openMessage && mail.openMessage.uid === summary.uid && mail.openMessage.mailbox === summary.mailbox ? mail.openMessage : null
  );

  // Le champ de recherche se vide quand on change de dossier.
  $effect(() => {
    void mail.mailbox;
    query = '';
  });

  function actions(item: MailSummary): MenuItem[] {
    const items: MenuItem[] = [];
    const mode = { uid: item.uid, mailbox: item.mailbox };
    if (item.mailbox === mail.roleId('drafts')) items.push({ label: 'Modifier le brouillon', action: () => mail.openCompose({ kind: 'draft', ...mode }) }, { separator: true });
    items.push(
      { label: 'Répondre', action: () => mail.openCompose({ kind: 'reply', ...mode }) },
      { label: 'Répondre à tous', action: () => mail.openCompose({ kind: 'replyAll', ...mode }) },
      { label: 'Transférer', action: () => mail.openCompose({ kind: 'forward', ...mode }) },
      { separator: true },
      { label: item.isSeen ? 'Marquer comme non lu' : 'Marquer comme lu', action: () => mail.toggleSeen(item) },
      { label: item.isFlagged ? 'Retirer le drapeau' : 'Signaler', action: () => mail.toggleFlag(item) }
    );
    const junk = mail.roleId('junk');
    if (junk && item.mailbox !== junk) items.push({ label: 'Indésirable', action: () => mail.move(item, junk) });
    items.push({ separator: true }, { header: 'Déplacer vers' });
    for (const folder of mail.folders.filter((f) => f.id !== item.mailbox)) items.push({ label: folder.name, action: () => mail.move(item, folder.id) });
    items.push({ separator: true }, { label: 'Supprimer', danger: true, action: () => mail.delete(item) });
    return items;
  }

  function step(delta: number) {
    const ids = mail.messages.map(summaryId);
    if (!ids.length) return;
    const current = mail.selectedId ? ids.indexOf(mail.selectedId) : -1;
    const start = current < 0 ? (delta > 0 ? -1 : ids.length) : current;
    const next = Math.min(Math.max(start + delta, 0), ids.length - 1);
    mail.select(ids[next]);
    list?.querySelector(`[data-id="${CSS.escape(ids[next])}"]`)?.scrollIntoView({ block: 'nearest' });
  }

  function onscroll() {
    if (list && list.scrollTop + list.clientHeight > list.scrollHeight - 160) void mail.loadMore();
  }

  function onkeydown(event: KeyboardEvent) {
    if (router.hasSheet || router.paletteOpen || router.section !== 'mail' || !mail.isConnected) return;
    const typing = (event.target as HTMLElement | null)?.closest('input, textarea, select, [contenteditable]');
    const mod = event.ctrlKey || event.metaKey;
    const key = event.key.toLowerCase();
    if (mod && event.altKey && key === 'n') {
      event.preventDefault();
      mail.openCompose({ kind: 'new' });
      return;
    }
    if (!typing && !mod && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) {
      event.preventDefault();
      step(event.key === 'ArrowDown' ? 1 : -1);
      return;
    }
    const current = mail.selectedSummary;
    if (!current) return;
    const mode = { uid: current.uid, mailbox: current.mailbox };
    if (mod && !event.shiftKey && key === 'r') mail.openCompose({ kind: 'reply', ...mode });
    else if (mod && event.shiftKey && key === 'r') mail.openCompose({ kind: 'replyAll', ...mode });
    else if (mod && event.shiftKey && key === 'f') mail.openCompose({ kind: 'forward', ...mode });
    else if (mod && event.shiftKey && key === 'u') void mail.toggleSeen(current);
    else if (mod && event.shiftKey && key === 'l') void mail.toggleFlag(current);
    else if ((mod && event.key === 'Backspace') || (!typing && event.key === 'Delete')) void mail.delete(current);
    else return;
    event.preventDefault();
  }

  function attachmentIcon(name: string) {
    const ext = name.split('.').pop()?.toLowerCase() ?? '';
    if (['png', 'jpg', 'jpeg', 'gif', 'heic', 'webp'].includes(ext)) return ImageIcon;
    if (['zip', 'tar', 'gz', '7z'].includes(ext)) return FileArchive;
    if (['c', 'cpp', 'h', 'cu', 'py', 'f90', 'sh', 'txt', 'md'].includes(ext)) return FileCode;
    return ext === 'pdf' ? FileText : FileIcon;
  }

  const joined = (addresses: MailAddress[]) => addresses.map(displayAddress).join(', ');
  const fullList = (addresses: MailAddress[]) => addresses.map(formattedAddress).join(', ');
</script>

<svelte:window {onkeydown} />

{#if mail.status.kind === 'connected'}
  <div class="mail">
    <!-- Dossiers -->
    <aside class="folders">
      <div class="head">
        <h1 class="t-page-title">Mails</h1>
        <button class="icon-btn" title="Relever le courrier" aria-label="Relever le courrier" onclick={() => mail.reload()}>
          <RefreshCw size={15} class={mail.isLoadingList ? 'spin' : ''} />
        </button>
      </div>
      <button class="btn accent compose" onclick={() => mail.openCompose({ kind: 'new' })} title="Nouveau message ({isMacLabel()})">
        <SquarePen size={14} /> Nouveau message
      </button>
      <ul class="scroll folder-list">
        {#each mail.folders as folder (folder.id)}
          {@const Icon = folderIcons[folder.role]}
          {@const selected = mail.mailbox === folder.id && !mail.searchText}
          {@const unread = mail.unread[folder.id] ?? 0}
          <li>
            <button class="row folder" class:selected onclick={() => mail.selectMailbox(folder.id)} style:padding-left="{8 + folder.depth * 12}px">
              <span class="icon" class:accent={selected}><Icon size={15} strokeWidth={1.75} /></span>
              <span class="grow truncate" class:t-body-em={selected}>{folder.name}</span>
              {#if unread > 0 && folder.role !== 'trash' && (folder.role !== 'junk' || selected)}
                <span class="badge num" class:accent={folder.role === 'inbox'}>{unread}</span>
              {/if}
            </button>
          </li>
        {/each}
      </ul>
      {#if mail.quotaPercent !== null}
        <div class="quota" title={mail.quotaText ?? ''}>
          <div class="quota-head">
            <span class="label">Espace utilisé</span>
            <span class="t-caption num" class:accent={mail.quotaPercent >= 90} class:ink-3={mail.quotaPercent < 90}>{mail.quotaPercent} %</span>
          </div>
          <ProgressBar progress={mail.quotaPercent / 100} tint={mail.quotaPercent >= 90 ? 'var(--accent)' : 'var(--ink)'} />
        </div>
      {/if}
    </aside>

    <!-- Liste -->
    <section class="list-column">
      <div class="list-head">
        <div class="title-line">
          <h2 class="t-title truncate">{mail.searchText ? 'Recherche' : (mail.currentFolder?.name ?? 'Messages')}</h2>
          <span class="t-caption ink-3 num">{mail.totalCount.toLocaleString('fr-FR')}</span>
        </div>
        <label class="field search">
          <Search size={14} class="ink-3" />
          <input placeholder="Rechercher (objet, expéditeur…)" bind:value={query} oninput={() => mail.search(query)} />
          {#if query}
            <button class="icon-btn small" aria-label="Effacer" onclick={() => ((query = ''), mail.search(''))}><X size={12} /></button>
          {/if}
        </label>
      </div>
      {#if mail.messages.length === 0}
        <div class="center">
          {#if mail.isLoadingList}
            <RefreshCw size={16} class="spin ink-3" />
          {:else}
            <p class="t-body ink-3">{mail.searchText ? 'Aucun résultat' : 'Dossier vide'}</p>
          {/if}
        </div>
      {:else}
        <div class="scroll messages" bind:this={list} {onscroll} role="listbox" aria-label="Messages" tabindex="-1">
          {#each mail.messages as item (summaryId(item))}
            {@const id = summaryId(item)}
            <div
              class="row message-row"
              class:selected={mail.selectedId === id}
              data-id={id}
              role="option"
              aria-selected={mail.selectedId === id}
              tabindex="0"
              onclick={() => mail.select(id)}
              onkeydown={(e) => e.key === 'Enter' && mail.select(id)}
            >
              <span class="dot" class:unread={!item.isSeen}></span>
              <div class="message-text">
                <div class="line">
                  <span class="truncate grow" class:t-body-em={!item.isSeen} class:t-body={item.isSeen}>{peopleText(item)}</span>
                  <span class="t-caption ink-3 num date">{item.dateText}</span>
                  <span class="on-hover quick">
                    <button class="icon-btn small" title={item.isSeen ? 'Marquer comme non lu' : 'Marquer comme lu'} onclick={(e) => (e.stopPropagation(), mail.toggleSeen(item))}>
                      {#if item.isSeen}<Mail size={13} />{:else}<MailOpen size={13} />{/if}
                    </button>
                    <button class="icon-btn small" title={item.isFlagged ? 'Retirer le drapeau' : 'Signaler'} onclick={(e) => (e.stopPropagation(), mail.toggleFlag(item))}>
                      {#if item.isFlagged}<FlagOff size={13} />{:else}<Flag size={13} />{/if}
                    </button>
                    <button class="icon-btn small" title="Supprimer" onclick={(e) => (e.stopPropagation(), mail.delete(item))}><Trash size={13} /></button>
                  </span>
                </div>
                <div class="line">
                  {#if item.isAnswered}<Reply size={11} class="ink-3" />{/if}
                  <span class="t-body truncate grow" class:ink-2={item.isSeen}>{item.subject || '(sans objet)'}</span>
                  {#if item.hasAttachment}<Paperclip size={12} class="ink-3" />{/if}
                  {#if item.isFlagged}<Flag size={12} class="accent" />{/if}
                </div>
              </div>
            </div>
          {/each}
          {#if mail.isLoadingMore}<div class="more"><RefreshCw size={14} class="spin ink-3" /></div>{/if}
        </div>
      {/if}
    </section>

    <!-- Lecture -->
    <section class="reader">
      {#if summary && message}
        {@render reader(summary, message)}
      {:else if summary && mail.messageError}
        <EmptyState title="Message illisible" message={mail.messageError} />
      {:else if summary}
        <div class="center"><RefreshCw size={16} class="spin ink-3" /></div>
      {:else}
        <EmptyState title="Aucun message sélectionné" message="Choisis un message dans la liste, ou écris-en un nouveau.">
          {#snippet icon()}<Mail size={22} strokeWidth={1.5} />{/snippet}
          {#snippet actions()}
            <button class="btn secondary" onclick={() => mail.openCompose({ kind: 'new' })}>Nouveau message</button>
          {/snippet}
        </EmptyState>
      {/if}
    </section>
  </div>
{:else if mail.status.kind === 'connecting'}
  <div class="center full t-body ink-2"><RefreshCw size={16} class="spin" /> Connexion au webmail URCA…</div>
{:else if mail.status.kind === 'failed'}
  <div class="center full">
    <EmptyState title="Webmail indisponible" message={mail.status.message}>
      {#snippet icon()}<MailWarning size={22} strokeWidth={1.5} />{/snippet}
      {#snippet actions()}
        <button class="btn primary" onclick={() => mail.connect()}>Réessayer</button>
        <button class="btn ghost" onclick={() => openUrl('https://roundcube.univ-reims.fr/etud/?_task=mail&_mbox=INBOX')}>Ouvrir dans le navigateur</button>
      {/snippet}
    </EmptyState>
  </div>
{:else}
  <div class="center full">
    <div class="card connect">
      <Mail size={28} strokeWidth={1.25} class="ink-3" />
      <h2 class="t-title">Connecte ton compte URCA</h2>
      <p class="t-body ink-2">
        Ta messagerie étudiante (roundcube.univ-reims.fr) dans l'app : lecture, réponse, pièces jointes, dossiers. Le même identifiant ouvre aussi Moodle.
      </p>
      <MoodleLogin compact />
    </div>
  </div>
{/if}

{#snippet reader(item: MailSummary, open: MailMessage)}
  {@const mode = { uid: item.uid, mailbox: item.mailbox }}
  <div class="reader-head">
    <div class="toolbar">
      {#if item.mailbox === mail.roleId('drafts')}
        <button class="btn primary small" onclick={() => mail.openCompose({ kind: 'draft', ...mode })}><Pencil size={13} /> <span class="lbl">Modifier</span></button>
      {/if}
      <button class="btn secondary small" title="Répondre ({shortcut('R')})" onclick={() => mail.openCompose({ kind: 'reply', ...mode })}>
        <Reply size={13} /> <span class="lbl">Répondre</span>
      </button>
      <button class="btn secondary small" title="Répondre à tous ({shortcut('R', true)})" onclick={() => mail.openCompose({ kind: 'replyAll', ...mode })}>
        <ReplyAll size={13} /> <span class="lbl">Tous</span>
      </button>
      <button class="btn secondary small" title="Transférer ({shortcut('F', true)})" onclick={() => mail.openCompose({ kind: 'forward', ...mode })}>
        <Forward size={13} /> <span class="lbl">Transférer</span>
      </button>
      <span class="spacer"></span>
      <button class="icon-btn" title={`${item.isSeen ? 'Marquer comme non lu' : 'Marquer comme lu'} (${shortcut('U', true)})`} onclick={() => mail.toggleSeen(item)}>
        {#if item.isSeen}<Mail size={15} />{:else}<MailOpen size={15} />{/if}
      </button>
      <button class="icon-btn" title="Signaler ({shortcut('L', true)})" onclick={() => mail.toggleFlag(item)}>
        <Flag size={15} class={item.isFlagged ? 'accent' : ''} />
      </button>
      {#if mail.roleId('archive') && item.mailbox !== mail.roleId('archive')}
        <button class="icon-btn" title="Archiver" onclick={() => mail.move(item, mail.roleId('archive')!)}><Archive size={15} /></button>
      {/if}
      <Menu label="Déplacer, autres actions" items={actions(item)}>
        {#snippet trigger()}<FolderInput size={15} />{/snippet}
      </Menu>
      <button class="icon-btn" title="Supprimer ({isMacDelete()})" onclick={() => mail.delete(item)}><Trash size={15} /></button>
    </div>
    <h2 class="t-title selectable subject">{open.subject || '(sans objet)'}</h2>
    <div class="headers selectable">
      <div class="from">
        {#each open.from as address (address.email + address.name)}
          <span class="t-body-em truncate">{displayAddress(address)}</span>
          {#if address.name}<span class="t-code-small ink-3 truncate">{address.email}</span>{/if}
        {/each}
        <span class="spacer"></span>
        <span class="t-caption ink-3 num nowrap">{open.dateText}</span>
      </div>
      {#if open.to.length}
        <div class="address-line"><span class="t-caption ink-3 key">À</span><span class="t-body ink-2 clamp" title={fullList(open.to)}>{joined(open.to)}</span></div>
      {/if}
      {#if open.cc.length}
        <div class="address-line"><span class="t-caption ink-3 key">Cc</span><span class="t-body ink-2 clamp" title={fullList(open.cc)}>{joined(open.cc)}</span></div>
      {/if}
    </div>
    {#if open.hasBlockedRemoteContent}
      <div class="remote">
        <ImageOff size={14} class="ink-2" />
        <span class="t-caption ink-2 grow">Les images distantes sont bloquées pour protéger ta vie privée.</span>
        <button class="btn secondary small" onclick={() => mail.loadRemoteContent()}>Afficher les images</button>
      </div>
    {/if}
    {#if open.attachments.length}
      <div class="attachments">
        {#each open.attachments as attachment (attachment.part)}
          {@const Icon = attachmentIcon(attachment.name)}
          {@const busy = mail.busyAttachments.has(attachment.part)}
          <div class="row chip" title="Ouvrir « {attachment.name} »">
            <button class="chip-open" disabled={busy} onclick={() => mail.download(attachment, open, true)}>
              <span class="icon">{#if busy}<RefreshCw size={14} class="spin" />{:else}<Icon size={15} />{/if}</span>
              <span class="chip-text">
                <span class="t-body-em truncate">{attachment.name}</span>
                {#if attachment.sizeText}<span class="t-caption ink-3 num">{attachment.sizeText}</span>{/if}
              </span>
            </button>
            <button class="icon-btn small on-hover" title="Enregistrer dans Téléchargements" disabled={busy} onclick={() => mail.download(attachment, open, false)}>
              <Download size={13} />
            </button>
          </div>
        {/each}
      </div>
    {/if}
  </div>
  <div class="body-frame">
    <MailBody html={open.bodyHtml} allowRemote={open.isSafe} onmailto={(to) => mail.openCompose({ kind: 'new', to })} />
  </div>
{/snippet}

<style>
  .mail {
    display: flex;
    height: 100%;
    min-height: 0;
    background: var(--canvas);
  }
  .folders {
    width: 208px;
    flex-shrink: 0;
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    padding: var(--space-md);
    border-right: 0.5px solid var(--hairline);
    background: color-mix(in srgb, var(--sidebar) 50%, transparent);
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  h1,
  h2,
  p {
    margin: 0;
  }
  .compose {
    justify-content: center;
  }
  .folder-list {
    flex: 1;
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .folder {
    width: 100%;
    height: 32px;
    padding-right: 8px;
    border: none;
    background: none;
    gap: var(--space-xs);
    text-align: left;
  }
  .folder.selected,
  .message-row.selected {
    background: var(--surface-raised);
    box-shadow: 0 0 0 0.5px var(--stroke-strong);
  }
  .icon {
    display: grid;
    place-items: center;
    width: 18px;
    flex-shrink: 0;
    color: var(--ink-secondary);
  }
  .icon.accent {
    color: var(--accent);
  }
  .grow {
    flex: 1;
    min-width: 0;
  }
  .quota {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .quota-head {
    display: flex;
    justify-content: space-between;
  }
  .list-column {
    width: clamp(280px, 30vw, 376px);
    flex-shrink: 0;
    display: flex;
    flex-direction: column;
    min-height: 0;
    background: var(--surface);
    border-right: 0.5px solid var(--hairline);
  }
  .list-head {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
    padding: var(--space-md);
    border-bottom: 0.5px solid var(--hairline);
  }
  .title-line {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: var(--space-xs);
  }
  .search {
    gap: var(--space-xs);
    background: var(--surface-sunken);
  }
  .search input {
    flex: 1;
    min-width: 0;
    border: none;
    background: none;
    outline: none;
    font: inherit;
    font-size: 13px;
    color: var(--ink);
  }
  .messages {
    flex: 1;
    padding: var(--space-xs);
    display: flex;
    flex-direction: column;
    gap: 2px;
    outline: none;
  }
  .message-row {
    align-items: flex-start;
    gap: var(--space-xs);
    padding: var(--space-xs);
    cursor: default;
    outline: none;
  }
  .message-row:focus-visible {
    box-shadow: 0 0 0 1.5px var(--accent);
  }
  .dot {
    width: 8px;
    height: 8px;
    margin: 6px 2px 0;
    border-radius: 50%;
    flex-shrink: 0;
  }
  .dot.unread {
    background: var(--accent);
  }
  .message-text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .line {
    display: flex;
    align-items: center;
    gap: 4px;
    min-width: 0;
  }
  .date {
    white-space: nowrap;
    flex-shrink: 0;
  }
  /* Au survol, les actions rapides remplacent la date. */
  .quick {
    display: none;
    gap: 2px;
  }
  .message-row:hover .quick,
  .message-row:focus-within .quick {
    display: flex;
  }
  .message-row:hover .date,
  .message-row:focus-within .date {
    display: none;
  }
  .more {
    display: grid;
    place-items: center;
    padding: var(--space-sm);
  }
  .reader {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    min-height: 0;
  }
  .reader-head {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    padding: var(--space-xl) var(--space-xl) var(--space-md);
  }
  .toolbar {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    container-type: inline-size;
  }
  /* Colonne étroite : icônes seules (jamais de débordement). */
  @container (max-width: 560px) {
    .toolbar .lbl {
      display: none;
    }
  }
  .spacer {
    flex: 1;
  }
  .subject {
    overflow-wrap: anywhere;
  }
  .headers {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .from {
    display: flex;
    align-items: baseline;
    gap: var(--space-xs);
    min-width: 0;
  }
  .nowrap {
    white-space: nowrap;
  }
  .address-line {
    display: flex;
    align-items: baseline;
    gap: var(--space-xs);
  }
  .key {
    width: 20px;
    flex-shrink: 0;
  }
  .clamp {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .remote {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    padding: var(--space-xs) var(--space-sm);
    border-radius: var(--radius-field);
    background: var(--surface-sunken);
  }
  .attachments {
    display: flex;
    gap: var(--space-xs);
    overflow-x: auto;
  }
  .chip {
    flex-shrink: 0;
    max-width: 260px;
    height: 40px;
    padding: 0 4px 0 var(--space-sm);
    gap: 4px;
    border: 0.5px solid var(--hairline);
    border-radius: var(--radius-field);
    background: var(--surface);
  }
  .chip-open {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    min-width: 0;
    border: none;
    background: none;
    padding: 0;
    text-align: left;
  }
  .chip-text {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .body-frame {
    flex: 1;
    min-height: 0;
    margin: 0 var(--space-xl) var(--space-xl);
    border-radius: var(--radius-card);
    border: 0.5px solid var(--hairline);
    overflow: hidden;
  }
  .center {
    flex: 1;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--space-xs);
  }
  .full {
    height: 100%;
  }
  .connect {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
    max-width: 560px;
    padding: var(--space-xl);
  }
</style>
