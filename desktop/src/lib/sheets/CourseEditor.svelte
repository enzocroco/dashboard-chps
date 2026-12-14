<script lang="ts">
  // Création / modification d'une UE.
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import { ASSESSMENT_KINDS, SEMESTERS, TINTS, tintVar, uid, type AssessmentKind, type Course, type CourseTint, type SemesterCode } from '$lib/model';
  import { courseById, db, deleteCourse } from '$lib/stores/db.svelte';
  import { router } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';
  import { confirmAction } from '$lib/confirm';

  let { courseId }: { courseId: string | null } = $props();
  // Feuille montée pour une UE donnée : la valeur initiale suffit.
  // svelte-ignore state_referenced_locally
  const existing = courseById(courseId);

  const list = (values: string[]) => values.join(', ');
  const split = (text: string) =>
    text
      .split(',')
      .map((v) => v.trim())
      .filter(Boolean);

  let code = $state(existing?.code ?? '');
  let title = $state(existing?.title ?? '');
  let semester: SemesterCode = $state(existing?.semester ?? router.semester);
  let ects = $state(existing?.ects ?? 6);
  let tint: CourseTint = $state(existing?.tint ?? TINTS[db.courses.length % TINTS.length].id);
  let teachers = $state(list(existing?.teachers ?? []));
  let rooms = $state(list(existing?.rooms ?? []));
  let keywords = $state(list(existing?.calendarKeywords ?? []));
  let weights: Record<AssessmentKind, number> = $state(
    Object.fromEntries(
      ASSESSMENT_KINDS.map((k) => [k.id, Math.round((existing?.assessments.find((a) => a.kind === k.id)?.weight ?? (existing ? 0 : k.id === 'CT' ? 0.6 : k.id === 'CC' ? 0.4 : 0)) * 100)])
    ) as Record<AssessmentKind, number>
  );

  const total = $derived(Object.values(weights).reduce((s, w) => s + (Number(w) || 0), 0));
  const duplicate = $derived(db.courses.some((c) => c.id !== existing?.id && c.code.trim().toLowerCase() === code.trim().toLowerCase()));
  const valid = $derived(code.trim() !== '' && title.trim() !== '' && !duplicate && (total === 100 || total === 0));

  function save() {
    if (!valid) return;
    const assessments = ASSESSMENT_KINDS.map((k) => ({
      kind: k.id,
      weight: (Number(weights[k.id]) || 0) / 100,
      grade: existing?.assessments.find((a) => a.kind === k.id)?.grade ?? null
    })).filter((a) => a.weight > 0 || a.grade !== null);
    const fields = {
      code: code.trim(),
      title: title.trim(),
      semester,
      ects: Math.max(0, Math.round(Number(ects) || 0)),
      tint,
      teachers: split(teachers),
      rooms: split(rooms),
      calendarKeywords: split(keywords),
      assessments
    };
    if (existing) {
      Object.assign(existing, fields);
      sync.courseDidChange(existing);
      sync.rematchEvents();
    } else {
      const course: Course = { id: uid(), createdAt: Date.now(), vaultFolder: null, vaultIndexNote: null, moodleCourseId: null, ...fields };
      db.courses.push(course);
      if (course.semester !== router.semester) router.semester = course.semester;
      sync.rematchEvents();
    }
    router.courseEditor = null;
  }

  async function remove() {
    if (!existing) return;
    const ok = await confirmAction(`Supprimer l'UE ${existing.code} ?`, "Supprimer l'UE et ses tâches", 'Les tâches, devoirs et notes associés seront aussi supprimés.');
    if (!ok) return;
    for (const a of db.assignments.filter((a) => a.courseId === existing.id)) sync.assignmentWillBeDeleted(a);
    if (router.openCourseId === existing.id) router.closeCourse();
    deleteCourse(existing);
    router.courseEditor = null;
  }
</script>

<Sheet label={existing ? `Modifier ${existing.code}` : 'Nouvelle UE'} width={560} onclose={() => (router.courseEditor = null)}>
  <form
    class="contents"
    onsubmit={(e) => {
      e.preventDefault();
      save();
    }}
  >
    <div class="sheet-head"><h2 class="t-title">{existing ? `Modifier ${existing.code}` : 'Nouvelle UE'}</h2></div>
    <div class="sheet-body">
      <div class="form-grid">
        <label class="form-row">
          <span class="label">Code</span>
          <input class="field t-code" class:invalid={duplicate} placeholder="CHPS-701" bind:value={code} />
          {#if duplicate}<span class="form-hint accent">Ce code existe déjà.</span>{/if}
        </label>
        <div class="form-row">
          <span class="label">Semestre · ECTS</span>
          <div class="inline">
            <select class="field" bind:value={semester}>
              {#each SEMESTERS as s (s)}<option value={s}>{s}</option>{/each}
            </select>
            <input class="field num ects" type="number" min="0" max="30" step="1" bind:value={ects} aria-label="Crédits ECTS" />
          </div>
        </div>
        <label class="form-row wide">
          <span class="label">Intitulé</span>
          <input class="field" placeholder="Programmation parallèle" bind:value={title} />
        </label>
        <div class="form-row wide">
          <span class="label">Couleur</span>
          <div class="swatches" role="radiogroup" aria-label="Couleur">
            {#each TINTS as t (t.id)}
              <button
                type="button"
                class="swatch"
                class:active={tint === t.id}
                style:--c={tintVar(t.id)}
                role="radio"
                aria-checked={tint === t.id}
                aria-label={t.name}
                title={t.name}
                onclick={() => (tint = t.id)}
              ></button>
            {/each}
          </div>
        </div>
        <label class="form-row">
          <span class="label">Enseignant(s)</span>
          <input class="field" placeholder="Nom, Nom" bind:value={teachers} />
        </label>
        <label class="form-row">
          <span class="label">Salle(s)</span>
          <input class="field" placeholder="Moulin de la Housse" bind:value={rooms} />
        </label>
        <label class="form-row wide">
          <span class="label">Mots-clés emploi du temps</span>
          <input class="field" placeholder="Séparés par des virgules" bind:value={keywords} />
          <span class="form-hint">Rattachent les cours ADE / Google à cette UE quand leur titre ne contient pas le code.</span>
        </label>
        <div class="form-row wide">
          <span class="label">Modalités d'évaluation</span>
          <div class="weights">
            {#each ASSESSMENT_KINDS as k (k.id)}
              <label class="weight" title={k.name}>
                <span class="t-code">{k.id}</span>
                <span class="field small-field">
                  <input class="num" type="number" min="0" max="100" step="5" bind:value={weights[k.id]} aria-label="{k.name} en pourcentage" />
                  <span class="ink-3">%</span>
                </span>
              </label>
            {/each}
            <span class="t-caption num total" class:accent={total !== 100 && total !== 0} class:success={total === 100}>Total {total} %</span>
          </div>
        </div>
      </div>
    </div>
    <div class="sheet-foot">
      {#if existing}<button type="button" class="btn danger small" onclick={remove}>Supprimer l'UE</button>{/if}
      <span class="spacer"></span>
      <button type="button" class="btn secondary" onclick={() => (router.courseEditor = null)}>Annuler</button>
      <button type="submit" class="btn primary" disabled={!valid}>{existing ? 'Enregistrer' : "Créer l'UE"}</button>
    </div>
  </form>
</Sheet>

<style>
  .contents {
    display: flex;
    flex-direction: column;
    min-height: 0;
  }
  .inline {
    display: flex;
    gap: var(--space-xs);
  }
  .ects {
    width: 72px;
    flex-shrink: 0;
  }
  .swatches {
    display: flex;
    gap: var(--space-xs);
  }
  .swatch {
    width: 28px;
    height: 28px;
    border-radius: 50%;
    border: none;
    background: var(--c);
    box-shadow: 0 0 0 0 var(--surface), 0 0 0 0 var(--c);
    transition: box-shadow var(--spring-micro), transform var(--spring-micro);
  }
  .swatch:hover {
    transform: scale(1.06);
  }
  .swatch.active {
    box-shadow: 0 0 0 2px var(--surface), 0 0 0 4px var(--c);
  }
  .weights {
    display: flex;
    align-items: center;
    gap: var(--space-md);
  }
  .weight {
    display: flex;
    align-items: center;
    gap: var(--space-xs);
  }
  .small-field {
    width: 80px;
    gap: 4px;
  }
  .small-field input {
    text-align: right;
  }
  .total {
    margin-left: auto;
  }
</style>
