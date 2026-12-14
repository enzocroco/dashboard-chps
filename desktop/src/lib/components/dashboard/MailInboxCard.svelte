<script lang="ts">
  // Derniers messages non lus de la boîte de réception ; un clic ouvre le message dans la section Mails.
  import ArrowUpRight from '@lucide/svelte/icons/arrow-up-right';
  import Paperclip from '@lucide/svelte/icons/paperclip';
  import Card from '$lib/components/ui/Card.svelte';
  import { time } from '$lib/dates';
  import { mail, peopleText, summaryId } from '$lib/stores/mail.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  const unread = $derived(mail.recentInbox.filter((m) => !m.isSeen));
  const subtitle = $derived(mail.isConnected && mail.lastCheck ? `Relevé à ${time(mail.lastCheck)}` : undefined);
</script>

<Card title="Boîte de réception" {subtitle}>
  {#snippet accessory()}
    <div class="accessory">
      {#if mail.isConnected}<span class="badge num" class:accent={mail.inboxUnread > 0}>{mail.inboxUnread}</span>{/if}
      <button class="icon-btn small" title="Ouvrir les mails ({shortcut('7')})" aria-label="Ouvrir les mails" onclick={() => router.go('mail')}>
        <ArrowUpRight size={14} />
      </button>
    </div>
  {/snippet}

  {#if mail.status.kind === 'connected'}
    {#if unread.length === 0}
      <div class="state">
        <p class="t-body-em">{mail.lastCheck === null ? 'Relève en cours…' : 'Tout est lu'}</p>
        <p class="t-body ink-2">{mail.lastCheck === null ? 'Les derniers messages arrivent.' : 'Aucun message non lu parmi les plus récents.'}</p>
      </div>
    {:else}
      <div class="list">
        {#each unread.slice(0, 4) as summary (summaryId(summary))}
          <button
            class="row mail-row"
            title="Lire ce message"
            onclick={() => {
              mail.reveal(summary);
              router.go('mail');
            }}
          >
            <span class="dot-cell"><span class="dot"></span></span>
            <span class="t-body-em truncate who">{peopleText(summary)}</span>
            <span class="t-body ink-2 truncate subject">{summary.subject || '(sans objet)'}</span>
            {#if summary.hasAttachment}<Paperclip size={12} class="ink-3" />{/if}
            <span class="t-caption ink-3 num date">{summary.dateText}</span>
          </button>
        {/each}
        {#if unread.length > 4}
          <p class="t-caption ink-3 num more">+ {unread.length - 4} autres non lus récents</p>
        {/if}
      </div>
    {/if}
  {:else if mail.status.kind === 'connecting'}
    <div class="state"><p class="t-body-em">Connexion au webmail…</p><p class="t-body ink-2">roundcube.univ-reims.fr</p></div>
  {:else if mail.status.kind === 'failed'}
    <div class="state"><p class="t-body-em">Webmail indisponible</p><p class="t-body ink-2 clamp">{mail.status.message}</p></div>
  {:else}
    <div class="state">
      <p class="t-body-em">Messagerie URCA non connectée</p>
      <p class="t-body ink-2">Connecte ton compte URCA pour voir ici tes nouveaux mails.</p>
      <button class="btn secondary small" onclick={() => router.go('mail')}>Se connecter</button>
    </div>
  {/if}
</Card>

<style>
  p {
    margin: 0;
  }
  .accessory {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .state {
    flex: 1;
    display: flex;
    flex-direction: column;
    justify-content: center;
    align-items: flex-start;
    gap: 4px;
  }
  .state .btn {
    margin-top: var(--space-xs);
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 4px;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .mail-row {
    height: 40px;
    padding: 0 var(--space-sm);
    border: none;
    background: none;
    text-align: left;
    min-width: 0;
  }
  .dot-cell {
    display: grid;
    place-items: center;
    width: 18px;
    flex-shrink: 0;
  }
  .dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--accent);
  }
  .who {
    width: 168px;
    flex-shrink: 0;
  }
  .subject {
    flex: 1;
  }
  .date {
    white-space: nowrap;
    flex-shrink: 0;
  }
  .more {
    padding: 0 var(--space-sm);
  }
  .clamp {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
</style>
