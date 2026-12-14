// Modèle de données : miroir de Models/Models.swift. Dates en millisecondes depuis 1970.

export type SemesterCode = 'S7' | 'S8' | 'S9' | 'S10';
export const SEMESTERS: SemesterCode[] = ['S7', 'S8', 'S9', 'S10'];
export const EXPECTED_ECTS = 30;
export const semesterLevel = (s: SemesterCode) => (s === 'S7' || s === 'S8' ? 'M1' : 'M2');

export type CourseTint = 'sage' | 'slate' | 'sand' | 'brick' | 'plum' | 'teal';
export const TINTS: { id: CourseTint; name: string; google: string }[] = [
  { id: 'sage', name: 'Sauge', google: '2' },
  { id: 'slate', name: 'Ardoise', google: '8' },
  { id: 'sand', name: 'Sable', google: '5' },
  { id: 'brick', name: 'Brique', google: '6' },
  { id: 'plum', name: 'Prune', google: '3' },
  { id: 'teal', name: 'Pétrole', google: '7' }
];
export const tintVar = (tint: CourseTint | null | undefined) => (tint ? `var(--tint-${tint})` : 'var(--ink-tertiary)');
export const tintSoft = (tint: CourseTint | null | undefined) =>
  tint ? `color-mix(in srgb, var(--tint-${tint}) 16%, transparent)` : 'var(--hover-fill)';

export type AssessmentKind = 'CC' | 'TP' | 'CT';
export const ASSESSMENT_KINDS: { id: AssessmentKind; name: string }[] = [
  { id: 'CC', name: 'Contrôle continu' },
  { id: 'TP', name: 'Travaux pratiques' },
  { id: 'CT', name: 'Contrôle terminal' }
];

export type AssignmentKind = 'TP' | 'Projet' | 'Examen' | 'Rendu' | 'Soutenance';
export const ASSIGNMENT_KINDS: AssignmentKind[] = ['TP', 'Projet', 'Examen', 'Rendu', 'Soutenance'];

export type Priority = 0 | 1 | 2;
export const PRIORITIES: { id: Priority; name: string }[] = [
  { id: 0, name: 'Basse' },
  { id: 1, name: 'Normale' },
  { id: 2, name: 'Haute' }
];

export type SyncState = 'localOnly' | 'pending' | 'synced' | 'failed';

export interface Assessment {
  kind: AssessmentKind;
  /** Pondération entre 0 et 1. */
  weight: number;
  /** Note sur 20. */
  grade: number | null;
}

export interface Course {
  id: string;
  code: string;
  title: string;
  teachers: string[];
  rooms: string[];
  ects: number;
  semester: SemesterCode;
  tint: CourseTint;
  createdAt: number;
  calendarKeywords: string[];
  vaultFolder: string | null;
  vaultIndexNote: string | null;
  moodleCourseId: number | null;
  assessments: Assessment[];
}

export interface Todo {
  id: string;
  courseId: string;
  title: string;
  isDone: boolean;
  createdAt: number;
  completedAt: number | null;
  dueDate: number | null;
}

export interface Assignment {
  id: string;
  courseId: string;
  title: string;
  kind: AssignmentKind;
  dueDate: number;
  priority: Priority;
  submitURL: string | null;
  instructions: string;
  isSubmitted: boolean;
  syncToCalendar: boolean;
  reminderMinutes: number;
  syncState: SyncState;
  googleEventID: string | null;
  googleCalendarID: string | null;
  lastSyncError: string | null;
  createdAt: number;
  updatedAt: number;
  moodleKey: string | null;
  moodleDueDate: number | null;
}

export interface CachedEvent {
  uid: string;
  source: string;
  calendarName: string;
  title: string;
  location: string;
  notes: string;
  start: number;
  end: number;
  isAllDay: boolean;
  courseCode: string | null;
}

export interface Tombstone {
  eventID: string;
  calendarID: string;
  createdAt: number;
}

export type FileStorage = 'vault' | 'local';
export type FileKind = 'pdf' | 'image' | 'other';
export type FileCategory = 'Cours' | 'Sujet TP' | 'Article' | 'Schéma' | 'Autre';
export const FILE_CATEGORIES: FileCategory[] = ['Cours', 'Sujet TP', 'Article', 'Schéma', 'Autre'];

export function guessCategory(fileName: string, kind: FileKind): FileCategory {
  const name = fileName.toLowerCase();
  if (kind === 'image') return 'Schéma';
  if (['tp', 'td', 'sujet', 'lab'].some((k) => name.includes(k))) return 'Sujet TP';
  if (['cours', 'cm', 'chap', 'slides'].some((k) => name.includes(k))) return 'Cours';
  if (['arxiv', 'paper', 'article', 'doi'].some((k) => name.includes(k))) return 'Article';
  return 'Autre';
}

export interface ImportedFile {
  id: string;
  courseId: string;
  fileName: string;
  relativePath: string;
  storage: FileStorage;
  kind: FileKind;
  category: FileCategory;
  byteSize: number;
  pageCount: number | null;
  importedAt: number;
}

export interface Settings {
  semester: SemesterCode;
  icsURL: string;
  googleTargetCalendarID: string | null;
  googleImportedCalendarIDs: string[];
  defaultReminderMinutes: number;
  syncByDefault: boolean;
  vaultPath: string | null;
  attachmentsFolder: string;
  moodleAutoImport: boolean;
  moodleImportedKeys: string[];
  /** Fichiers Moodle déjà téléchargés : url → nom local. */
  moodleDownloaded: Record<string, string>;
  moodleLastUndatedScan: number | null;
}

export interface Database {
  version: 1;
  courses: Course[];
  todos: Todo[];
  assignments: Assignment[];
  events: CachedEvent[];
  tombstones: Tombstone[];
  files: ImportedFile[];
  settings: Settings;
}

export function emptyDatabase(): Database {
  return {
    version: 1,
    courses: [],
    todos: [],
    assignments: [],
    events: [],
    tombstones: [],
    files: [],
    settings: {
      semester: 'S7',
      icsURL: '',
      googleTargetCalendarID: null,
      googleImportedCalendarIDs: [],
      defaultReminderMinutes: 1440,
      syncByDefault: true,
      vaultPath: null,
      attachmentsFolder: 'Attachments/CHPS',
      moodleAutoImport: true,
      moodleImportedKeys: [],
      moodleDownloaded: {},
      moodleLastUndatedScan: null
    }
  };
}

export const uid = () => crypto.randomUUID();

export function newAssignment(fields: Partial<Assignment> & Pick<Assignment, 'courseId' | 'title' | 'dueDate'>): Assignment {
  const now = Date.now();
  const sync = fields.syncToCalendar ?? false;
  return {
    id: uid(),
    kind: 'Rendu',
    priority: 1,
    submitURL: null,
    instructions: '',
    isSubmitted: false,
    syncToCalendar: sync,
    reminderMinutes: 1440,
    syncState: sync ? 'pending' : 'localOnly',
    googleEventID: null,
    googleCalendarID: null,
    lastSyncError: null,
    createdAt: now,
    updatedAt: now,
    moodleKey: null,
    moodleDueDate: null,
    ...fields
  };
}

export const REMINDER_OPTIONS: { minutes: number; name: string }[] = [
  { minutes: 0, name: 'Aucun' },
  { minutes: 15, name: '15 min avant' },
  { minutes: 60, name: '1 h avant' },
  { minutes: 180, name: '3 h avant' },
  { minutes: 1440, name: '1 jour avant' },
  { minutes: 2880, name: '2 jours avant' },
  { minutes: 10_080, name: '1 semaine avant' }
];
