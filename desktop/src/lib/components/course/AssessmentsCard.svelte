<script lang="ts">
  // Évaluations : saisie des notes sur 20 et moyenne provisoire pondérée (simulateur).
  import Card from '../ui/Card.svelte';
  import { gradeText, provisionalAverage, sortedAssessments } from '$lib/metrics';
  import { ASSESSMENT_KINDS, type Assessment, type Course } from '$lib/model';
  import { moodle } from '$lib/stores/moodle.svelte';

  let { course }: { course: Course } = $props();
  const assessments = $derived(sortedAssessments(course).filter((a) => a.weight > 0 || a.grade !== null));
  const average = $derived(provisionalAverage(course));
  const overview = $derived(course.moodleCourseId !== null ? moodle.overviewGrades[course.moodleCourseId] : undefined);

  /** Note nécessaire sur les évaluations restantes pour atteindre 10/20. */
  const needed = $derived.by(() => {
    const graded = course.assessments.filter((a) => a.grade !== null && a.weight > 0);
    const remaining = course.assessments.filter((a) => a.grade === null && a.weight > 0);
    const remainingWeight = remaining.reduce((s, a) => s + a.weight, 0);
    if (!graded.length || remainingWeight <= 0) return null;
    const total = graded.reduce((s, a) => s + a.weight, 0) + remainingWeight;
    const points = graded.reduce((s, a) => s + (a.grade ?? 0) * a.weight, 0);
    return (10 * total - points) / remainingWeight;
  });

  function setGrade(assessment: Assessment, raw: string) {
    const value = raw.trim().replace(',', '.');
    if (value === '') {
      assessment.grade = null;
      return;
    }
    const number = Number(value);
    if (!Number.isNaN(number)) assessment.grade = Math.min(Math.max(number, 0), 20);
  }

  const name = (kind: string) => ASSESSMENT_KINDS.find((k) => k.id === kind)?.name ?? kind;
</script>

<Card title="Évaluations" subtitle={average !== null ? `Moyenne provisoire ${gradeText(average)} / 20` : 'Saisis tes notes pour simuler ta moyenne'}>
  {#if assessments.length === 0}
    <p class="t-body ink-2">Aucune modalité définie. Ajoute-les depuis l'éditeur de l'UE.</p>
  {:else}
    <div class="rows">
      {#each assessments as assessment (assessment.kind)}
        <div class="grade-row">
          <span class="t-code" title={name(assessment.kind)}>{assessment.kind}</span>
          <span class="t-caption ink-3 num weight">{Math.round(assessment.weight * 100)} %</span>
          <label class="field grade" title="Note sur 20">
            <input
              class="num"
              inputmode="decimal"
              placeholder="—"
              value={assessment.grade === null ? '' : String(assessment.grade).replace('.', ',')}
              onchange={(e) => setGrade(assessment, e.currentTarget.value)}
              aria-label="Note {assessment.kind} sur 20"
            />
            <span class="t-caption ink-3">/20</span>
          </label>
        </div>
      {/each}
    </div>
    <div class="summary">
      <span class="t-metric-small num" class:success={average !== null && average >= 10} class:accent={average !== null && average < 10}>
        {average !== null ? gradeText(average) : '—'}
      </span>
      <span class="t-caption ink-3">
        {#if needed !== null}
          {needed <= 0 ? 'UE validée quelles que soient les notes restantes' : needed > 20 ? '10/20 hors d\'atteinte' : `${gradeText(needed)} requis sur le reste pour 10`}
        {:else}
          moyenne pondérée
        {/if}
      </span>
    </div>
  {/if}
  {#if overview && overview !== '-'}
    <p class="t-caption ink-3 num">Moodle · total du cours : {overview}</p>
  {/if}
</Card>

<style>
  p {
    margin: 0;
  }
  .rows {
    display: flex;
    flex-direction: column;
    gap: var(--space-xs);
  }
  .grade-row {
    display: flex;
    align-items: center;
    gap: var(--space-sm);
  }
  .weight {
    flex: 1;
  }
  .grade {
    width: 96px;
    height: 28px;
    gap: 4px;
  }
  .grade input {
    text-align: right;
  }
  .summary {
    display: flex;
    align-items: baseline;
    gap: var(--space-xs);
    padding-top: var(--space-xs);
    border-top: 0.5px solid var(--hairline);
  }
</style>
