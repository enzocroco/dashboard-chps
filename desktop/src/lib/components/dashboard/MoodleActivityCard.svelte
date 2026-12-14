<script lang="ts">
  // Échéances Moodle des 7 prochains jours et notifications non lues.
  import ArrowUpRight from '@lucide/svelte/icons/arrow-up-right';
  import Clock from '@lucide/svelte/icons/clock';
  import Bell from '@lucide/svelte/icons/bell';
  import Card from '$lib/components/ui/Card.svelte';
  import { DAY, HOUR, relativeDay } from '$lib/dates';
  import { deadlineDate, moodle } from '$lib/stores/moodle.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  let { now }: { now: number } = $props();

  const soon = $derived(
    moodle.deadlines.filter((d) => deadlineDate(d) >= now && deadlineDate(d) < now + 7 * DAY).sort((a, b) => a.due - b.due)
  );
  const overdue = $derived(moodle.deadlines.filter((d) => deadlineDate(d) < now && d.module === 'assign'));
  const unread = $derived(moodle.notifications.filter((n) => !n.isRead).sort((a, b) => b.date - a.date));
</script>

<Card title="Moodle" subtitle={moodle.isConnected ? 'Échéances à 7 jours · notifications' : undefined}>
  {#snippet accessory()}
    <button class="icon-btn small" title="Ouvrir Moodle ({shortcut('6')})" aria-label="Ouvrir Moodle" onclick={() => router.go('moodle')}>
      <ArrowUpRight size={14} />
    </button>
  {/snippet}

  {#if moodle.isConnected}
    <div class="metrics">
      <div class="metric"><span class="t-metric-small num">{soon.length}</span><span class="t-caption ink-3">{soon.length > 1 ? 'échéances' : 'échéance'}</span></div>
      <div class="metric">
        <span class="t-metric-small num" class:accent={overdue.length > 0}>{overdue.length}</span><span class="t-caption ink-3">en retard</span>
      </div>
      <div class="metric">
        <span class="t-metric-small num">{unread.length}</span><span class="t-caption ink-3">{unread.length > 1 ? 'notifications' : 'notification'}</span>
      </div>
    </div>
    <div class="lines">
      {#each soon.slice(0, 3) as deadline (deadline.id)}
        {@const urgent = deadlineDate(deadline) - now < 48 * HOUR}
        <div class="line">
          <Clock size={14} class={urgent ? 'accent' : 'ink-3'} />
          <span class="t-body truncate grow">{deadline.name}</span>
          <span class="t-caption num" class:accent={urgent} class:ink-3={!urgent}>{relativeDay(deadlineDate(deadline))}</span>
        </div>
      {/each}
      {#if soon.length === 0}
        {#each unread.slice(0, 3) as notification (notification.id)}
          <div class="line">
            <Bell size={14} class="ink-3" />
            <span class="t-body truncate grow">{notification.subject}</span>
            <span class="t-caption ink-3 num">{relativeDay(notification.date * 1000)}</span>
          </div>
        {/each}
        {#if unread.length === 0}
          <p class="t-body ink-3">{moodle.lastRefresh === null ? 'Actualisation en cours…' : 'Rien de prévu sur Moodle cette semaine.'}</p>
        {/if}
      {/if}
    </div>
  {:else}
    <div class="state">
      <p class="t-body-em">Moodle non connecté</p>
      <p class="t-body ink-2">Les échéances deviennent des devoirs, les notifications s'affichent ici.</p>
      <button class="btn secondary small" onclick={() => router.go('moodle')}>Se connecter</button>
    </div>
  {/if}
</Card>

<style>
  p {
    margin: 0;
  }
  .metrics {
    display: flex;
    gap: var(--space-lg);
  }
  .metric {
    display: flex;
    flex-direction: column;
  }
  .lines {
    display: flex;
    flex-direction: column;
  }
  .line {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    height: 32px;
    min-width: 0;
  }
  .grow {
    flex: 1;
    min-width: 0;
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
</style>
