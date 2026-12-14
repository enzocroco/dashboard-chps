<script lang="ts">
  import CalendarIcon from '@lucide/svelte/icons/calendar';
  import Plus from '@lucide/svelte/icons/plus';
  import Clock from '@lucide/svelte/icons/clock';
  import MapPin from '@lucide/svelte/icons/map-pin';
  import Card from '$lib/components/ui/Card.svelte';
  import ArcGauge from '$lib/components/ui/ArcGauge.svelte';
  import ProgressBar from '$lib/components/ui/ProgressBar.svelte';
  import WorkloadMatrix from '$lib/components/ui/WorkloadMatrix.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import EmptyState from '$lib/components/ui/EmptyState.svelte';
  import TodoRow from '$lib/components/TodoRow.svelte';
  import MailInboxCard from '$lib/components/dashboard/MailInboxCard.svelte';
  import MoodleActivityCard from '$lib/components/dashboard/MoodleActivityCard.svelte';
  import { gradedCount, grades } from '$lib/stores/grades.svelte';
  import { DAY, HOUR, dayMonthTime, monthYear, relativeDay, time, timeRange, weekdayLong } from '$lib/dates';
  import { dashboardSnapshot, gradeText, provisionalAverage, todoProgress, upcomingAssignments } from '$lib/metrics';
  import { EXPECTED_ECTS, semesterLevel, tintVar } from '$lib/model';
  import { courseByCode, courseById, db } from '$lib/stores/db.svelte';
  import { router, shortcut } from '$lib/stores/router.svelte';

  // Horloge : rafraîchit les comptes à rebours chaque minute.
  let now = $state(Date.now());
  $effect(() => {
    const timer = setInterval(() => (now = Date.now()), 30_000);
    return () => clearInterval(timer);
  });

  const snapshot = $derived(dashboardSnapshot(db.courses, db.assignments, db.todos, db.events, router.semester, now));
  const next = $derived(snapshot.nextAssignment);
  const nextCourse = $derived(next ? courseById(next.courseId) : null);
  const nextClassCourse = $derived(snapshot.nextClass ? courseByCode(snapshot.nextClass.courseCode) : null);
  const remaining = $derived(next ? Math.max(0, next.dueDate - now) : 0);
  const weekProgress = $derived(snapshot.weekTotal > 0 ? snapshot.weekDone / snapshot.weekTotal : 0);
  /** Moyenne THoR du semestre affiché, dès qu'au moins une note y est saisie. */
  const thorAverage = $derived.by(() => {
    const semester = grades.semester(router.semester);
    return semester && semester.units.some((u) => gradedCount(u) > 0) ? (semester.total?.grade ?? null) : null;
  });
</script>

<div class="scroll page">
  <header class="head">
    <div class="date">
      <span class="t-display num">{new Date(now).getDate()}</span>
      <div class="date-text">
        <span class="t-title">{weekdayLong(now)}</span>
        <span class="t-body ink-2">{monthYear(now)}</span>
      </div>
      <div class="sep"></div>
      <div class="date-text">
        <span class="t-body-em">{semesterLevel(router.semester)} · Semestre {router.semester}</span>
        <span class="t-caption ink-3 num">{snapshot.semesterCourses.length} UE · {snapshot.semesterECTS} ECTS</span>
      </div>
      {#if snapshot.nextClass}
        {@const event = snapshot.nextClass}
        <div class="sep"></div>
        <button class="next-class row" onclick={() => router.go('calendar')} title="Ouvrir le calendrier">
          <span class="bar" style:background={tintVar(nextClassCourse?.tint)}></span>
          <span class="date-text">
            <span class="t-caption ink-3 num">
              {event.start <= now ? 'En cours' : relativeDay(event.start)} · {timeRange(event.start, event.end)}
            </span>
            <span class="t-body-em truncate">{event.title}</span>
          </span>
        </button>
      {/if}
    </div>
    <div class="actions">
      <button class="btn secondary" onclick={() => router.go('calendar')}><CalendarIcon size={14} /> Calendrier</button>
      <button class="btn primary" onclick={() => router.newAssignment()} title={shortcut('N')}><Plus size={14} /> Nouveau devoir</button>
    </div>
  </header>

  {#if db.courses.length === 0}
    <div class="card welcome">
      <EmptyState
        title="Bienvenue dans ton compagnon CHPS"
        message="Commence par créer les UE de ton semestre : tâches, devoirs, notes et fichiers s'y rattachent. Tu peux aussi connecter Moodle, ton emploi du temps ADE et ton Vault Obsidian dans les Réglages."
      >
        {#snippet actions()}
          <button class="btn primary" onclick={() => router.newCourse()}><Plus size={14} /> Créer une UE</button>
          <button class="btn secondary" onclick={() => router.openSettings()}>Ouvrir les Réglages</button>
        {/snippet}
      </EmptyState>
    </div>
  {:else}
    <div class="grid top">
      <Card title="Prochain rendu">
        {#if next}
          <div class="deadline">
            <button class="plain-link" onclick={() => nextCourse && router.openCourse(nextCourse.id)} title="Ouvrir la fiche {nextCourse?.code}">
              {#if nextCourse}<CourseCode code={nextCourse.code} tint={nextCourse.tint} />{/if}
              <span class="t-caption ink-3">{next.kind}</span>
            </button>
            <p class="t-title clamp">{next.title}</p>
            <p class="t-caption ink-3 num">{dayMonthTime(next.dueDate)}</p>
          </div>
          <div class="countdown" class:urgent={remaining < 48 * HOUR}>
            <div><span class="t-metric num">{Math.floor(remaining / DAY)}</span><span class="t-caption ink-3"> j</span></div>
            <div><span class="t-metric num">{Math.floor((remaining % DAY) / HOUR)}</span><span class="t-caption ink-3"> h</span></div>
            <div><span class="t-metric num">{String(Math.floor((remaining % HOUR) / 60_000)).padStart(2, '0')}</span><span class="t-caption ink-3"> min</span></div>
          </div>
          <p class="t-caption ink-3 inline"><Clock size={12} /> Temps restant</p>
        {:else}
          <p class="t-body-em">Aucun rendu à venir</p>
          <p class="t-body ink-2">Les devoirs datés de ce semestre apparaîtront ici avec un compte à rebours.</p>
        {/if}
      </Card>

      <Card title="Cette semaine" subtitle="Tâches datées">
        <div class="gauge">
          <ArcGauge progress={weekProgress} size={168}>
            <div class="gauge-center">
              <span class="t-metric num">{snapshot.weekDone}<span class="t-metric-small ink-3">/{snapshot.weekTotal}</span></span>
              <span class="t-caption ink-3">{snapshot.weekTotal === 0 ? 'rien de daté' : 'terminées'}</span>
            </div>
          </ArcGauge>
        </div>
      </Card>

      <Card title="Semestre">
        <div class="metrics">
          <div class="metric">
            <span class="t-metric num">{snapshot.semesterECTS}<span class="t-metric-small ink-3">/{EXPECTED_ECTS}</span></span>
            <span class="t-caption ink-3">Crédits ECTS</span>
          </div>
          <div class="metric">
            <span class="t-metric num">{snapshot.openTodos}</span>
            <span class="t-caption ink-3">Tâches ouvertes</span>
          </div>
          <div class="metric">
            <span class="t-metric num" class:accent={snapshot.assignmentsWithin7Days > 0}>{snapshot.assignmentsWithin7Days}</span>
            <span class="t-caption ink-3">Rendus sous 7 jours</span>
          </div>
          {#if thorAverage !== null}
            <button class="metric plain-metric" title="Ouvrir les notes THoR" onclick={() => router.go('grades')}>
              <span class="t-metric num" class:accent={thorAverage < 10}>{gradeText(thorAverage)}</span>
              <span class="t-caption ink-3">Moyenne THoR</span>
            </button>
          {:else}
            <div class="metric">
              <span class="t-metric num">{snapshot.provisionalAverage !== null ? gradeText(snapshot.provisionalAverage) : '—'}</span>
              <span class="t-caption ink-3">Moyenne provisoire</span>
            </div>
          {/if}
        </div>
      </Card>
    </div>

    <div class="grid communication">
      <MailInboxCard />
      <MoodleActivityCard {now} />
    </div>

    <div class="grid middle">
      <Card title="Charge" subtitle="Échéances sur 4 semaines">
        {#snippet accessory()}
          <div class="legend">
            {#each [['var(--surface-sunken)', '0'], ['rgb(var(--accent-rgb) / 0.35)', '1'], ['rgb(var(--accent-rgb) / 0.65)', '2'], ['var(--accent)', '3+']] as [color, label] (label)}
              <span class="t-caption ink-3 num"><i style:background={color}></i>{label}</span>
            {/each}
          </div>
        {/snippet}
        <WorkloadMatrix weeks={snapshot.workload} dotSize={20} />
      </Card>

      <Card title="À faire aujourd'hui" subtitle="{snapshot.todayTodos.length} tâche{snapshot.todayTodos.length > 1 ? 's' : ''} · en retard comprises">
        {#if snapshot.todayTodos.length === 0}
          <p class="t-body-em">Rien d'urgent</p>
          <p class="t-body ink-2">Aucune tâche datée d'aujourd'hui ou en retard.</p>
        {:else}
          <div class="list">
            {#each snapshot.todayTodos.slice(0, 6) as todo (todo.id)}
              <TodoRow {todo} showsCourse />
            {/each}
            {#if snapshot.todayTodos.length > 6}
              <p class="t-caption ink-3 more num">+ {snapshot.todayTodos.length - 6} autres</p>
            {/if}
          </div>
        {/if}
      </Card>
    </div>

    <Card title="Progression par UE" subtitle="Tâches terminées · prochain rendu · moyenne provisoire">
      <div class="progress-list">
        {#each snapshot.semesterCourses as course (course.id)}
          {@const todos = db.todos.filter((t) => t.courseId === course.id)}
          {@const upcoming = upcomingAssignments(db.assignments.filter((a) => a.courseId === course.id), now)[0]}
          {@const average = provisionalAverage(course)}
          <button class="row progress-row" onclick={() => router.openCourse(course.id)}>
            <CourseCode code={course.code} tint={course.tint} />
            <span class="t-body truncate name">{course.title}</span>
            <span class="bar-cell"><ProgressBar progress={todoProgress(todos)} tint={tintVar(course.tint)} /></span>
            <span class="t-caption ink-3 num count">{todos.filter((t) => t.isDone).length}/{todos.length}</span>
            <span class="t-caption num next" class:accent={upcoming && upcoming.dueDate - now < 48 * HOUR}>
              {upcoming ? `${relativeDay(upcoming.dueDate)} · ${time(upcoming.dueDate)}` : '—'}
            </span>
            <span class="t-body-em num avg">{average !== null ? gradeText(average) : '—'}</span>
          </button>
        {:else}
          <p class="t-body ink-2">Aucune UE en {router.semester}.</p>
        {/each}
      </div>
    </Card>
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
  .head {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: var(--space-md);
    flex-wrap: wrap;
    margin-bottom: var(--space-xs);
  }
  .date {
    display: flex;
    align-items: center;
    gap: var(--space-md);
    min-width: 0;
  }
  .date-text {
    display: flex;
    flex-direction: column;
    gap: 2px;
    min-width: 0;
  }
  .sep {
    width: 0.5px;
    align-self: stretch;
    background: var(--hairline);
  }
  .next-class {
    gap: var(--space-xs);
    padding: var(--space-xxs) var(--space-xs);
    border: none;
    background: none;
    text-align: left;
    max-width: 280px;
  }
  .next-class .bar {
    width: 3px;
    align-self: stretch;
    border-radius: 2px;
  }
  .actions {
    display: flex;
    gap: var(--space-xs);
  }
  .grid {
    display: grid;
    gap: var(--space-md);
  }
  .top {
    grid-template-columns: 1.3fr 1fr 1.2fr;
  }
  .middle {
    grid-template-columns: auto 1fr;
  }
  .communication {
    grid-template-columns: minmax(0, 1fr) 416px;
    min-height: 272px;
  }
  .plain-metric {
    border: none;
    background: none;
    padding: 0;
    text-align: left;
    color: inherit;
  }
  @media (max-width: 1180px) {
    .top {
      grid-template-columns: 1fr 1fr;
    }
    .middle,
    .communication {
      grid-template-columns: 1fr;
    }
  }
  .welcome {
    padding: var(--space-xl);
  }
  .deadline {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .deadline p {
    margin: 0;
  }
  .clamp {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .plain-link {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
    border: none;
    background: none;
    padding: 0;
  }
  .countdown {
    display: flex;
    gap: var(--space-lg);
    margin-top: auto;
  }
  .countdown.urgent .t-metric {
    color: var(--accent);
  }
  .inline {
    display: flex;
    align-items: center;
    gap: 4px;
    margin: 0;
  }
  .gauge {
    display: grid;
    place-items: center;
    flex: 1;
  }
  .gauge-center {
    display: flex;
    flex-direction: column;
    align-items: center;
  }
  .metrics {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: var(--space-lg) var(--space-md);
  }
  .metric {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .legend {
    display: flex;
    gap: var(--space-sm);
  }
  .legend span {
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .legend i {
    width: 8px;
    height: 8px;
    border-radius: 50%;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .more {
    padding: 0 var(--space-sm);
    margin: 4px 0 0;
  }
  .progress-list {
    display: flex;
    flex-direction: column;
    margin: 0 calc(-1 * var(--space-sm));
  }
  .progress-row {
    height: 40px;
    padding: 0 var(--space-sm);
    border: none;
    background: none;
    text-align: left;
    display: grid;
    grid-template-columns: 96px minmax(120px, 1fr) minmax(80px, 200px) 48px 136px 48px;
    gap: var(--space-md);
  }
  .progress-row .count,
  .progress-row .next,
  .progress-row .avg {
    text-align: right;
  }
  .next {
    color: var(--ink-secondary);
  }
  p {
    margin: 0;
  }
</style>
