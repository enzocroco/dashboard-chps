<script lang="ts">
  // Connexion CAS URCA : le mot de passe part directement au trousseau du système, jamais dans data.json.
  import Lock from '@lucide/svelte/icons/lock';
  import { moodle } from '$lib/stores/moodle.svelte';

  let { compact = false }: { compact?: boolean } = $props();
  let username = $state(moodle.username ?? '');
  let password = $state('');
  const connecting = $derived(moodle.status.kind === 'connecting');

  async function submit(event: SubmitEvent) {
    event.preventDefault();
    if (await moodle.connect(username, password)) password = '';
  }
</script>

<form class="login" class:compact onsubmit={submit}>
  <label class="stack">
    <span class="label">Identifiant URCA</span>
    <input class="field" autocomplete="username" placeholder="prenom.nom" bind:value={username} disabled={connecting} />
  </label>
  <label class="stack">
    <span class="label">Mot de passe</span>
    <input class="field" type="password" autocomplete="current-password" bind:value={password} disabled={connecting} />
  </label>
  {#if moodle.status.kind === 'failed'}
    <p class="t-caption accent" role="alert">{moodle.status.message}</p>
  {/if}
  <div class="foot">
    <span class="t-caption ink-3 note"><Lock size={12} /> Stocké dans le trousseau du système, envoyé uniquement au CAS de l'URCA.</span>
    <button class="btn primary" type="submit" disabled={connecting || !username.trim() || !password}>
      {connecting ? 'Connexion…' : 'Se connecter'}
    </button>
  </div>
</form>

<style>
  .login {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
    max-width: 420px;
  }
  .login.compact {
    max-width: none;
  }
  .stack {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  p {
    margin: 0;
  }
  .foot {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-md);
    margin-top: var(--space-xs);
  }
  .note {
    display: flex;
    align-items: center;
    gap: 4px;
  }
</style>
