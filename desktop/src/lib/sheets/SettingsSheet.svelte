<script lang="ts">
  // Réglages : préférences générales, calendriers (ADE / Google), Vault Obsidian, Moodle.
  import { openUrl } from '@tauri-apps/plugin-opener';
  import X from '@lucide/svelte/icons/x';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import MoodleLogin from '$lib/components/moodle/MoodleLogin.svelte';
  import { REMINDER_OPTIONS } from '$lib/model';
  import { relativeTime } from '$lib/dates';
  import { db, persistence } from '$lib/stores/db.svelte';
  import { moodle } from '$lib/stores/moodle.svelte';
  import { router } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';
  import { vault } from '$lib/stores/vault.svelte';
  import { library } from '$lib/stores/library.svelte';

  const tabs: { id: typeof router.settingsTab; name: string }[] = [
    { id: 'general', name: 'Général' },
    { id: 'calendar', name: 'Calendrier' },
    { id: 'vault', name: 'Vault Obsidian' },
    { id: 'moodle', name: 'Moodle' }
  ];

  let clientId = $state(sync.clientId ?? '');
  let clientSecret = $state('');
  let ics = $state(db.settings.icsURL);
  const icsValid = $derived(ics.trim() === '' || /^(https?|webcals?):\/\//i.test(ics.trim()));
  const close = () => (router.settingsOpen = false);

  function saveIcs() {
    if (!icsValid) return;
    const value = ics.trim();
    if (value === db.settings.icsURL) return;
    db.settings.icsURL = value;
    if (!value) db.events = db.events.filter((e) => e.source !== 'ics');
    void sync.syncNow();
  }

  function toggleImported(id: string, on: boolean) {
    const ids = new Set(db.settings.googleImportedCalendarIDs);
    if (on) ids.add(id);
    else ids.delete(id);
    db.settings.googleImportedCalendarIDs = [...ids];
    if (!on) db.events = db.events.filter((e) => e.source !== `google:${id}`);
    sync.requestSync();
  }

  function saveAttachments(value: string) {
    const clean = value.trim().replace(/^[\\/]+|[\\/]+$/g, '') || 'Attachments/CHPS';
    if (clean === db.settings.attachmentsFolder) return;
    db.settings.attachmentsFolder = clean;
    void library.reconcile();
  }
</script>

<Sheet label="Réglages" width={680} onclose={close}>
  <div class="sheet-head">
    <h2 class="t-title">Réglages</h2>
    <button class="icon-btn" title="Fermer (Échap)" aria-label="Fermer" onclick={close}><X size={15} /></button>
  </div>
  <div class="layout">
    <nav aria-label="Rubriques">
      {#each tabs as tab (tab.id)}
        <button class="tab" class:active={router.settingsTab === tab.id} onclick={() => (router.settingsTab = tab.id)}>{tab.name}</button>
      {/each}
    </nav>

    <div class="panel scroll">
      {#if router.settingsTab === 'general'}
        <section>
          <h3 class="label">Devoirs</h3>
          <label class="toggle">
            <input type="checkbox" bind:checked={db.settings.syncByDefault} />
            <span class="t-body">Ajouter à Google Calendar par défaut</span>
          </label>
          <label class="form-row narrow">
            <span class="t-body">Rappel par défaut</span>
            <select class="field" bind:value={db.settings.defaultReminderMinutes}>
              {#each REMINDER_OPTIONS as option (option.minutes)}<option value={option.minutes}>{option.name}</option>{/each}
            </select>
          </label>
        </section>
        <section>
          <h3 class="label">Apparence</h3>
          <p class="t-body ink-2">Le thème clair ou sombre suit automatiquement celui du système.</p>
        </section>
        <section>
          <h3 class="label">Données</h3>
          <p class="t-body ink-2">
            UE, tâches, devoirs et réglages sont enregistrés localement sur cet ordinateur. Les identifiants Moodle et Google restent dans le trousseau
            du système.
          </p>
          {#if persistence.error}<p class="t-caption accent">{persistence.error}</p>{/if}
        </section>
      {:else if router.settingsTab === 'calendar'}
        <section>
          <h3 class="label">Emploi du temps ADE (iCal)</h3>
          <div class="inline">
            <input
              class="field"
              class:invalid={!icsValid}
              placeholder="https://… ou webcal://…"
              bind:value={ics}
              onblur={saveIcs}
              onkeydown={(e) => e.key === 'Enter' && saveIcs()}
            />
            <button class="btn secondary small" disabled={!icsValid || sync.status === 'syncing'} onclick={() => { saveIcs(); void sync.syncNow(); }}>
              <RefreshCw size={13} class={sync.status === 'syncing' ? 'spin' : ''} /> Synchroniser
            </button>
          </div>
          <p class="form-hint">ADE → Export → « Exporter l'agenda » : copie l'URL du flux iCal. Les cours sont rattachés à tes UE par code ou mots-clés.</p>
        </section>

        <section>
          <h3 class="label">Google Calendar</h3>
          {#if sync.isSignedIn}
            <p class="t-body">
              Connecté{#if sync.lastSync} · synchronisé {relativeTime(sync.lastSync)}{/if}
              <button class="btn ghost small" onclick={() => sync.disconnect()}>Déconnecter</button>
            </p>
            <label class="form-row">
              <span class="t-body">Calendrier des échéances</span>
              <div class="inline">
                <select class="field" value={db.settings.googleTargetCalendarID ?? ''} onchange={(e) => sync.setTargetCalendar(e.currentTarget.value || null)}>
                  <option value="">Aucun</option>
                  {#each sync.calendars.filter((c) => c.accessRole === 'owner' || c.accessRole === 'writer') as calendar (calendar.id)}
                    <option value={calendar.id}>{calendar.summary}{calendar.primary ? ' (principal)' : ''}</option>
                  {/each}
                </select>
                <button class="btn secondary small" onclick={() => sync.createDedicatedCalendar()}>Créer « Master CHPS »</button>
              </div>
            </label>
            <div class="form-row">
              <span class="t-body">Calendriers à afficher</span>
              <div class="calendars">
                {#each sync.calendars as calendar (calendar.id)}
                  <label class="check">
                    <input
                      type="checkbox"
                      checked={db.settings.googleImportedCalendarIDs.includes(calendar.id)}
                      onchange={(e) => toggleImported(calendar.id, e.currentTarget.checked)}
                    />
                    <i style:background={calendar.backgroundColor ?? 'var(--ink-tertiary)'}></i>
                    <span class="t-body truncate">{calendar.summary}</span>
                  </label>
                {/each}
              </div>
              <p class="form-hint">Les échéances créées par l'app ne sont pas réimportées (pas de doublon).</p>
            </div>
          {:else}
            <div class="form-grid">
              <label class="form-row wide">
                <span class="t-body">ID client OAuth</span>
                <input class="field t-code-small" placeholder="123456-abc.apps.googleusercontent.com" bind:value={clientId} />
              </label>
              <label class="form-row wide">
                <span class="t-body">Code secret du client</span>
                <input class="field t-code-small" type="password" placeholder="GOCSPX-…" bind:value={clientSecret} />
              </label>
            </div>
            <p class="form-hint">
              Google Cloud Console → API Google Calendar activée → Identifiants → ID client OAuth de type « Application de bureau ». Le secret reste dans
              le trousseau du système.
              <button class="link" onclick={() => openUrl('https://console.cloud.google.com/apis/credentials')}>Ouvrir la console</button>
            </p>
            <div>
              <button class="btn primary" disabled={sync.isConnecting || !clientId.trim() || !clientSecret.trim()} onclick={() => sync.connect(clientId.trim(), clientSecret.trim())}>
                {sync.isConnecting ? 'Connexion dans le navigateur…' : 'Se connecter à Google'}
              </button>
            </div>
          {/if}
          {#if sync.error}<p class="t-caption accent">{sync.error}</p>{/if}
        </section>
      {:else if router.settingsTab === 'vault'}
        <section>
          <h3 class="label">Vault Obsidian</h3>
          {#if vault.isConnected}
            <p class="t-body"><b>{vault.vaultName}</b> <span class="ink-3">· {vault.notes.length} notes indexées</span></p>
            <p class="t-caption ink-3 selectable">{db.settings.vaultPath}</p>
            <div class="inline">
              <button class="btn secondary small" disabled={vault.isIndexing} onclick={() => vault.reindex()}>
                <RefreshCw size={13} class={vault.isIndexing ? 'spin' : ''} /> Actualiser
              </button>
              <button class="btn secondary small" onclick={() => vault.choose()}>Changer…</button>
              <button class="btn ghost small" onclick={() => vault.disconnect()}>Déconnecter</button>
            </div>
          {:else}
            <p class="t-body ink-2">Connecte ton Vault pour lire et écrire tes notes de cours, et y ranger les PDF de chaque UE.</p>
            <div><button class="btn primary" onclick={() => vault.choose()}>Connecter le Vault…</button></div>
          {/if}
          {#if vault.lastError}<p class="t-caption accent">{vault.lastError}</p>{/if}
        </section>
        <section>
          <h3 class="label">Dossier des pièces jointes</h3>
          <input class="field t-code-small" placeholder="Attachments/CHPS" value={db.settings.attachmentsFolder} onchange={(e) => saveAttachments(e.currentTarget.value)} />
          <p class="form-hint">
            Chaque UE y a son sous-dossier (ex. Attachments/CHPS/CHPS-701). Un PDF déposé là depuis Obsidian ou l'explorateur apparaît dans la fiche.
          </p>
        </section>
      {:else}
        <section>
          <h3 class="label">Compte URCA</h3>
          {#if moodle.isConnected && moodle.status.kind !== 'failed'}
            <p class="t-body">
              Connecté en tant que <b>{moodle.username}</b>{#if moodle.lastRefresh}<span class="ink-3"> · actualisé {relativeTime(moodle.lastRefresh)}</span>{/if}
            </p>
            <div class="inline">
              <button class="btn secondary small" disabled={moodle.isRefreshing} onclick={() => moodle.refresh()}>
                <RefreshCw size={13} class={moodle.isRefreshing ? 'spin' : ''} /> Actualiser
              </button>
              <button class="btn ghost small" onclick={() => moodle.disconnect()}>Déconnecter</button>
            </div>
          {:else}
            <MoodleLogin compact />
          {/if}
        </section>
        <section>
          <h3 class="label">Échéances</h3>
          <label class="toggle">
            <input type="checkbox" bind:checked={db.settings.moodleAutoImport} onchange={() => moodle.importDeadlines()} />
            <span class="t-body">Importer automatiquement les échéances des cours rattachés à une UE</span>
          </label>
          <p class="form-hint">Les devoirs importés suivent la préférence Google Calendar. Un devoir importé puis supprimé n'est pas recréé.</p>
        </section>
      {/if}
    </div>
  </div>
</Sheet>

<style>
  .layout {
    display: grid;
    grid-template-columns: 168px minmax(0, 1fr);
    min-height: 420px;
    max-height: min(70vh, 640px);
    border-top: 0.5px solid var(--hairline);
  }
  nav {
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: var(--space-sm);
    background: var(--surface-sunken);
    border-right: 0.5px solid var(--hairline);
  }
  .tab {
    height: 32px;
    padding: 0 var(--space-sm);
    border: none;
    border-radius: 8px;
    background: none;
    color: var(--ink-secondary);
    text-align: left;
    font: inherit;
    font-size: 13px;
    transition: background-color var(--spring-micro), color var(--spring-micro);
  }
  .tab:hover {
    background: var(--hover-fill);
    color: var(--ink);
  }
  .tab.active {
    background: var(--surface);
    color: var(--ink);
    font-weight: 600;
    box-shadow: 0 0 0 0.5px var(--stroke-strong);
  }
  .panel {
    padding: var(--space-lg) var(--space-xl);
    display: flex;
    flex-direction: column;
    gap: var(--space-xl);
    overflow: auto;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
  }
  h3,
  p {
    margin: 0;
  }
  .narrow {
    max-width: 280px;
  }
  .inline {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .inline .field {
    flex: 1;
  }
  .calendars {
    display: flex;
    flex-direction: column;
    gap: 2px;
    max-height: 200px;
    overflow: auto;
    padding: var(--space-xs);
    border-radius: var(--radius-row);
    border: 0.5px solid var(--hairline);
  }
  .check {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    min-height: 28px;
    cursor: pointer;
  }
  .check input {
    accent-color: var(--accent);
  }
  .check i {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    flex-shrink: 0;
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--accent);
    font: inherit;
  }
</style>
