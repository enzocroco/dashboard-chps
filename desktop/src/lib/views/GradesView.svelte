<script lang="ts">
  // Section Notes (Ctrl+8) : notes provisoires de THoR, relevées via eduVPN le temps strictement nécessaire.
  // Portage de Features/Grades/GradesView.swift.
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import ArrowUpRight from '@lucide/svelte/icons/arrow-up-right';
  import ListOrdered from '@lucide/svelte/icons/list-ordered';
  import ShieldCheck from '@lucide/svelte/icons/shield-check';
  import ShieldAlert from '@lucide/svelte/icons/shield-alert';
  import Sparkles from '@lucide/svelte/icons/sparkles';
  import TriangleAlert from '@lucide/svelte/icons/triangle-alert';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import type { ThorResult, ThorSemester, ThorUnit } from '$lib/api';
  import { relativeDay, time } from '$lib/dates';
  import { gradeText } from '$lib/metrics';
  import { db } from '$lib/stores/db.svelte';
  import { gradedCount, grades, semesterCode, unitMatches } from '$lib/stores/grades.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  let semesterName: string | null = $state(null);
  const semesters = $derived(grades.snapshot?.semesters ?? []);
  const selected = $derived(
    semesters.find((s) => s.name === semesterName) ?? semesters.find((s) => semesterCode(s.name) === router.semester) ?? semesters[0] ?? null
  );
  const fetchedAt = $derived(grades.snapshot ? grades.snapshot.fetchedAt * 1000 : null);

  const courseFor = (unit: ThorUnit) => db.courses.find((c) => unitMatches(unit, c)) ?? null;

  function onkeydown(event: KeyboardEvent) {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'r' && !router.hasSheet && router.section === 'grades') {
      event.preventDefault();
      grades.refresh();
    }
  }

  function summary(semester: ThorSemester) {
    const graded = semester.units.reduce((n, u) => n + gradedCount(u), 0);
    const exams = semester.units.reduce((n, u) => n + u.exams.filter((e) => e.results[0] != null).length, 0);
    const ects = semester.units.reduce((n, u) => n + (u.ects ?? 0), 0);
    const total = semester.total;
    return [
      {
        title: 'Moyenne du semestre',
        value: graded > 0 && total?.grade != null ? `${gradeText(total.grade)} / 20` : '—',
        detail: total ? (total.note == null && total.grade != null ? 'définitive' : `partielle · ${total.note ?? 'notes manquantes'}`) : ''
      },
      {
        title: 'Points',
        value: total?.points != null ? `${gradeText(total.points)} / ${Math.round(total.maxPoints ?? 0)}` : '—',
        detail: 'barème THoR'
      },
      { title: 'Épreuves notées', value: `${graded} / ${exams}`, detail: 'session 1' },
      { title: 'Crédits', value: `${ects} ECTS`, detail: `${semester.units.length} UE` }
    ];
  }

  const cellText = (result: ThorResult) => (!result.text || result.text === '-' ? '—' : result.text);
</script>

<svelte:window {onkeydown} />

<div class="scroll page">
  <div class="content">
    <header>
      <div>
        <h1 class="t-page-title">Notes</h1>
        <p class="t-body ink-2 num">
          {#if fetchedAt}
            THoR · relevé {relativeDay(fetchedAt).toLowerCase()} à {time(fetchedAt)} · notes provisoires, non officielles
          {:else}
            THoR · thor.univ-reims.fr, accessible via eduVPN
          {/if}
        </p>
      </div>
      <button class="btn primary" disabled={grades.isBusy} title="Relever les notes ({shortcut('R')}) : passe par eduVPN seulement si THoR n'est pas joignable" onclick={() => grades.refresh()}>
        <RefreshCw size={14} class={grades.isBusy ? 'spin' : ''} /> Actualiser
      </button>
    </header>

    <!-- État du relevé -->
    {#if grades.phase.kind === 'idle'}
      {#if grades.vpnNote}
        <div class="banner"><ShieldCheck size={16} class="success" /><span class="t-body">{grades.vpnNote}</span></div>
      {:else if grades.lastNewGrades.length}
        <div class="banner">
          <Sparkles size={16} class="accent" />
          <span class="t-body">
            {grades.lastNewGrades.length === 1 ? '1 nouvelle note depuis le dernier relevé.' : `${grades.lastNewGrades.length} nouvelles notes depuis le dernier relevé.`}
          </span>
        </div>
      {/if}
    {:else if grades.phase.kind === 'checking' || grades.phase.kind === 'fetching'}
      <div class="banner">
        <RefreshCw size={14} class="spin ink-3" />
        <span class="t-body ink-2">{grades.phase.kind === 'checking' ? 'Recherche de THoR sur le réseau…' : 'Lecture des notes sur THoR…'}</span>
      </div>
    {:else if grades.phase.kind === 'waitingForVPN'}
      <div class="vpn">
        <ShieldAlert size={24} strokeWidth={1.5} class="accent" />
        <div class="vpn-text">
          <p class="t-card-title">{grades.isEduVPNInstalled ? 'Clique sur « Connecter » dans eduVPN' : 'Connecte-toi au VPN de l’URCA'}</p>
          <p class="t-body ink-2">
            {#if grades.isEduVPNInstalled}
              eduVPN ne peut pas être démarré par une autre app. Dès que THoR répond, les notes sont lues ; tu pourras ensuite couper le VPN.
            {:else}
              eduVPN n'a pas été trouvé sur cet ordinateur (eduvpn.org). Ouvre ta connexion VPN URCA : les notes sont lues dès que THoR répond.
            {/if}
          </p>
        </div>
        <RefreshCw size={14} class="spin ink-3" />
        {#if grades.isEduVPNInstalled}<button class="btn secondary small" onclick={() => grades.openEduVPN()}>Rouvrir eduVPN</button>{/if}
        <button class="btn ghost small" onclick={() => grades.cancel()}>Annuler</button>
      </div>
    {:else if grades.phase.kind === 'failed'}
      <div class="banner">
        <TriangleAlert size={16} class="accent" />
        <span class="t-body grow">{grades.phase.message}</span>
        <button class="btn secondary small" onclick={() => grades.refresh()}>Réessayer</button>
      </div>
    {/if}

    {#if selected}
      {#if semesters.length > 1}
        <PillPicker options={semesters.map((s) => s.name)} value={selected.name} onchange={(name) => (semesterName = name)} />
      {/if}

      <div class="metrics">
        {#each summary(selected) as metric (metric.title)}
          <div class="card metric">
            <span class="label">{metric.title}</span>
            <span class="t-metric-small num truncate">{metric.value}</span>
            <span class="t-caption ink-3 truncate">{metric.detail}</span>
          </div>
        {/each}
      </div>

      <div class="units">
        {#each selected.units as unit (unit.code)}
          {@const course = courseFor(unit)}
          {@const first = unit.totals[0]}
          <section class="card unit">
            <div class="unit-head">
              {#if course}
                <CourseCode code={course.code} tint={course.tint} />
              {:else}
                <span class="t-code ink-2">{unit.code}</span>
              {/if}
              <span class="t-card-title truncate grow">{unit.title}</span>
              {#if unit.ects != null}<span class="badge num">{unit.ects} ECTS</span>{/if}
              {#if first}
                <span class="total" title={first.text + (first.note ? ` · ${first.note}` : '')}>
                  {#if gradedCount(unit) > 0 && first.grade != null}
                    <span class="t-metric-small num" class:accent={first.grade < 10}>{gradeText(first.grade)}</span>
                    <span class="t-caption ink-3">/ 20</span>
                    {#if !(first.note == null && first.grade != null)}<span class="badge">partielle</span>{/if}
                  {:else}
                    <span class="t-caption ink-3">Pas encore de note</span>
                  {/if}
                </span>
              {/if}
              {#if course}
                <button class="icon-btn small open" title="Ouvrir la fiche {course.code}" aria-label="Ouvrir la fiche {course.code}" onclick={() => router.openCourse(course.id)}>
                  <ArrowUpRight size={14} />
                </button>
              {/if}
            </div>
            <div class="grid" style:grid-template-columns="minmax(160px, 1fr) repeat({unit.sessions.length}, minmax(96px, auto))">
              <span class="label">Épreuve</span>
              {#each unit.sessions as session, i (i)}<span class="label right">{session}</span>{/each}
              {#each unit.exams as exam, e (e)}
                <span class="t-body">{exam.name}</span>
                {#each unit.sessions as _, i (i)}
                  {@const result = exam.results[i]}
                  <span class="cell num">
                    {#if result}
                      {#if result.grade != null}
                        <span class="t-body-em" class:accent={result.grade < 10}>{gradeText(result.grade)}</span>
                      {:else}
                        <span class="t-body ink-3">{cellText(result)}</span>
                      {/if}
                      {#if result.weight != null}<span class="t-caption ink-3 weight">{Math.round(result.weight)} %</span>{/if}
                    {/if}
                  </span>
                {/each}
              {/each}
            </div>
          </section>
        {/each}
      </div>
    {:else if !grades.isBusy}
      <div class="card">
        <EmptyState
          title="Aucune note relevée"
          message="THoR n'est joignable que par le VPN de l'URCA. « Actualiser » ouvre eduVPN : clique sur Connecter, l'app lit tes notes. Elles restent ensuite consultables hors VPN."
        >
          {#snippet icon()}<ListOrdered size={22} strokeWidth={1.5} />{/snippet}
          {#snippet actions()}<button class="btn accent" onclick={() => grades.refresh()}>Relever mes notes</button>{/snippet}
        </EmptyState>
      </div>
    {/if}
  </div>
</div>

<style>
  .page {
    height: 100%;
    padding: var(--space-xxl);
  }
  .content {
    max-width: 1080px;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: var(--space-xl);
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-md);
  }
  h1,
  p {
    margin: 0;
  }
  header p {
    margin-top: 4px;
  }
  .banner {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    min-height: 44px;
    padding: var(--space-xs) var(--space-md);
    border-radius: var(--radius-field);
    background: var(--surface-sunken);
  }
  .grow {
    flex: 1;
    min-width: 0;
  }
  .vpn {
    display: flex;
    align-items: flex-start;
    gap: var(--space-md);
    padding: var(--space-lg);
    border-radius: var(--radius-card);
    background: color-mix(in srgb, var(--accent-soft) 50%, transparent);
    border: 0.5px solid rgb(var(--accent-rgb) / 0.3);
  }
  .vpn-text {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .metrics {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: var(--space-md);
  }
  .metric {
    display: flex;
    flex-direction: column;
    gap: 4px;
    padding: var(--space-lg);
    min-width: 0;
  }
  .units {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
  }
  .unit {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    padding: var(--space-lg);
    transition: background-color var(--spring-micro);
  }
  .unit:hover {
    background: var(--surface-raised);
  }
  .unit-head {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
    min-width: 0;
  }
  .total {
    display: flex;
    align-items: baseline;
    gap: 4px;
    flex-shrink: 0;
  }
  .open {
    opacity: 0;
    transition: opacity var(--spring-micro);
  }
  .unit:hover .open,
  .open:focus-visible {
    opacity: 1;
  }
  .grid {
    display: grid;
    gap: var(--space-xs) var(--space-lg);
    align-items: baseline;
  }
  .right,
  .cell {
    text-align: right;
  }
  .cell {
    display: flex;
    justify-content: flex-end;
    align-items: baseline;
    gap: var(--space-xs);
  }
  .weight {
    min-width: 36px;
    text-align: right;
  }
</style>
