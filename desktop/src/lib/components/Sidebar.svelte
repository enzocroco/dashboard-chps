<script lang="ts">
  import LayoutGrid from '@lucide/svelte/icons/layout-grid';
  import Library from '@lucide/svelte/icons/library-big';
  import Inbox from '@lucide/svelte/icons/inbox';
  import CalendarIcon from '@lucide/svelte/icons/calendar';
  import Folder from '@lucide/svelte/icons/folder';
  import GraduationCap from '@lucide/svelte/icons/graduation-cap';
  import Mail from '@lucide/svelte/icons/mail';
  import ListOrdered from '@lucide/svelte/icons/list-ordered';
  import Plus from '@lucide/svelte/icons/plus';
  import Search from '@lucide/svelte/icons/search';
  import Settings from '@lucide/svelte/icons/settings';
  import PillPicker from './ui/PillPicker.svelte';
  import { coursesOfSemester, db } from '$lib/stores/db.svelte';
  import { router, SECTIONS, shortcut, type Section } from '$lib/stores/router.svelte';
  import { moodle } from '$lib/stores/moodle.svelte';
  import { mail } from '$lib/stores/mail.svelte';
  import { grades } from '$lib/stores/grades.svelte';
  import { SEMESTERS, semesterLevel, tintVar } from '$lib/model';
  import { openTodos } from '$lib/metrics';

  const icons: Record<Section, typeof LayoutGrid> = {
    dashboard: LayoutGrid,
    courses: Library,
    assignments: Inbox,
    calendar: CalendarIcon,
    library: Folder,
    moodle: GraduationCap,
    mail: Mail,
    grades: ListOrdered
  };

  /** Pastille : notifications Moodle, mails non lus, nouvelles notes THoR. */
  function badge(section: Section): number {
    if (section === 'moodle') return moodle.unreadCount;
    if (section === 'mail') return mail.inboxUnread;
    if (section === 'grades') return grades.lastNewGrades.length;
    return 0;
  }

  const courses = $derived(coursesOfSemester(router.semester));
  const openCount = (id: string) => openTodos(db.todos.filter((t) => t.courseId === id)).length;
  const isActive = (section: Section) => router.section === section && !(section === 'courses' && router.openCourseId);
</script>

<nav class="sidebar" aria-label="Navigation principale">
  <header>
    <div class="brand">
      <span class="logo">M</span>
      <div>
        <p class="t-body-em">Master CHPS</p>
        <p class="t-caption ink-3">URCA · Reims</p>
      </div>
    </div>
    <button class="search" onclick={() => (router.paletteOpen = true)}>
      <Search size={14} />
      <span class="grow">Rechercher, aller à…</span>
      <span class="keycap">{shortcut('K')}</span>
    </button>
  </header>

  <div class="scroll body">
    <ul>
      {#each SECTIONS as section (section.id)}
        {@const Icon = icons[section.id]}
        <li>
          <button class="item" class:active={isActive(section.id)} onclick={() => router.go(section.id)} title={shortcut(section.key)}>
            <span class="icon"><Icon size={16} strokeWidth={1.75} /></span>
            <span class="grow truncate">{section.title}</span>
            {#if badge(section.id) > 0}
              <span class="badge accent num">{badge(section.id)}</span>
            {:else}
              <span class="hint t-caption ink-3">{shortcut(section.key)}</span>
            {/if}
          </button>
        </li>
      {/each}
    </ul>

    <div class="semester">
      <div class="semester-head">
        <span class="label">{semesterLevel(router.semester)} · Unités</span>
        <button class="icon-btn small" title="Nouvelle UE ({shortcut('N', true)})" aria-label="Nouvelle UE" onclick={() => router.newCourse()}>
          <Plus size={14} />
        </button>
      </div>
      <PillPicker options={SEMESTERS} bind:value={router.semester} small />
    </div>

    <ul>
      {#each courses as course (course.id)}
        {@const count = openCount(course.id)}
        <li>
          <button
            class="item course"
            class:active={router.openCourseId === course.id}
            onclick={() => router.openCourse(course.id)}
            title="{course.code} — {course.title}"
          >
            <span class="icon"><span class="dot" style:background={tintVar(course.tint)}></span></span>
            <span class="t-code-small code">{course.code}</span>
            <span class="grow truncate ink-2">{course.title}</span>
            {#if count > 0}<span class="t-caption ink-3 num">{count}</span>{/if}
          </button>
        </li>
      {:else}
        <li class="empty t-caption ink-3">
          Aucune UE en {router.semester}.
          <button class="link" onclick={() => router.newCourse()}>Créer une UE</button>
        </li>
      {/each}
    </ul>
  </div>

  <footer>
    <button class="item" onclick={() => router.openSettings()} title={shortcut(',')}>
      <span class="icon"><Settings size={16} strokeWidth={1.75} /></span>
      <span class="grow">Réglages</span>
      <span class="hint t-caption ink-3">{shortcut(',')}</span>
    </button>
  </footer>
</nav>

<style>
  .sidebar {
    display: flex;
    flex-direction: column;
    width: 248px;
    flex-shrink: 0;
    height: 100%;
    background: var(--sidebar);
    border-right: 0.5px solid var(--hairline);
  }
  header {
    padding: var(--space-md) var(--space-sm) var(--space-xs);
    display: flex;
    flex-direction: column;
    gap: var(--space-sm);
  }
  .brand {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    padding: 0 var(--space-xxs);
  }
  .brand p {
    margin: 0;
  }
  .logo {
    display: grid;
    place-items: center;
    width: 28px;
    height: 28px;
    border-radius: 8px;
    background: var(--accent);
    color: #fff;
    font-weight: 700;
    font-size: 14px;
  }
  .search {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    height: 32px;
    padding: 0 var(--space-xs) 0 var(--space-sm);
    border-radius: var(--radius-field);
    border: 0.5px solid var(--hairline);
    background: var(--surface);
    color: var(--ink-tertiary);
    transition: border-color var(--spring-micro), color var(--spring-micro);
  }
  .search:hover {
    border-color: var(--stroke-strong);
    color: var(--ink-secondary);
  }
  .grow {
    flex: 1;
    min-width: 0;
    text-align: left;
  }
  .body {
    flex: 1;
    padding: var(--space-xxs) var(--space-sm) var(--space-md);
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  ul {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .item {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    width: 100%;
    height: 32px;
    padding: 0 var(--space-xs);
    border: none;
    border-radius: var(--radius-row);
    background: transparent;
    color: var(--ink);
    transition: background-color var(--spring-micro);
  }
  .item:hover {
    background: var(--hover-fill);
  }
  .item.active {
    background: var(--surface-raised);
    box-shadow: 0 0 0 0.5px var(--hairline);
  }
  .item .hint {
    opacity: 0;
    transition: opacity var(--spring-micro);
  }
  .item:hover .hint {
    opacity: 1;
  }
  .icon {
    display: grid;
    place-items: center;
    width: 18px;
    color: var(--ink-secondary);
    flex-shrink: 0;
  }
  .dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
  }
  .code {
    font-weight: 600;
    flex-shrink: 0;
  }
  .semester {
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
  }
  .semester-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 var(--space-xxs);
  }
  .empty {
    padding: var(--space-xs);
    line-height: 1.5;
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--accent);
    font: inherit;
  }
  .link:hover {
    text-decoration: underline;
  }
  footer {
    padding: var(--space-xs) var(--space-sm) var(--space-sm);
    border-top: 0.5px solid var(--hairline);
  }
</style>
