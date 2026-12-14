<script lang="ts">
  import { openUrl } from '@tauri-apps/plugin-opener';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Upload from '@lucide/svelte/icons/upload';
  import Pencil from '@lucide/svelte/icons/pencil';
  import CircleHelp from '@lucide/svelte/icons/circle-help';
  import GraduationCap from '@lucide/svelte/icons/graduation-cap';
  import Search from '@lucide/svelte/icons/search';
  import Card from '$lib/components/ui/Card.svelte';
  import Menu, { type MenuItem } from '$lib/components/ui/Menu.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import ProgressBar from '$lib/components/ui/ProgressBar.svelte';
  import ModuleIcon from '$lib/components/ModuleIcon.svelte';
  import MoodleLogin from '$lib/components/moodle/MoodleLogin.svelte';
  import { countdown, dayMonthTime, relativeTime } from '$lib/dates';
  import type { MoodleCourse, MoodleDeadline } from '$lib/api';
  import { tintVar } from '$lib/model';
  import { db, sortedCourses } from '$lib/stores/db.svelte';
  import { deadlineDate, isMidnight, moodle } from '$lib/stores/moodle.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  const ORIGIN = 'https://cours.univ-reims.fr';
  let query = $state('');

  const courses = $derived(
    moodle.courses.filter((c) => !query.trim() || `${c.fullName} ${c.shortName} ${c.category}`.toLowerCase().includes(query.trim().toLowerCase()))
  );

  function linkMenu(moodleCourse: MoodleCourse): MenuItem[] {
    const linked = moodle.linkedCourse(moodleCourse.id);
    const items: MenuItem[] = [];
    if (linked) {
      items.push({ label: `Ouvrir la fiche ${linked.code}`, action: () => router.openCourse(linked.id) });
      items.push({ label: `Détacher de ${linked.code}`, action: () => moodle.link(null, linked) });
      items.push({ separator: true });
    }
    items.push({ header: 'Rattacher à une UE' });
    for (const course of sortedCourses())
      items.push({ label: `${course.code} — ${course.title}`, checked: linked?.id === course.id, action: () => moodle.link(moodleCourse.id, course) });
    items.push({ separator: true }, { label: 'Ouvrir dans Moodle', action: () => openUrl(moodleCourse.viewUrl) });
    return items;
  }

  function importMenu(deadline: MoodleDeadline): MenuItem[] {
    return sortedCourses().map((course) => ({ label: `${course.code} — ${course.title}`, action: () => moodle.importDeadline(deadline, course) }));
  }

  function onkeydown(event: KeyboardEvent) {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'r' && !router.hasSheet) {
      event.preventDefault();
      void moodle.refresh();
    }
  }
</script>

<svelte:window {onkeydown} />

<div class="scroll page">
  <header>
    <div>
      <h1 class="t-page-title">Moodle</h1>
      <p class="t-caption ink-3">
        {#if moodle.isConnected}
          {moodle.username} · {moodle.isRefreshing ? 'Actualisation…' : moodle.lastRefresh ? `actualisé ${relativeTime(moodle.lastRefresh)}` : 'connecté'}
        {:else}
          cours.univ-reims.fr
        {/if}
      </p>
    </div>
    <div class="tools">
      <button class="btn ghost small" onclick={() => openUrl(`${ORIGIN}/my/`)}><ExternalLink size={13} /> Ouvrir cours.univ-reims.fr</button>
      {#if moodle.isConnected}
        <button class="btn secondary small" title="Actualiser ({shortcut('R')})" disabled={moodle.isRefreshing} onclick={() => moodle.refresh()}>
          <RefreshCw size={13} class={moodle.isRefreshing ? 'spin' : ''} /> Actualiser
        </button>
      {/if}
    </div>
  </header>

  {#if !moodle.isConnected || moodle.status.kind === 'failed'}
    <section class="card connect">
      <div class="intro">
        <span class="badge-icon"><GraduationCap size={20} /></span>
        <h2 class="t-title">Connecte ton compte URCA</h2>
        <p class="t-body ink-2">
          Les échéances Moodle deviennent des devoirs (et des événements Google Calendar), les supports de cours rejoignent les fichiers de chaque
          UE, et tu peux déposer tes rendus sans quitter l'application.
        </p>
      </div>
      <MoodleLogin />
    </section>
  {:else}
    {#if moodle.lastError}<p class="t-caption accent">{moodle.lastError}</p>{/if}
    <div class="columns">
      <div class="col">
        <Card title="Échéances" subtitle={moodle.deadlines.length ? `${moodle.deadlines.length} dans les 60 prochains jours` : 'Aucune échéance à venir'}>
          {#if !db.settings.moodleAutoImport}
            <p class="t-caption ink-3">Import automatique désactivé (Réglages → Moodle) : utilise « Importer » sur chaque échéance.</p>
          {/if}
          <div class="list">
            {#each moodle.deadlines as deadline (deadline.id)}
              {@const assignment = moodle.assignmentFor(deadline)}
              {@const linked = moodle.linkedCourse(deadline.courseId)}
              {@const due = deadlineDate(deadline)}
              <div class="row deadline">
                <span class="icon"><ModuleIcon module={deadline.module} /></span>
                <span class="text">
                  <span class="t-body-em truncate">{deadline.name}</span>
                  <span class="t-caption ink-3 truncate">{deadline.courseName}</span>
                </span>
                <span class="on-hover actions">
                  {#if deadline.module === 'assign' && deadline.url}
                    <button class="icon-btn small" title="Déposer des fichiers sur Moodle…" aria-label="Déposer" onclick={() => router.submitToMoodle(deadline.url, deadline.name)}><Upload size={13} /></button>
                  {/if}
                  {#if deadline.url}
                    <button class="icon-btn small" title="Ouvrir dans Moodle" aria-label="Ouvrir dans Moodle" onclick={() => openUrl(deadline.url!)}><ExternalLink size={13} /></button>
                  {/if}
                  {#if assignment}
                    <button class="icon-btn small" title="Modifier le devoir…" aria-label="Modifier le devoir" onclick={() => router.editAssignment(assignment.id)}><Pencil size={13} /></button>
                  {/if}
                </span>
                {#if assignment}
                  {@const course = db.courses.find((c) => c.id === assignment.courseId)}
                  {#if course}<CourseCode code={course.code} tint={course.tint} />{/if}
                {:else if linked}
                  <button class="btn secondary small" title="Créer le devoir dans {linked.code}" onclick={() => moodle.importDeadline(deadline, linked)}>Importer</button>
                {:else}
                  <Menu items={importMenu(deadline)} label="Importer dans une UE" buttonClass="btn ghost small" align="end">{#snippet trigger()}Rattacher…{/snippet}</Menu>
                {/if}
                <span class="due num t-caption" class:accent={due - Date.now() < 2 * 86_400_000} title={isMidnight(deadline) ? 'Minuit : à rendre au plus tard la veille au soir' : ''}>
                  {dayMonthTime(due)}<span class="ink-3"> · {countdown(due)}</span>
                </span>
              </div>
            {/each}
          </div>
        </Card>

        {#if moodle.undated.length || moodle.isLoadingUndated}
          <Card title="Sans date" subtitle={moodle.isLoadingUndated ? 'Recherche dans tes cours…' : `${moodle.undated.length} devoir${moodle.undated.length > 1 ? 's' : ''} non rendu${moodle.undated.length > 1 ? 's' : ''}`}>
            {#snippet accessory()}
              <span class="ink-3" title="Devoirs non rendus auxquels Moodle n'associe aucune date : la date est parfois écrite dans le titre."><CircleHelp size={14} /></span>
            {/snippet}
            <div class="list">
              {#each moodle.undated as item (item.url)}
                <div class="row deadline">
                  <span class="icon"><ModuleIcon module="assign" /></span>
                  <span class="text">
                    <span class="t-body-em truncate">{item.name}</span>
                    <span class="t-caption ink-3 truncate">{item.courseName}{item.needsCheck ? ' · statut à vérifier' : ''}</span>
                  </span>
                  <span class="on-hover actions">
                    <button class="icon-btn small" title="Déposer des fichiers sur Moodle…" aria-label="Déposer" onclick={() => router.submitToMoodle(item.url, item.name)}><Upload size={13} /></button>
                    <button class="icon-btn small" title="Ouvrir dans Moodle" aria-label="Ouvrir dans Moodle" onclick={() => openUrl(item.url)}><ExternalLink size={13} /></button>
                  </span>
                </div>
              {/each}
            </div>
          </Card>
        {/if}

        <Card title="Notifications" subtitle={moodle.unreadCount ? `${moodle.unreadCount} non lue${moodle.unreadCount > 1 ? 's' : ''}` : 'Tout est lu'}>
          {#if moodle.notifications.length === 0}
            <p class="t-body ink-2">Aucune notification récente.</p>
          {:else}
            <div class="list">
              {#each moodle.notifications as notification (notification.id)}
                <button class="row notification" class:unread={!notification.isRead} disabled={!notification.url} onclick={() => notification.url && openUrl(notification.url)}>
                  <span class="dot"></span>
                  <span class="text">
                    <span class="t-body truncate" class:t-body-em={!notification.isRead}>{notification.subject}</span>
                    {#if notification.body}<span class="t-caption ink-3 clamp">{notification.body}</span>{/if}
                  </span>
                  <span class="t-caption ink-3 num when">{relativeTime(notification.date * 1000)}</span>
                </button>
              {/each}
            </div>
          {/if}
        </Card>
      </div>

      <div class="col">
        <Card title="Cours Moodle" subtitle="{moodle.courses.length} cours · rattache-les à tes UE">
          {#snippet accessory()}
            <label class="field filter">
              <Search size={13} class="ink-3" />
              <input placeholder="Filtrer" bind:value={query} />
            </label>
          {/snippet}
          {#if courses.length === 0}
            <p class="t-body ink-2">{query ? `Aucun cours ne correspond à « ${query} ».` : 'Aucun cours.'}</p>
          {:else}
            <div class="list">
              {#each courses as course (course.id)}
                {@const linked = moodle.linkedCourse(course.id)}
                {@const suggestion = linked ? null : moodle.suggestedCourse(course)}
                {@const grade = moodle.overviewGrades[course.id]}
                <div class="row course" style:--tint={tintVar(linked?.tint)}>
                  <button class="text plain" onclick={() => (linked ? router.openCourse(linked.id) : openUrl(course.viewUrl))}>
                    <span class="t-body-em truncate">{course.fullName}</span>
                    <span class="t-caption ink-3 truncate">{[course.shortName, course.category].filter(Boolean).join(' · ')}</span>
                  </button>
                  {#if course.progress !== null}
                    <span class="progress" title="Progression d'achèvement"><ProgressBar progress={course.progress / 100} height={4} tint="var(--tint)" /></span>
                  {/if}
                  {#if grade && grade !== '-'}<span class="t-caption num ink-2" title="Note globale du cours">{grade}</span>{/if}
                  {#if linked}
                    <CourseCode code={linked.code} tint={linked.tint} />
                  {:else if suggestion}
                    <button class="btn secondary small" title="Rattacher à {suggestion.code} — {suggestion.title}" onclick={() => moodle.link(course.id, suggestion)}>→ {suggestion.code}</button>
                  {:else}
                    <span class="t-caption ink-3" title="Ce cours Moodle n'est rattaché à aucune UE">—</span>
                  {/if}
                  <Menu items={linkMenu(course)} label="Rattacher" align="end">{#snippet trigger()}<span class="t-caption">⋯</span>{/snippet}</Menu>
                </div>
              {/each}
            </div>
          {/if}
        </Card>
      </div>
    </div>
  {/if}
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl);
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: var(--space-md);
  }
  h1,
  h2,
  p {
    margin: 0;
  }
  .tools {
    display: flex;
    gap: var(--space-xs);
  }
  .connect {
    display: grid;
    grid-template-columns: minmax(0, 1fr) minmax(0, 420px);
    gap: var(--space-xxl);
    padding: var(--space-xxl);
    align-items: center;
  }
  .intro {
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
  }
  .intro p {
    line-height: 1.55;
    max-width: 480px;
  }
  .badge-icon {
    display: grid;
    place-items: center;
    width: 40px;
    height: 40px;
    border-radius: 12px;
    background: var(--accent-soft);
    color: var(--accent);
  }
  .columns {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(440px, 1fr));
    gap: var(--space-md);
    align-items: start;
  }
  .col {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    min-width: 0;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .deadline,
  .course,
  .notification {
    min-height: 44px;
    padding: var(--space-xs) var(--space-sm);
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
    text-align: left;
  }
  .plain {
    border: none;
    background: none;
    padding: 0;
  }
  .actions {
    display: flex;
    gap: 2px;
  }
  .due {
    min-width: 144px;
    text-align: right;
    color: var(--ink-secondary);
  }
  .due.accent {
    color: var(--accent);
  }
  .notification {
    border: none;
    background: none;
    width: 100%;
    text-align: left;
    color: var(--ink);
  }
  .notification:disabled {
    cursor: default;
  }
  .dot {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    flex-shrink: 0;
    align-self: center;
  }
  .unread .dot {
    background: var(--accent);
  }
  .clamp {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .when {
    white-space: nowrap;
  }
  .progress {
    width: 56px;
  }
  .filter {
    width: 160px;
    height: 28px;
    gap: 4px;
  }
  @media (max-width: 1100px) {
    .connect {
      grid-template-columns: 1fr;
    }
  }
</style>
