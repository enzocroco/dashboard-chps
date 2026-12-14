<script lang="ts">
  // Palette de commandes (Ctrl/⌘+K) : navigation, UE, devoirs, notes, fichiers et actions.
  import { fade, scale } from 'svelte/transition';
  import { backOut } from 'svelte/easing';
  import Search from '@lucide/svelte/icons/search';
  import CourseCode from './ui/CourseCode.svelte';
  import { relativeDay, time } from '$lib/dates';
  import { matchCourse } from '$lib/metrics';
  import { courseById, db, sortedCourses } from '$lib/stores/db.svelte';
  import { router, SECTIONS, shortcut } from '$lib/stores/router.svelte';
  import { mail } from '$lib/stores/mail.svelte';
  import { grades } from '$lib/stores/grades.svelte';
  import { sync } from '$lib/stores/sync.svelte';
  import { moodle } from '$lib/stores/moodle.svelte';
  import { vault } from '$lib/stores/vault.svelte';
  import type { CourseTint } from '$lib/model';

  interface Item {
    id: string;
    group: string;
    title: string;
    detail?: string;
    code?: { code: string; tint: CourseTint | null };
    hint?: string;
    keywords?: string;
    run: () => void;
  }

  let query = $state('');
  let active = $state(0);
  let input: HTMLInputElement | undefined = $state();
  let list: HTMLDivElement | undefined = $state();
  const close = () => (router.paletteOpen = false);

  const fold = (text: string) =>
    text
      .normalize('NFD')
      .replace(/\p{M}/gu, '')
      .toLowerCase();

  const items = $derived.by((): Item[] => {
    const all: Item[] = [];
    for (const section of SECTIONS)
      all.push({ id: `go:${section.id}`, group: 'Aller à', title: section.title, hint: shortcut(section.key), run: () => router.go(section.id) });
    all.push(
      { id: 'new:assignment', group: 'Actions', title: 'Nouveau devoir', hint: shortcut('N'), run: () => router.newAssignment(router.openCourseId) },
      { id: 'new:course', group: 'Actions', title: 'Nouvelle UE', hint: shortcut('N', true), run: () => router.newCourse() },
      { id: 'settings', group: 'Actions', title: 'Réglages', hint: shortcut(','), run: () => router.openSettings() }
    );
    if (sync.isSignedIn || db.settings.icsURL) all.push({ id: 'sync', group: 'Actions', title: 'Synchroniser les calendriers', run: () => void sync.syncNow() });
    if (moodle.isConnected) all.push({ id: 'moodle', group: 'Actions', title: 'Actualiser Moodle', run: () => void moodle.refresh() });
    if (vault.isConnected) all.push({ id: 'vault', group: 'Actions', title: 'Réindexer le Vault', run: () => void vault.reindex() });
    if (mail.isConnected) all.push({ id: 'mail:new', group: 'Actions', title: 'Nouveau message', run: () => mail.openCompose({ kind: 'new' }) });
    all.push({ id: 'grades', group: 'Actions', title: 'Relever les notes THoR', run: () => (router.go('grades'), grades.refresh()) });

    for (const course of sortedCourses())
      all.push({
        id: `course:${course.id}`,
        group: 'UE',
        title: course.title,
        detail: `${course.semester} · ${course.ects} ECTS`,
        code: { code: course.code, tint: course.tint },
        keywords: `${course.code} ${course.teachers.join(' ')}`,
        run: () => router.openCourse(course.id)
      });
    for (const a of [...db.assignments].filter((a) => !a.isSubmitted).sort((x, y) => x.dueDate - y.dueDate)) {
      const course = courseById(a.courseId);
      all.push({
        id: `assignment:${a.id}`,
        group: 'Devoirs',
        title: a.title,
        detail: `${a.kind} · ${relativeDay(a.dueDate)} ${time(a.dueDate)}`,
        code: course ? { code: course.code, tint: course.tint } : undefined,
        keywords: course?.code,
        run: () => router.editAssignment(a.id)
      });
    }
    if (query.trim()) {
      for (const note of vault.notes)
        all.push({ id: `note:${note.path}`, group: 'Notes', title: note.title, detail: note.path, keywords: note.tags.join(' '), run: () => router.openNote(note.path) });
      for (const file of db.files) {
        const course = courseById(file.courseId);
        all.push({
          id: `file:${file.id}`,
          group: 'Fichiers',
          title: file.fileName,
          detail: file.category,
          code: course ? { code: course.code, tint: course.tint } : undefined,
          keywords: course?.code,
          run: () => (router.preview = { fileId: file.id })
        });
      }
    }
    return all;
  });

  /** Tous les mots tapés doivent apparaître ; les débuts de titre passent devant. */
  const results = $derived.by(() => {
    const words = fold(query).split(/\s+/).filter(Boolean);
    if (!words.length) return items.filter((i) => i.group !== 'Devoirs' || items.indexOf(i) < 40).slice(0, 60);
    const scored: { item: Item; score: number }[] = [];
    for (const item of items) {
      const title = fold(item.title);
      const haystack = `${title} ${fold(item.detail ?? '')} ${fold(item.keywords ?? '')} ${fold(item.code?.code ?? '')}`;
      if (!words.every((w) => haystack.includes(w))) continue;
      let score = 0;
      if (title.startsWith(words[0])) score += 4;
      if (title.includes(words.join(' '))) score += 2;
      if (item.group === 'Aller à' || item.group === 'UE') score += 1;
      scored.push({ item, score });
    }
    return scored
      .sort((a, b) => b.score - a.score)
      .slice(0, 60)
      .map((s) => s.item);
  });

  const grouped = $derived.by(() => {
    const groups: { name: string; items: { item: Item; index: number }[] }[] = [];
    results.forEach((item, index) => {
      let group = groups.find((g) => g.name === item.group);
      if (!group) groups.push((group = { name: item.group, items: [] }));
      group.items.push({ item, index });
    });
    // L'ordre d'affichage suit les groupes : on renumérote pour la navigation clavier.
    let counter = 0;
    for (const group of groups) for (const entry of group.items) entry.index = counter++;
    return groups;
  });
  const flat = $derived(grouped.flatMap((g) => g.items.map((e) => e.item)));

  $effect(() => {
    void query;
    active = 0;
  });
  $effect(() => {
    queueMicrotask(() => input?.focus());
  });
  $effect(() => {
    list?.querySelector(`[data-index="${active}"]`)?.scrollIntoView({ block: 'nearest' });
  });

  // Recherche de code UE tapé tel quel (ex. « chps-801 ») : la fiche correspondante est proposée en premier.
  const exact = $derived.by(() => {
    if (!query.trim()) return null;
    const code = matchCourse(query.trim(), db.courses.map((c) => ({ code: c.code, title: c.title, keywords: c.calendarKeywords })));
    return code ? (db.courses.find((c) => c.code === code) ?? null) : null;
  });

  function run(item: Item | undefined) {
    if (!item) return;
    close();
    item.run();
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      close();
    } else if (event.key === 'ArrowDown') {
      event.preventDefault();
      active = Math.min(active + 1, flat.length - 1);
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      active = Math.max(active - 1, 0);
    } else if (event.key === 'Enter') {
      event.preventDefault();
      if (exact && flat.length === 0) {
        close();
        router.openCourse(exact.id);
      } else run(flat[active]);
    }
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="backdrop" transition:fade={{ duration: 120 }} onmousedown={(e) => e.target === e.currentTarget && close()} {onkeydown}>
  <div class="palette floating" role="dialog" aria-modal="true" aria-label="Palette de commandes" transition:scale={{ start: 0.97, duration: 260, easing: backOut, opacity: 0 }}>
    <label class="search">
      <Search size={16} class="ink-3" />
      <input
        bind:this={input}
        bind:value={query}
        placeholder="Rechercher une UE, un devoir, une note, un fichier ou une action"
        role="combobox"
        aria-expanded="true"
        aria-controls="palette-results"
        aria-activedescendant="palette-{active}"
      />
      <span class="keycap">Échap</span>
    </label>
    <div class="results" id="palette-results" role="listbox" bind:this={list}>
      {#if flat.length === 0}
        <p class="empty t-body ink-3">Aucun résultat pour « {query} ».</p>
      {/if}
      {#each grouped as group (group.name)}
        <p class="label group">{group.name}</p>
        {#each group.items as { item, index } (item.id)}
          <button
            id="palette-{index}"
            data-index={index}
            class="item"
            class:active={index === active}
            role="option"
            aria-selected={index === active}
            onmousemove={() => (active = index)}
            onclick={() => run(item)}
          >
            {#if item.code}<CourseCode code={item.code.code} tint={item.code.tint} />{/if}
            <span class="t-body truncate title">{item.title}</span>
            {#if item.detail}<span class="t-caption ink-3 truncate detail num">{item.detail}</span>{/if}
            {#if item.hint}<span class="keycap">{item.hint}</span>{/if}
          </button>
        {/each}
      {/each}
    </div>
    <div class="foot t-caption ink-3">
      <span><span class="keycap">↑</span><span class="keycap">↓</span> parcourir</span>
      <span><span class="keycap">↵</span> ouvrir</span>
    </div>
  </div>
</div>

<style>
  .backdrop {
    position: fixed;
    inset: 0;
    z-index: 70;
    display: flex;
    justify-content: center;
    align-items: flex-start;
    padding-top: 14vh;
    background: rgb(20 16 12 / 0.18);
  }
  .palette {
    width: min(640px, calc(100vw - 48px));
    max-height: 62vh;
    display: flex;
    flex-direction: column;
    overflow: hidden;
    border-radius: var(--radius-card);
    background: var(--surface);
    border: 0.5px solid var(--hairline);
  }
  .search {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    padding: var(--space-md) var(--space-lg);
    border-bottom: 0.5px solid var(--hairline);
  }
  .search input {
    flex: 1;
    border: none;
    outline: none;
    background: none;
    color: var(--ink);
    font: inherit;
    font-size: 15px;
  }
  .results {
    flex: 1;
    overflow: auto;
    padding: var(--space-xs);
  }
  .group {
    margin: var(--space-xs) var(--space-sm) 4px;
  }
  .item {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    width: 100%;
    min-height: 36px;
    padding: 0 var(--space-sm);
    border: none;
    border-radius: 10px;
    background: none;
    color: var(--ink);
    text-align: left;
  }
  .item.active {
    background: var(--accent-soft);
  }
  .title {
    flex: 0 1 auto;
  }
  .detail {
    flex: 1;
    min-width: 0;
  }
  .empty {
    margin: 0;
    padding: var(--space-lg);
    text-align: center;
  }
  .foot {
    display: flex;
    gap: var(--space-md);
    padding: var(--space-xs) var(--space-lg);
    border-top: 0.5px solid var(--hairline);
    background: var(--surface-sunken);
  }
  .foot span {
    display: flex;
    align-items: center;
    gap: 4px;
  }
</style>
