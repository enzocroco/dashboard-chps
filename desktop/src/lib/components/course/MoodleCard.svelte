<script lang="ts">
  // Moodle dans la fiche UE : contenu du cours (téléchargement, dépôt) et notes.
  import { openUrl } from '@tauri-apps/plugin-opener';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Ellipsis from '@lucide/svelte/icons/ellipsis';
  import Download from '@lucide/svelte/icons/download';
  import Upload from '@lucide/svelte/icons/upload';
  import Check from '@lucide/svelte/icons/check';
  import Card from '../ui/Card.svelte';
  import PillPicker from '../ui/PillPicker.svelte';
  import Menu, { type MenuItem } from '../ui/Menu.svelte';
  import ModuleIcon from '../ModuleIcon.svelte';
  import { errorMessage, type MoodleGradeLine, type MoodleSection } from '$lib/api';
  import { gradeText } from '$lib/metrics';
  import type { Course } from '$lib/model';
  import { gradeOn20, isDownloadable, moduleType, moodle } from '$lib/stores/moodle.svelte';
  import { router } from '$lib/stores/router.svelte';

  let { course }: { course: Course } = $props();
  type Tab = 'Contenu' | 'Notes';
  let tab: Tab = $state('Contenu');
  let sections = $state<MoodleSection[] | null>(null);
  let grades = $state<MoodleGradeLine[] | null>(null);
  let error = $state<string | null>(null);
  let loading = $state(false);

  const moodleId = $derived(course.moodleCourseId);
  const moodleCourse = $derived(moodle.course(moodleId));
  const suggested = $derived(moodleId === null ? moodle.courses.map((c) => c).find((c) => moodle.suggestedCourse(c)?.id === course.id) ?? null : null);

  async function load(force = false) {
    if (moodleId === null) return;
    loading = true;
    error = null;
    try {
      if (tab === 'Contenu') sections = await moodle.contents(moodleId, force);
      else grades = await moodle.grades(moodleId);
    } catch (e) {
      error = errorMessage(e);
    } finally {
      loading = false;
    }
  }

  $effect(() => {
    void tab;
    void moodleId;
    if ((tab === 'Contenu' && sections === null) || (tab === 'Notes' && grades === null)) void load();
  });

  const linkItems = $derived<MenuItem[]>([
    ...moodle.courses.map((c) => ({
      label: c.fullName,
      checked: c.id === moodleId,
      action: () => {
        sections = null;
        grades = null;
        moodle.link(c.id, course);
      }
    }))
  ]);

  const menuItems = $derived<MenuItem[]>([
    { label: 'Ouvrir le cours dans Moodle', action: () => moodleCourse && openUrl(moodleCourse.viewUrl), disabled: !moodleCourse },
    { separator: true },
    {
      label: `Détacher de ${course.code}`,
      action: () => {
        moodle.link(null, course);
        sections = null;
        grades = null;
      }
    }
  ]);

  const visibleSections = $derived((sections ?? []).filter((s) => s.isVisible && (s.modules.length > 0 || s.title)));
  const isEmpty = $derived(visibleSections.every((s) => s.modules.length === 0));
</script>

{#if moodleId === null}
  <Card title="Moodle" subtitle="Aucun cours Moodle rattaché à {course.code}">
    {#snippet accessory()}
      <div class="tools">
        {#if suggested}
          <button class="btn secondary small" title="Rattacher « {suggested.fullName} »" onclick={() => moodle.link(suggested.id, course)}>
            → {suggested.shortName || suggested.fullName}
          </button>
        {/if}
        <Menu items={linkItems} label="Rattacher un cours Moodle" buttonClass="btn ghost small">
          {#snippet trigger()}Rattacher…{/snippet}
        </Menu>
      </div>
    {/snippet}
    <p class="t-body ink-2">Rattache le cours Moodle correspondant pour voir ses supports, ses devoirs et tes notes ici.</p>
  </Card>
{:else}
  <Card title="Moodle" subtitle={moodleCourse?.fullName ?? `Cours n° ${moodleId}`}>
    {#snippet accessory()}
      <div class="tools">
        <PillPicker options={['Contenu', 'Notes'] as Tab[]} bind:value={tab} small />
        <button class="icon-btn small" title="Actualiser depuis Moodle" aria-label="Actualiser" disabled={loading} onclick={() => load(true)}>
          <RefreshCw size={13} class={loading ? 'spin' : ''} />
        </button>
        <Menu items={menuItems} label="Options">{#snippet trigger()}<Ellipsis size={14} />{/snippet}</Menu>
      </div>
    {/snippet}

    {#if error}
      <p class="t-body accent">{error}</p>
    {:else if loading && ((tab === 'Contenu' && !sections) || (tab === 'Notes' && !grades))}
      <p class="t-body ink-3">Lecture de Moodle…</p>
    {:else if tab === 'Contenu' && sections}
      {#if isEmpty}
        <p class="t-body ink-2">Ce cours ne contient aucune activité.</p>
      {:else}
        <div class="sections">
          {#each visibleSections as section (section.id)}
            {#if section.modules.length}
              <div class="section" class:sub={section.isSubsection}>
                <p class="label">{section.title || 'Général'}</p>
                {#each section.modules.filter((m) => m.isVisible && m.module !== 'label') as module (module.id)}
                  {@const downloaded = moodle.isDownloaded(module.url)}
                  <div class="row module">
                    <span class="icon"><ModuleIcon module={module.module} /></span>
                    <span class="t-body truncate name">{module.name}</span>
                    <span class="t-caption ink-3">{moduleType(module.module)}</span>
                    {#if module.isCompleted}<span class="done" title="Terminé"><Check size={13} /></span>{/if}
                    <span class="on-hover actions">
                      {#if isDownloadable(module)}
                        <button class="icon-btn small" title="Télécharger dans {course.code}" aria-label="Télécharger" disabled={moodle.downloading.has(module.id)} onclick={() => moodle.download(module, course)}>
                          <Download size={13} />
                        </button>
                      {/if}
                      {#if module.module === 'assign' && module.url}
                        <button class="icon-btn small" title="Déposer des fichiers sur Moodle…" aria-label="Déposer" onclick={() => router.submitToMoodle(module.url, module.name)}>
                          <Upload size={13} />
                        </button>
                      {/if}
                      {#if module.url}
                        <button class="icon-btn small" title="Ouvrir dans Moodle" aria-label="Ouvrir dans Moodle" onclick={() => openUrl(module.url!)}>
                          <ExternalLink size={13} />
                        </button>
                      {/if}
                    </span>
                    {#if moodle.downloading.has(module.id)}
                      <span class="t-caption ink-3">Téléchargement…</span>
                    {:else if downloaded}
                      <span class="badge success">Téléchargé</span>
                    {/if}
                  </div>
                {/each}
              </div>
            {/if}
          {/each}
        </div>
      {/if}
    {:else if tab === 'Notes' && grades}
      {#if grades.length === 0}
        <p class="t-body ink-2">Aucune note affichée par Moodle pour ce cours.</p>
      {:else}
        <div class="grades">
          {#each grades as line (line.index)}
            {@const on20 = gradeOn20(line)}
            <div class="row grade">
              <span class="t-body truncate name" title={line.feedback ?? ''}>{line.name}</span>
              <span class="t-caption ink-3 num">{line.range ?? ''}</span>
              <span class="t-body-em num value">{line.grade}</span>
              <span class="t-caption ink-3 num on20">{on20 !== null && line.range ? `${gradeText(on20)}/20` : ''}</span>
            </div>
          {/each}
        </div>
      {/if}
    {/if}
  </Card>
{/if}

<style>
  p {
    margin: 0;
  }
  .tools {
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .sections {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    max-height: 520px;
    overflow: auto;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .section {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .section .label {
    padding: 0 var(--space-sm) 4px;
  }
  .section.sub {
    padding-left: var(--space-md);
  }
  .module,
  .grade {
    min-height: 36px;
    padding: 0 var(--space-sm);
  }
  .icon {
    width: 18px;
    display: grid;
    place-items: center;
    color: var(--ink-tertiary);
  }
  .name {
    flex: 1;
  }
  .done {
    color: var(--success);
    display: grid;
  }
  .actions {
    display: flex;
    gap: 2px;
  }
  .grades {
    display: flex;
    flex-direction: column;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .value {
    min-width: 56px;
    text-align: right;
  }
  .on20 {
    min-width: 56px;
    text-align: right;
  }
  :global(.spin) {
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
</style>
