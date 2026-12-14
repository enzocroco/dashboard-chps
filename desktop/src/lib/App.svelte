<script lang="ts">
  import './styles/app.css';
  import 'katex/dist/katex.min.css';
  import { fly } from 'svelte/transition';
  import { onMount } from 'svelte';
  import Sidebar from './components/Sidebar.svelte';
  import CommandPalette from './components/CommandPalette.svelte';
  import DashboardView from './views/DashboardView.svelte';
  import CoursesView from './views/CoursesView.svelte';
  import CourseDetail from './views/CourseDetail.svelte';
  import AssignmentsView from './views/AssignmentsView.svelte';
  import CalendarView from './views/CalendarView.svelte';
  import LibraryView from './views/LibraryView.svelte';
  import MoodleView from './views/MoodleView.svelte';
  import MailView from './views/MailView.svelte';
  import GradesView from './views/GradesView.svelte';
  import MailCompose from './sheets/MailCompose.svelte';
  import CourseEditor from './sheets/CourseEditor.svelte';
  import AssignmentEditor from './sheets/AssignmentEditor.svelte';
  import NoteEditor from './sheets/NoteEditor.svelte';
  import FilePreview from './sheets/FilePreview.svelte';
  import MoodleSubmission from './sheets/MoodleSubmission.svelte';
  import SettingsSheet from './sheets/SettingsSheet.svelte';
  import { courseById, loadDatabase, persistence } from './stores/db.svelte';
  import { router, SECTIONS } from './stores/router.svelte';
  import { sync } from './stores/sync.svelte';
  import { vault } from './stores/vault.svelte';
  import { library } from './stores/library.svelte';
  import { moodle } from './stores/moodle.svelte';
  import { mail } from './stores/mail.svelte';
  import { grades } from './stores/grades.svelte';
  import { drag } from './stores/drag.svelte';
  import { call, errorMessage } from './api';

  onMount(() => {
    // Les erreurs de l'interface sont consignées dans app.log (dossier de données de l'app).
    const log = (message: string) => void call('log_write', { level: 'error', message }).catch(() => undefined);
    window.addEventListener('error', (e) => log(`${e.message} @ ${e.filename}:${e.lineno}:${e.colno}`));
    window.addEventListener('unhandledrejection', (e) => log(`Promesse rejetée : ${errorMessage(e.reason)}${e.reason?.stack ? ` ${e.reason.stack}` : ''}`));
    void (async () => {
      await loadDatabase();
      vault.afterIndex(() => void library.reconcile());
      await drag.install().catch(() => undefined);
      await vault.restore();
      await library.reconcile();
      void sync.runPeriodically();
      void moodle.runPeriodically();
      mail.runPeriodically();
      await grades.restore();
      grades.runPeriodically(() => moodle.isConnected);
    })();
  });

  // Le webmail utilise l'identifiant URCA de Moodle : il suit ses connexions et déconnexions.
  $effect(() => {
    const account = moodle.username;
    if (persistence.loaded) void mail.syncCredentials(account);
  });

  // Toast : disparaît seul après 5 s.
  $effect(() => {
    const toast = router.toast;
    if (!toast) return;
    const timer = setTimeout(() => {
      if (router.toast?.id === toast.id) router.toast = null;
    }, 5000);
    return () => clearTimeout(timer);
  });

  const openCourse = $derived(router.section === 'courses' ? courseById(router.openCourseId) : null);

  function onkeydown(event: KeyboardEvent) {
    const mod = event.ctrlKey || event.metaKey;
    if (!mod || event.altKey) return;
    const key = event.key.toLowerCase();
    if (key === 'k') {
      event.preventDefault();
      router.paletteOpen = !router.paletteOpen;
      return;
    }
    if (router.hasSheet || router.paletteOpen) return;
    const section = SECTIONS.find((s) => s.key === key);
    if (section && !event.shiftKey) {
      event.preventDefault();
      router.go(section.id);
    } else if (key === 'n') {
      event.preventDefault();
      if (event.shiftKey) router.newCourse();
      else router.newAssignment();
    } else if (key === ',') {
      event.preventDefault();
      router.openSettings();
    } else if (key === '[' && router.openCourseId) {
      event.preventDefault();
      router.closeCourse();
    }
  }
</script>

<svelte:window {onkeydown} />

<div class="app">
  <Sidebar />
  <main>
    {#if !persistence.loaded}
      <div class="loading t-caption ink-3">Chargement…</div>
    {:else if router.section === 'dashboard'}
      <DashboardView />
    {:else if router.section === 'courses'}
      {#if openCourse}
        {#key openCourse.id}<CourseDetail course={openCourse} />{/key}
      {:else}
        <CoursesView />
      {/if}
    {:else if router.section === 'assignments'}
      <AssignmentsView />
    {:else if router.section === 'calendar'}
      <CalendarView />
    {:else if router.section === 'library'}
      <LibraryView />
    {:else if router.section === 'moodle'}
      <MoodleView />
    {:else if router.section === 'mail'}
      <MailView />
    {:else if router.section === 'grades'}
      <GradesView />
    {/if}
  </main>
</div>

{#if router.paletteOpen}<CommandPalette />{/if}
{#if router.courseEditor}{#key router.courseEditor}<CourseEditor courseId={router.courseEditor.courseId} />{/key}{/if}
{#if router.assignmentEditor}{#key router.assignmentEditor}<AssignmentEditor request={router.assignmentEditor} />{/key}{/if}
{#if router.noteEditor}{#key router.noteEditor.path}<NoteEditor path={router.noteEditor.path} startEditing={router.noteEditor.startEditing} />{/key}{/if}
{#if router.preview}{#key router.preview}<FilePreview fileId={router.preview.fileId} />{/key}{/if}
{#if router.moodleSubmission}{#key router.moodleSubmission}<MoodleSubmission link={router.moodleSubmission.link} title={router.moodleSubmission.title} />{/key}{/if}
{#if router.settingsOpen}<SettingsSheet />{/if}
{#if mail.compose}{#key mail.compose.id}<MailCompose mode={mail.compose.mode} />{/key}{/if}

{#if mail.toast}
  {#key mail.toast.id}
    <div class="toast floating t-body" role="status" transition:fly={{ y: 16, duration: 280 }}>
      <span>{mail.toast.message}</span>
      <button class="icon-btn small" aria-label="Fermer" onclick={() => (mail.toast = null)}>×</button>
    </div>
  {/key}
{/if}

{#if router.toast}
  {#key router.toast.id}
    <div class="toast floating t-body" role="status" transition:fly={{ y: 16, duration: 280 }}>
      <span>{router.toast.message}</span>
      <button class="icon-btn small" aria-label="Fermer" onclick={() => (router.toast = null)}>×</button>
    </div>
  {/key}
{/if}

{#if persistence.error}
  <div class="persist-error t-caption" role="alert">{persistence.error}</div>
{/if}

<style>
  .app {
    display: flex;
    height: 100vh;
    width: 100vw;
  }
  main {
    flex: 1;
    min-width: 0;
    height: 100%;
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }
  .loading {
    margin: auto;
  }
  .toast {
    position: fixed;
    left: 50%;
    bottom: 24px;
    translate: -50% 0;
    z-index: 70;
    display: flex;
    align-items: center;
    gap: 12px;
    max-width: min(640px, calc(100vw - 48px));
    padding: 8px 8px 8px 16px;
    border-radius: 999px;
    border: 0.5px solid var(--hairline);
  }
  .persist-error {
    position: fixed;
    right: 16px;
    top: 16px;
    z-index: 80;
    padding: 8px 12px;
    border-radius: 12px;
    background: var(--accent-soft);
    color: var(--accent);
  }
</style>
