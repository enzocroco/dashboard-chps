<script lang="ts">
  // Création / modification d'un devoir.
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import PillPicker from '$lib/components/ui/PillPicker.svelte';
  import { addDays, at, fromInputValue, startOfDay, toInputValue } from '$lib/dates';
  import { ASSIGNMENT_KINDS, PRIORITIES, REMINDER_OPTIONS, newAssignment, type AssignmentKind, type Priority } from '$lib/model';
  import { db, sortedCourses } from '$lib/stores/db.svelte';
  import { isAssignmentLink, router, type AssignmentEditorRequest } from '$lib/stores/router.svelte';
  import { sync } from '$lib/stores/sync.svelte';
  import { confirmAction } from '$lib/confirm';

  let { request }: { request: AssignmentEditorRequest } = $props();
  const existing = db.assignments.find((a) => a.id === request.assignmentId) ?? null;
  const courses = sortedCourses();
  // svelte-ignore state_referenced_locally
  const defaultCourse = request.courseId ?? router.openCourseId ?? courses.find((c) => c.semester === router.semester)?.id ?? courses[0]?.id ?? null;

  let title = $state(existing?.title ?? '');
  let courseId: string | null = $state(existing?.courseId ?? defaultCourse);
  let due = $state(toInputValue(existing?.dueDate ?? at(addDays(startOfDay(Date.now()), 7), 23, 59)));
  let kind: AssignmentKind = $state(existing?.kind ?? 'TP');
  let priority: Priority = $state(existing?.priority ?? 1);
  let link = $state(existing?.submitURL ?? '');
  let instructions = $state(existing?.instructions ?? '');
  let syncToCalendar = $state(existing?.syncToCalendar ?? db.settings.syncByDefault);
  let reminder = $state(existing?.reminderMinutes ?? db.settings.defaultReminderMinutes);

  const dueDate = $derived(fromInputValue(due));
  const valid = $derived(title.trim() !== '' && courseId !== null && dueDate !== null);
  const priorityOption = $derived(PRIORITIES.find((p) => p.id === priority)!);
  const close = () => (router.assignmentEditor = null);

  function save() {
    if (!valid || dueDate === null || courseId === null) return;
    const fields = {
      title: title.trim(),
      courseId,
      dueDate,
      kind,
      priority,
      submitURL: link.trim() || null,
      instructions: instructions.trim(),
      syncToCalendar,
      reminderMinutes: reminder
    };
    if (existing) {
      Object.assign(existing, fields);
      sync.assignmentDidChange(existing);
    } else {
      db.assignments.push(newAssignment(fields));
      sync.assignmentDidChange(db.assignments[db.assignments.length - 1]);
    }
    close();
  }

  async function remove() {
    if (!existing || !(await confirmAction(`Supprimer « ${existing.title} » ?`))) return;
    sync.assignmentWillBeDeleted(existing);
    db.assignments = db.assignments.filter((a) => a.id !== existing.id);
    close();
  }

  function onkeydown(event: KeyboardEvent) {
    if ((event.ctrlKey || event.metaKey) && event.key === 'Enter') {
      event.preventDefault();
      save();
    }
  }
</script>

<Sheet label={existing ? 'Modifier le devoir' : 'Nouveau devoir'} width={560} onclose={close}>
  {#if courses.length === 0}
    <div class="sheet-head"><h2 class="t-title">Nouveau devoir</h2></div>
    <div class="sheet-body"><p class="t-body ink-2">Crée d'abord une UE : chaque devoir est rattaché à une matière.</p></div>
    <div class="sheet-foot">
      <span class="spacer"></span>
      <button class="btn secondary" onclick={close}>Annuler</button>
      <button class="btn primary" onclick={() => { close(); router.newCourse(); }}>Créer une UE</button>
    </div>
  {:else}
    <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
    <form
      class="contents"
      {onkeydown}
      onsubmit={(e) => {
        e.preventDefault();
        save();
      }}
    >
      <div class="sheet-head"><h2 class="t-title">{existing ? 'Modifier le devoir' : 'Nouveau devoir'}</h2></div>
      <div class="sheet-body">
        <input class="field title" placeholder="TP 3 — Produit matrice-vecteur distribué" bind:value={title} aria-label="Titre" />
        <div class="form-grid">
          <label class="form-row">
            <span class="label">UE</span>
            <select class="field" bind:value={courseId}>
              {#each courses as course (course.id)}<option value={course.id}>{course.code} — {course.title}</option>{/each}
            </select>
          </label>
          <label class="form-row">
            <span class="label">Échéance</span>
            <input class="field num" type="datetime-local" bind:value={due} />
          </label>
          <div class="form-row wide">
            <span class="label">Type</span>
            <PillPicker options={ASSIGNMENT_KINDS} bind:value={kind} small />
          </div>
          <div class="form-row wide">
            <span class="label">Priorité</span>
            <PillPicker options={PRIORITIES} value={priorityOption} label={(p) => p.name} small onchange={(p) => (priority = p.id)} />
          </div>
          <label class="form-row wide">
            <span class="label">Lien de rendu</span>
            <input class="field" placeholder="https://cours.univ-reims.fr/… ou dépôt Git" bind:value={link} />
            {#if isAssignmentLink(link)}<span class="form-hint">Devoir Moodle : tu pourras déposer tes fichiers depuis la liste des devoirs.</span>{/if}
          </label>
          <label class="form-row wide">
            <span class="label">Consignes</span>
            <textarea class="field" rows="4" placeholder="Rendu attendu, contraintes, barème…" bind:value={instructions}></textarea>
          </label>
          <label class="toggle">
            <input type="checkbox" bind:checked={syncToCalendar} />
            <span class="t-body">Ajouter à Google Calendar</span>
          </label>
          <label class="form-row">
            <span class="label">Rappel</span>
            <select class="field" bind:value={reminder} disabled={!syncToCalendar}>
              {#each REMINDER_OPTIONS as option (option.minutes)}<option value={option.minutes}>{option.name}</option>{/each}
            </select>
          </label>
          {#if syncToCalendar && !sync.isSignedIn}
            <p class="form-hint wide">Google Calendar n'est pas connecté : le devoir sera envoyé dès la connexion (Réglages → Calendrier).</p>
          {/if}
        </div>
      </div>
      <div class="sheet-foot">
        {#if existing}<button type="button" class="btn danger small" onclick={remove}>Supprimer</button>{/if}
        <span class="spacer"></span>
        <button type="button" class="btn secondary" onclick={close}>Annuler</button>
        <button type="submit" class="btn primary" disabled={!valid}>{existing ? 'Enregistrer' : 'Créer'}</button>
      </div>
    </form>
  {/if}
</Sheet>

<style>
  .contents {
    display: flex;
    flex-direction: column;
    min-height: 0;
  }
  .title {
    height: 40px;
    font-size: 15px;
    font-weight: 600;
  }
  .toggle {
    align-self: end;
    height: 32px;
  }
  p {
    margin: 0;
  }
</style>
