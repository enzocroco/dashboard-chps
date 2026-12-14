// Métriques : portage de Models/CourseMetrics.swift et Features/Dashboard/DashboardSnapshot.swift.
import { addDays, DAY, HOUR, startOfDay, startOfWeek } from './dates';
import type { Assessment, Assignment, CachedEvent, Course, SemesterCode, Todo } from './model';
import { ASSESSMENT_KINDS } from './model';

export const openTodos = (todos: Todo[]) => todos.filter((t) => !t.isDone);

export function todoProgress(todos: Todo[]): number {
  if (todos.length === 0) return 0;
  return (todos.length - openTodos(todos).length) / todos.length;
}

export function upcomingAssignments(assignments: Assignment[], now = Date.now()): Assignment[] {
  return assignments.filter((a) => !a.isSubmitted && a.dueDate >= now).sort((a, b) => a.dueDate - b.dueDate);
}

export function sortedAssessments(course: Course): Assessment[] {
  const order = ASSESSMENT_KINDS.map((k) => k.id);
  return [...course.assessments].sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind));
}

/** Moyenne pondérée sur les évaluations déjà notées. */
export function provisionalAverage(course: Course): number | null {
  const graded = course.assessments.filter((a) => a.grade !== null && a.weight > 0);
  const total = graded.reduce((sum, a) => sum + a.weight, 0);
  if (total <= 0) return null;
  return graded.reduce((sum, a) => sum + (a.grade ?? 0) * a.weight, 0) / total;
}

export function isUrgent(assignment: Assignment, now = Date.now()): boolean {
  const remaining = assignment.dueDate - now;
  return remaining >= 0 && remaining < 48 * HOUR;
}

export function isTodoOverdue(todo: Todo, now = Date.now()): boolean {
  return !todo.isDone && todo.dueDate !== null && todo.dueDate < startOfDay(now);
}

export interface WorkloadDay {
  date: number;
  load: number;
  isToday: boolean;
  isPast: boolean;
}

export interface DashboardSnapshot {
  semesterCourses: Course[];
  nextAssignment: Assignment | null;
  assignmentsWithin7Days: number;
  openTodos: number;
  weekDone: number;
  weekTotal: number;
  todayTodos: Todo[];
  workload: WorkloadDay[][];
  semesterECTS: number;
  provisionalAverage: number | null;
  nextClass: CachedEvent | null;
}

export function dashboardSnapshot(
  courses: Course[],
  assignments: Assignment[],
  todos: Todo[],
  events: CachedEvent[],
  semester: SemesterCode,
  now = Date.now()
): DashboardSnapshot {
  const startOfToday = startOfDay(now);
  const endOfToday = addDays(startOfToday, 1);
  const semesterCourses = courses.filter((c) => c.semester === semester);
  const ids = new Set(semesterCourses.map((c) => c.id));
  const codes = new Set(semesterCourses.map((c) => c.code));
  const semesterAssignments = assignments.filter((a) => !a.isSubmitted && ids.has(a.courseId));
  const semesterTodos = todos.filter((t) => ids.has(t.courseId));
  const upcoming = semesterAssignments.filter((a) => a.dueDate >= now).sort((a, b) => a.dueDate - b.dueDate);
  const in7Days = now + 7 * DAY;
  const weekStart = startOfWeek(now);
  const weekEnd = addDays(weekStart, 7);
  const weekTodos = semesterTodos.filter((t) => t.dueDate !== null && t.dueDate >= weekStart && t.dueDate < weekEnd);

  const loadByDay = new Map<number, number>();
  const bump = (date: number) => {
    const day = startOfDay(date);
    loadByDay.set(day, (loadByDay.get(day) ?? 0) + 1);
  };
  semesterTodos.filter((t) => !t.isDone && t.dueDate !== null).forEach((t) => bump(t.dueDate!));
  semesterAssignments.forEach((a) => bump(a.dueDate));
  const workload = [0, 1, 2, 3].map((week) =>
    [0, 1, 2, 3, 4, 5, 6].map((day) => {
      const date = addDays(weekStart, week * 7 + day);
      return { date, load: loadByDay.get(date) ?? 0, isToday: date === startOfToday, isPast: date < startOfToday };
    })
  );

  const upcomingEvents = events.filter((e) => !e.isAllDay && e.end > now).sort((a, b) => a.start - b.start);
  const graded = semesterCourses
    .map((c) => ({ ects: c.ects, average: provisionalAverage(c) }))
    .filter((g): g is { ects: number; average: number } => g.average !== null);
  const gradedECTS = graded.reduce((sum, g) => sum + g.ects, 0);

  return {
    semesterCourses,
    nextAssignment: upcoming[0] ?? null,
    assignmentsWithin7Days: upcoming.filter((a) => a.dueDate <= in7Days).length,
    openTodos: semesterTodos.filter((t) => !t.isDone).length,
    weekDone: weekTodos.filter((t) => t.isDone).length,
    weekTotal: weekTodos.length,
    todayTodos: semesterTodos
      .filter((t) => !t.isDone && t.dueDate !== null && t.dueDate < endOfToday)
      .sort((a, b) => (a.dueDate ?? 0) - (b.dueDate ?? 0)),
    workload,
    semesterECTS: semesterCourses.reduce((sum, c) => sum + c.ects, 0),
    provisionalAverage: gradedECTS > 0 ? graded.reduce((sum, g) => sum + g.ects * g.average, 0) / gradedECTS : null,
    nextClass: upcomingEvents.find((e) => codes.has(e.courseCode ?? '')) ?? upcomingEvents[0] ?? null
  };
}

export const gradeText = (value: number) => value.toLocaleString('fr-FR', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

// MARK: Rattachement d'un événement à une UE (CourseMatcher)

export interface MatchCandidate {
  code: string;
  title: string;
  keywords: string[];
}

export function normalize(text: string): string {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().trim();
}

/** Codes canoniques : « CHPS0702 », « CHPS-702 », « chps 702 » → « CHPS702 ». */
export function codeKeys(text: string): string[] {
  return [...text.matchAll(/([A-Za-z]{2,})[\s\-_.]?(\d{2,})/g)].map((m) => m[1].toUpperCase() + String(parseInt(m[2], 10)));
}

export function matchCourse(text: string, candidates: MatchCandidate[]): string | null {
  const haystack = normalize(text);
  if (!haystack) return null;
  for (const c of candidates) {
    if (c.keywords.some((k) => k.trim() !== '' && haystack.includes(normalize(k)))) return c.code;
  }
  const inText = new Set(codeKeys(text));
  for (const c of candidates) {
    const key = codeKeys(c.code)[0];
    if (key && inText.has(key)) return c.code;
    if (haystack.includes(normalize(c.code))) return c.code;
  }
  for (const c of candidates) {
    const title = normalize(c.title);
    const head = title.split(/[—\-:(]/)[0].trim();
    if (head.length >= 6 && haystack.includes(head)) return c.code;
  }
  return null;
}
