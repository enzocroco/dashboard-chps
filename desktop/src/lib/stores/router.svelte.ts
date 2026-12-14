// Navigation et feuilles modales : portage de App/AppRouter.swift.
import { db } from './db.svelte';
import { mail } from './mail.svelte';
import type { SemesterCode } from '$lib/model';

export type Section = 'dashboard' | 'courses' | 'assignments' | 'calendar' | 'library' | 'moodle' | 'mail' | 'grades';

export const SECTIONS: { id: Section; title: string; key: string }[] = [
  { id: 'dashboard', title: 'Tableau de bord', key: '1' },
  { id: 'courses', title: 'Matières', key: '2' },
  { id: 'assignments', title: 'Devoirs', key: '3' },
  { id: 'calendar', title: 'Calendrier', key: '4' },
  { id: 'library', title: 'Bibliothèque', key: '5' },
  { id: 'moodle', title: 'Moodle', key: '6' },
  { id: 'mail', title: 'Mails', key: '7' },
  { id: 'grades', title: 'Notes', key: '8' }
];

/** Ctrl sur Windows/Linux, ⌘ sur macOS. */
export const isMac = typeof navigator !== 'undefined' && /Mac/i.test(navigator.platform);
export const MOD = isMac ? '⌘' : 'Ctrl+';
export const shortcut = (key: string, shift = false) => (isMac ? `${shift ? '⇧' : ''}⌘${key}` : `Ctrl+${shift ? 'Maj+' : ''}${key}`);

export type LibraryMode = 'files' | 'notes';

export interface AssignmentEditorRequest {
  assignmentId: string | null;
  courseId: string | null;
}

export interface PreviewRequest {
  fileId: string;
}

class Router {
  section: Section = $state('dashboard');
  openCourseId: string | null = $state(null);
  paletteOpen = $state(false);
  settingsOpen = $state(false);
  settingsTab: 'general' | 'calendar' | 'vault' | 'moodle' = $state('general');
  courseEditor: { courseId: string | null } | null = $state(null);
  assignmentEditor: AssignmentEditorRequest | null = $state(null);
  noteEditor: { path: string; startEditing: boolean } | null = $state(null);
  preview: PreviewRequest | null = $state(null);
  moodleSubmission: { link: string; title: string } | null = $state(null);
  libraryMode: LibraryMode = $state('files');
  libraryCourseId: string | null = $state(null);
  toast: { message: string; id: number } | null = $state(null);

  get semester(): SemesterCode {
    return db.settings.semester;
  }
  set semester(value: SemesterCode) {
    db.settings.semester = value;
  }

  get hasSheet() {
    return !!(this.courseEditor || this.assignmentEditor || this.noteEditor || this.preview || this.moodleSubmission || this.settingsOpen || mail.compose);
  }

  go(section: Section) {
    this.section = section;
    this.openCourseId = null;
  }

  openCourse(courseId: string) {
    const course = db.courses.find((c) => c.id === courseId);
    if (!course) return;
    this.semester = course.semester;
    this.section = 'courses';
    this.openCourseId = courseId;
  }

  openCourseByCode(code: string) {
    const course = db.courses.find((c) => c.code === code);
    if (course) this.openCourse(course.id);
  }

  closeCourse() {
    this.openCourseId = null;
  }

  openLibrary(mode: LibraryMode, courseId: string | null = null) {
    this.libraryMode = mode;
    this.libraryCourseId = courseId;
    this.go('library');
  }

  newCourse() {
    this.courseEditor = { courseId: null };
  }

  editCourse(courseId: string) {
    this.courseEditor = { courseId };
  }

  newAssignment(courseId: string | null = null) {
    this.assignmentEditor = { assignmentId: null, courseId: courseId ?? this.openCourseId };
  }

  editAssignment(assignmentId: string) {
    this.assignmentEditor = { assignmentId, courseId: null };
  }

  openNote(path: string, startEditing = false) {
    this.noteEditor = { path, startEditing };
  }

  openSettings(tab: Router['settingsTab'] = 'general') {
    this.settingsTab = tab;
    this.settingsOpen = true;
  }

  submitToMoodle(link: string | null, title: string) {
    if (link && isAssignmentLink(link)) this.moodleSubmission = { link, title };
  }

  announce(message: string) {
    this.toast = { message, id: Date.now() };
  }
}

export const router = new Router();

export function isAssignmentLink(link: string | null | undefined): boolean {
  if (!link) return false;
  try {
    const url = new URL(link);
    const id = Number(url.searchParams.get('id'));
    return url.protocol === 'https:' && url.host === 'cours.univ-reims.fr' && url.pathname === '/mod/assign/view.php' && id > 0;
  } catch {
    return false;
  }
}
