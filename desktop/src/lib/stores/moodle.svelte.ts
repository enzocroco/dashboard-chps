// Moodle URCA : portage de Services/Moodle/MoodleService.swift. Le réseau et le CAS sont côté Rust.
import {
  call,
  errorKind,
  errorMessage,
  type DownloadedFile,
  type MoodleCourse,
  type MoodleDeadline,
  type MoodleGradeLine,
  type MoodleModule,
  type MoodleNotification,
  type MoodleSection,
  type MoodleUndated,
  type SubmissionPlan,
  type SubmissionResult
} from '$lib/api';
import { normalize } from '$lib/metrics';
import { newAssignment, type AssignmentKind, type Course } from '$lib/model';
import { db } from './db.svelte';
import { isAccepted, library } from './library.svelte';
import { router } from './router.svelte';
import { sync } from './sync.svelte';

const UNDATED_INTERVAL = 6 * 3_600_000;

export const deadlineKey = (d: MoodleDeadline) => (d.url ? `moodle:${d.url}` : `moodle:event:${d.id}`);
export const deadlineDate = (d: MoodleDeadline) => d.due * 1000;

/** Échéance à minuit pile (heure de Paris) : à rendre en pratique la veille au soir. */
export function isMidnight(d: MoodleDeadline): boolean {
  const parts = new Intl.DateTimeFormat('fr-FR', { timeZone: 'Europe/Paris', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })
    .formatToParts(deadlineDate(d))
    .reduce<Record<string, string>>((acc, p) => ({ ...acc, [p.type]: p.value }), {});
  return Number(parts.hour) === 0 && Number(parts.minute) === 0;
}

export const MODULE_TYPES: Record<string, string> = {
  resource: 'Fichier',
  folder: 'Dossier',
  assign: 'Devoir',
  forum: 'Forum',
  url: 'Lien',
  page: 'Page',
  book: 'Livre',
  quiz: 'Test'
};
export const moduleType = (module: string) => MODULE_TYPES[module] ?? module.charAt(0).toUpperCase() + module.slice(1);
export const isDownloadable = (m: MoodleModule) => m.module === 'resource' && !!m.url && m.isVisible;

export function gradeOn20(line: MoodleGradeLine): number | null {
  const value = firstNumber(line.grade);
  if (value === null) return null;
  const max = line.range ? rangeMax(line.range) : null;
  if (max && max > 0) return (value / max) * 20;
  return value <= 20 ? value : null;
}

function firstNumber(text: string): number | null {
  const match = text.match(/-?\d+(?:[.,]\d+)?/);
  return match ? Number(match[0].replace(',', '.')) : null;
}

function rangeMax(text: string): number | null {
  const numbers = [...text.matchAll(/\d+(?:[.,]\d+)?/g)].map((m) => Number(m[0].replace(',', '.')));
  return numbers.length >= 2 ? numbers[numbers.length - 1] : null;
}

type Status = { kind: 'disconnected' } | { kind: 'connecting' } | { kind: 'connected' } | { kind: 'failed'; message: string };

class MoodleService {
  status: Status = $state({ kind: 'disconnected' });
  username: string | null = $state(null);
  isRefreshing = $state(false);
  lastRefresh: number | null = $state(null);
  lastError: string | null = $state(null);
  courses: MoodleCourse[] = $state([]);
  deadlines: MoodleDeadline[] = $state([]);
  undated: MoodleUndated[] = $state([]);
  isLoadingUndated = $state(false);
  notifications: MoodleNotification[] = $state([]);
  overviewGrades: Record<number, string> = $state({});
  downloading: Set<string> = $state(new Set());

  get isConnected() {
    return this.username !== null;
  }
  get unreadCount() {
    return this.notifications.filter((n) => !n.isRead).length;
  }
  isDownloaded(url: string | null) {
    return !!url && url in db.settings.moodleDownloaded;
  }

  async restore() {
    if (this.username) return;
    try {
      const username = await call<string | null>('moodle_restore');
      if (username) {
        this.username = username;
        this.status = { kind: 'connected' };
      }
    } catch (error) {
      this.lastError = errorMessage(error);
    }
  }

  async connect(rawUsername: string, password: string): Promise<boolean> {
    const username = rawUsername.trim();
    if (!username || !password) {
      this.status = { kind: 'failed', message: 'Saisis ton identifiant et ton mot de passe URCA.' };
      return false;
    }
    const previous = this.username;
    this.status = { kind: 'connecting' };
    try {
      await call('moodle_connect', { username, password });
      this.username = username;
      this.status = { kind: 'connected' };
      void this.refresh();
      return true;
    } catch (error) {
      // Les anciens identifiants, s'ils existaient, restent en service.
      if (previous) await call('moodle_restore').catch(() => null);
      this.status = { kind: 'failed', message: errorMessage(error) };
      return false;
    }
  }

  async disconnect() {
    await call('moodle_disconnect').catch(() => null);
    this.username = null;
    this.status = { kind: 'disconnected' };
    this.courses = [];
    this.deadlines = [];
    this.undated = [];
    this.notifications = [];
    this.overviewGrades = {};
    this.lastRefresh = null;
    this.lastError = null;
    db.settings.moodleLastUndatedScan = null;
    this.isLoadingUndated = false;
  }

  async runPeriodically(intervalMs = 1_800_000) {
    await this.restore();
    const tick = () => {
      if (this.isConnected && this.status.kind === 'connected') void this.refresh(false);
    };
    tick();
    setInterval(tick, intervalMs);
  }

  async refresh(manual = true) {
    if (!this.isConnected || this.isRefreshing) return;
    this.isRefreshing = true;
    try {
      await call('moodle_clear_cache');
      // Les cours d'abord : ils ouvrent la session (une seule connexion CAS).
      try {
        this.courses = await call<MoodleCourse[]>('moodle_courses', { force: true });
      } catch (error) {
        this.handle(error);
        return;
      }
      const [deadlines, notifications, grades] = await Promise.allSettled([
        call<MoodleDeadline[]>('moodle_deadlines'),
        call<MoodleNotification[]>('moodle_notifications'),
        call<Record<number, string>>('moodle_grade_overview')
      ]);
      const errors: string[] = [];
      if (deadlines.status === 'fulfilled') this.deadlines = deadlines.value;
      else errors.push(errorMessage(deadlines.reason));
      if (notifications.status === 'fulfilled') this.notifications = notifications.value;
      else errors.push(errorMessage(notifications.reason));
      if (grades.status === 'fulfilled') this.overviewGrades = grades.value;
      else errors.push(errorMessage(grades.reason));
      this.status = { kind: 'connected' };
      this.lastError = errors[0] ?? null;
      this.lastRefresh = Date.now();
      this.importDeadlines();
      const last = db.settings.moodleLastUndatedScan;
      if (manual || last === null || Date.now() - last > UNDATED_INTERVAL) void this.loadUndated();
    } finally {
      this.isRefreshing = false;
    }
  }

  private async loadUndated() {
    this.isLoadingUndated = true;
    try {
      this.undated = await call<MoodleUndated[]>('moodle_undated', { force: true });
      db.settings.moodleLastUndatedScan = Date.now();
    } catch {
      // Les devoirs sans date restent ceux du dernier passage.
    } finally {
      this.isLoadingUndated = false;
    }
  }

  private handle(error: unknown) {
    const kind = errorKind(error);
    if (kind === 'noCredentials' || kind === 'rejected') this.status = { kind: 'failed', message: errorMessage(error) };
    else this.lastError = errorMessage(error);
  }

  // MARK: Cours ↔ UE

  course(moodleId: number | null | undefined) {
    return moodleId == null ? null : (this.courses.find((c) => c.id === moodleId) ?? null);
  }

  linkedCourse(moodleId: number | null | undefined): Course | null {
    return moodleId == null ? null : (db.courses.find((c) => c.moodleCourseId === moodleId) ?? null);
  }

  link(moodleId: number | null, course: Course) {
    if (moodleId !== null) {
      for (const other of db.courses) if (other.moodleCourseId === moodleId && other.id !== course.id) other.moodleCourseId = null;
    }
    course.moodleCourseId = moodleId;
    this.importDeadlines();
  }

  suggestedCourse(moodle: MoodleCourse): Course | null {
    const haystack = normalize(`${moodle.fullName} ${moodle.shortName}`);
    const compact = haystack.replace(/[^\p{L}\p{N}]/gu, '');
    const candidates = db.courses.filter((course) => {
      if (course.moodleCourseId !== null) return false;
      const code = normalize(course.code).replace(/[^\p{L}\p{N}]/gu, '');
      const title = normalize(course.title);
      return (code.length >= 4 && compact.includes(code)) || (title.length >= 6 && haystack.includes(title));
    });
    return candidates.length === 1 ? candidates[0] : null;
  }

  // MARK: Échéances → devoirs

  assignmentFor(deadline: MoodleDeadline) {
    const key = deadlineKey(deadline);
    return db.assignments.find((a) => a.moodleKey === key) ?? null;
  }

  importDeadlines() {
    const byMoodleId = new Map(db.courses.filter((c) => c.moodleCourseId !== null).map((c) => [c.moodleCourseId!, c]));
    const imported = new Set(db.settings.moodleImportedKeys);
    for (const deadline of this.deadlines) {
      const key = deadlineKey(deadline);
      const due = deadlineDate(deadline);
      const existing = db.assignments.find((a) => a.moodleKey === key);
      if (existing) {
        if (existing.moodleDueDate !== due) {
          existing.moodleDueDate = due;
          if (existing.dueDate !== due) {
            existing.dueDate = due;
            sync.assignmentDidChange(existing);
          }
        }
        continue;
      }
      const course = deadline.courseId !== null ? byMoodleId.get(deadline.courseId) : undefined;
      if (!db.settings.moodleAutoImport || imported.has(key) || !course) continue;
      this.create(deadline, course);
    }
  }

  importDeadline(deadline: MoodleDeadline, course: Course) {
    const existing = this.assignmentFor(deadline);
    if (existing) {
      existing.courseId = course.id;
      sync.assignmentDidChange(existing);
      return;
    }
    this.create(deadline, course);
  }

  private create(deadline: MoodleDeadline, course: Course) {
    const key = deadlineKey(deadline);
    const due = deadlineDate(deadline);
    const kind: AssignmentKind = deadline.module === 'quiz' ? 'Examen' : deadline.module === 'workshop' ? 'Projet' : 'Rendu';
    const assignment = newAssignment({
      courseId: course.id,
      title: deadline.name,
      kind,
      dueDate: due,
      submitURL: deadline.url,
      instructions: isMidnight(deadline) ? 'Échéance Moodle à minuit : à rendre au plus tard la veille au soir.' : '',
      syncToCalendar: db.settings.syncByDefault,
      reminderMinutes: db.settings.defaultReminderMinutes,
      moodleKey: key,
      moodleDueDate: due
    });
    db.assignments.push(assignment);
    if (!db.settings.moodleImportedKeys.includes(key)) db.settings.moodleImportedKeys.push(key);
    sync.assignmentDidChange(db.assignments[db.assignments.length - 1]);
  }

  // MARK: Contenu d'un cours

  contents(courseId: number, force = false) {
    return call<MoodleSection[]>('moodle_contents', { courseId, force });
  }

  grades(courseId: number) {
    return call<MoodleGradeLine[]>('moodle_course_grades', { courseId });
  }

  async download(module: MoodleModule, course: Course) {
    const url = module.url;
    if (!url || this.downloading.has(module.id)) return;
    this.downloading = new Set([...this.downloading, module.id]);
    try {
      const file = await call<DownloadedFile>('moodle_download', { link: url });
      if (isAccepted(file.name)) {
        const count = await library.importFiles([file.path], course, false);
        if (count === 0) return;
      } else {
        await call<string>('files_to_downloads', { source: file.path, folder: course.code });
        router.announce(`${file.name} enregistré dans Téléchargements/URCA/${course.code}`);
      }
      db.settings.moodleDownloaded[url] = file.name;
    } catch (error) {
      router.announce(`Téléchargement impossible : ${errorMessage(error)}`);
    } finally {
      const next = new Set(this.downloading);
      next.delete(module.id);
      this.downloading = next;
    }
  }

  // MARK: Dépôt

  prepareSubmission(link: string, paths: string[], mode: 'add' | 'replace') {
    return call<SubmissionPlan>('moodle_prepare', { link, paths, mode });
  }

  async submit(plan: SubmissionPlan, acceptStatement: boolean): Promise<SubmissionResult> {
    const result = await call<SubmissionResult>('moodle_submit', { planId: plan.id, acceptStatement });
    if (!result.isDraft) {
      // Le devoir de l'app correspondant passe en « rendu ».
      const key = `moodle:${plan.pageUrl}`;
      for (const a of db.assignments) if ((a.moodleKey === key || a.submitURL === plan.pageUrl) && !a.isSubmitted) a.isSubmitted = true;
    }
    void this.refresh();
    return result;
  }
}

export const moodle = new MoodleService();
