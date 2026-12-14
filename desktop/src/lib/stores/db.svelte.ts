// Base locale : un document JSON sauvegardé par le back-end (écriture atomique), réactif via les runes Svelte.
import { call, errorMessage } from '$lib/api';
import { emptyDatabase, type Assignment, type Course, type Database, type ImportedFile, type Todo } from '$lib/model';

export const db: Database = $state(emptyDatabase());

export const persistence = $state({ loaded: false, error: null as string | null });

let saveTimer: ReturnType<typeof setTimeout> | null = null;
let lastSaved = '';

export async function loadDatabase() {
  try {
    const raw = await call<string | null>('data_load');
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<Database>;
      const base = emptyDatabase();
      Object.assign(db, base, parsed, { settings: { ...base.settings, ...(parsed.settings ?? {}) } });
      lastSaved = raw;
    }
  } catch (error) {
    persistence.error = `Données illisibles : ${errorMessage(error)}`;
  }
  persistence.loaded = true;
  // Sauvegarde différée à chaque modification.
  $effect.root(() => {
    $effect(() => {
      const json = JSON.stringify(db);
      if (json === lastSaved) return;
      if (saveTimer) clearTimeout(saveTimer);
      saveTimer = setTimeout(() => void flush(json), 400);
    });
  });
  window.addEventListener('beforeunload', () => void flush(JSON.stringify($state.snapshot(db))));
}

async function flush(json: string) {
  if (json === lastSaved) return;
  try {
    await call('data_save', { json });
    lastSaved = json;
    persistence.error = null;
  } catch (error) {
    persistence.error = `Sauvegarde impossible : ${errorMessage(error)}`;
  }
}

// MARK: Requêtes

export const courseById = (id: string | null | undefined) => db.courses.find((c) => c.id === id) ?? null;
export const courseByCode = (code: string | null | undefined) => (code ? db.courses.find((c) => c.code === code) ?? null : null);
export const todosOf = (course: Course): Todo[] => db.todos.filter((t) => t.courseId === course.id);
export const assignmentsOf = (course: Course): Assignment[] => db.assignments.filter((a) => a.courseId === course.id);
export const filesOf = (course: Course): ImportedFile[] => db.files.filter((f) => f.courseId === course.id);

export function coursesOfSemester(semester: string): Course[] {
  return db.courses.filter((c) => c.semester === semester).sort((a, b) => a.code.localeCompare(b.code, 'fr', { numeric: true }));
}

export function sortedCourses(): Course[] {
  return [...db.courses].sort((a, b) => a.code.localeCompare(b.code, 'fr', { numeric: true }));
}

/** Suppression en cascade, comme `deleteRule: .cascade` de SwiftData. */
export function deleteCourse(course: Course) {
  db.todos = db.todos.filter((t) => t.courseId !== course.id);
  db.assignments = db.assignments.filter((a) => a.courseId !== course.id);
  db.files = db.files.filter((f) => f.courseId !== course.id);
  db.courses = db.courses.filter((c) => c.id !== course.id);
}
