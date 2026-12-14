// Synchronisation calendrier : portage de Services/CalendarSyncEngine.swift.
// Devoirs → Google Calendar, Google Calendar + emploi du temps ADE (.ics) → cache local.
import { call, errorKind, errorMessage, type IcsEvent } from '$lib/api';
import { DAY } from '$lib/dates';
import { matchCourse, type MatchCandidate } from '$lib/metrics';
import { TINTS, type Assignment, type CachedEvent, type Course } from '$lib/model';
import { courseById, db } from './db.svelte';

export interface GCalendar {
  id: string;
  summary: string;
  primary?: boolean;
  accessRole?: string;
  backgroundColor?: string;
}

interface GTime {
  dateTime?: string;
  date?: string;
}

interface GEvent {
  id: string;
  status?: string;
  summary?: string;
  description?: string;
  location?: string;
  start?: GTime;
  end?: GTime;
  extendedProperties?: { private?: Record<string, string> };
}

const MARKER = 'chpsCompanion';
const IMPORT_PAST = 14 * DAY;
const IMPORT_FUTURE = 180 * DAY;

const esc = (component: string) => encodeURIComponent(component);

const google = <T>(method: string, path: string, query: [string, string][] = [], body?: unknown) =>
  call<T>('google_api', { method, path, query, body: body ?? null });

class SyncEngine {
  status: 'idle' | 'syncing' | 'failed' = $state('idle');
  error: string | null = $state(null);
  lastSync: number | null = $state(null);
  isSignedIn = $state(false);
  isConnecting = $state(false);
  clientId: string | null = $state(null);
  calendars: GCalendar[] = $state([]);

  private debounce: ReturnType<typeof setTimeout> | null = null;
  private running = false;
  private anotherPass = false;

  get targetCalendar() {
    return this.calendars.find((c) => c.id === db.settings.googleTargetCalendarID) ?? null;
  }

  async restore() {
    try {
      const status = await call<{ signedIn: boolean; clientId: string | null }>('google_status');
      this.isSignedIn = status.signedIn;
      this.clientId = status.clientId;
      if (this.isSignedIn) await this.refreshCalendars();
    } catch (error) {
      this.fail(errorMessage(error));
    }
  }

  async connect(clientId: string, clientSecret: string) {
    if (this.isConnecting) return;
    this.isConnecting = true;
    this.error = null;
    try {
      await call('google_sign_in', { clientId, clientSecret });
      this.isSignedIn = true;
      this.clientId = clientId.trim();
      await this.refreshCalendars();
      if (!db.settings.googleTargetCalendarID) {
        db.settings.googleTargetCalendarID = this.calendars.find((c) => c.primary)?.id ?? null;
      }
      await this.syncNow();
    } catch (error) {
      this.fail(errorMessage(error));
    } finally {
      this.isConnecting = false;
    }
  }

  async disconnect() {
    try {
      await call('google_sign_out');
    } catch (error) {
      this.fail(errorMessage(error));
    }
    this.isSignedIn = false;
    this.calendars = [];
    db.events = db.events.filter((e) => !e.source.startsWith('google:'));
    // Les devoirs restent « à synchroniser » et repartiront à la prochaine connexion.
    for (const a of db.assignments) {
      if (!a.syncToCalendar) continue;
      a.googleEventID = null;
      a.googleCalendarID = null;
      a.syncState = 'pending';
    }
  }

  async refreshCalendars() {
    try {
      const result: GCalendar[] = [];
      let pageToken: string | undefined;
      do {
        const query: [string, string][] = [['maxResults', '250']];
        if (pageToken) query.push(['pageToken', pageToken]);
        const page = await google<{ items?: GCalendar[]; nextPageToken?: string }>('GET', 'users/me/calendarList', query);
        result.push(...(page.items ?? []));
        pageToken = page.nextPageToken;
      } while (pageToken);
      this.calendars = result.sort((a, b) =>
        !!a.primary !== !!b.primary ? (a.primary ? -1 : 1) : a.summary.localeCompare(b.summary, 'fr', { sensitivity: 'base' })
      );
    } catch (error) {
      this.handleAuthFailure(error);
      this.fail(errorMessage(error));
    }
  }

  setTargetCalendar(id: string | null) {
    const previous = db.settings.googleTargetCalendarID;
    db.settings.googleTargetCalendarID = id;
    if (previous && previous !== id) {
      for (const a of db.assignments) if (a.syncToCalendar) a.syncState = 'pending';
      this.requestSync();
    }
  }

  async createDedicatedCalendar() {
    try {
      const created = await google<{ id: string }>('POST', 'calendars', [], {
        summary: 'Master CHPS',
        timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone
      });
      await this.refreshCalendars();
      this.setTargetCalendar(created.id);
      this.requestSync();
    } catch (error) {
      this.fail(errorMessage(error));
    }
  }

  // MARK: Cycle

  requestSync() {
    if (this.debounce) clearTimeout(this.debounce);
    this.debounce = setTimeout(() => void this.syncNow(), 600);
  }

  async runPeriodically(intervalMs = 900_000) {
    this.rematchEvents();
    await this.restore();
    await this.syncNow();
    setInterval(() => void this.syncNow(), intervalMs);
  }

  async syncNow() {
    if (this.running) {
      this.anotherPass = true;
      return;
    }
    this.running = true;
    try {
      do {
        this.anotherPass = false;
        this.status = 'syncing';
        const errors: string[] = [];
        if (this.isSignedIn) {
          errors.push(...(await this.processTombstones()));
          errors.push(...(await this.pushAssignments()));
          errors.push(...(await this.importGoogleCalendars()));
        }
        if (db.settings.icsURL.trim()) {
          errors.push(...(await this.importICS()));
        } else {
          db.events = db.events.filter((e) => e.source !== 'ics');
        }
        this.lastSync = Date.now();
        if (errors.length) this.fail(errors[0]);
        else {
          this.status = 'idle';
          this.error = null;
        }
      } while (this.anotherPass);
    } finally {
      this.running = false;
    }
  }

  private fail(message: string) {
    this.status = 'failed';
    this.error = message;
  }

  // MARK: Devoirs → Google

  assignmentDidChange(assignment: Assignment) {
    assignment.updatedAt = Date.now();
    if (assignment.syncToCalendar) {
      assignment.syncState = 'pending';
    } else {
      this.enqueueRemoteDeletion(assignment);
      assignment.syncState = 'localOnly';
    }
    this.requestSync();
  }

  assignmentWillBeDeleted(assignment: Assignment) {
    this.enqueueRemoteDeletion(assignment);
    this.requestSync();
  }

  courseDidChange(course: Course) {
    for (const a of db.assignments) if (a.courseId === course.id && a.syncToCalendar) a.syncState = 'pending';
    this.requestSync();
  }

  private enqueueRemoteDeletion(assignment: Assignment) {
    if (assignment.googleEventID && assignment.googleCalendarID) {
      db.tombstones.push({ eventID: assignment.googleEventID, calendarID: assignment.googleCalendarID, createdAt: Date.now() });
    }
    assignment.googleEventID = null;
    assignment.googleCalendarID = null;
  }

  private async pushAssignments(): Promise<string[]> {
    const target = db.settings.googleTargetCalendarID;
    const pending = db.assignments.filter((a) => a.syncToCalendar && a.syncState !== 'synced');
    if (!target) return pending.length ? ['Choisis un calendrier Google cible dans les Réglages.'] : [];
    const errors: string[] = [];
    for (const assignment of pending) {
      const payload = eventPayload(assignment);
      try {
        // Calendrier cible changé : l'ancien événement est supprimé, un nouveau est créé.
        if (assignment.googleEventID && assignment.googleCalendarID && assignment.googleCalendarID !== target) {
          await this.deleteEvent(assignment.googleEventID, assignment.googleCalendarID);
          assignment.googleEventID = null;
        }
        let event: GEvent;
        if (assignment.googleEventID) {
          try {
            event = await google<GEvent>('PATCH', `calendars/${esc(target)}/events/${esc(assignment.googleEventID)}`, [], payload);
          } catch (error) {
            if (errorKind(error) !== 'notFound') throw error;
            event = await google<GEvent>('POST', `calendars/${esc(target)}/events`, [], payload);
          }
        } else {
          event = await google<GEvent>('POST', `calendars/${esc(target)}/events`, [], payload);
        }
        assignment.googleEventID = event.id;
        assignment.googleCalendarID = target;
        assignment.syncState = 'synced';
        assignment.lastSyncError = null;
      } catch (error) {
        this.handleAuthFailure(error);
        assignment.syncState = 'failed';
        assignment.lastSyncError = errorMessage(error);
        errors.push(errorMessage(error));
      }
    }
    return errors;
  }

  private async deleteEvent(eventID: string, calendarID: string) {
    try {
      await google('DELETE', `calendars/${esc(calendarID)}/events/${esc(eventID)}`);
    } catch (error) {
      if (errorKind(error) !== 'notFound') throw error; // déjà supprimé côté Google
    }
  }

  private async processTombstones(): Promise<string[]> {
    const errors: string[] = [];
    for (const tombstone of [...db.tombstones]) {
      try {
        await this.deleteEvent(tombstone.eventID, tombstone.calendarID);
        db.tombstones = db.tombstones.filter((t) => t !== tombstone && t.eventID !== tombstone.eventID);
      } catch (error) {
        this.handleAuthFailure(error);
        errors.push(errorMessage(error));
      }
    }
    return errors;
  }

  // MARK: Import

  private async importGoogleCalendars(): Promise<string[]> {
    const now = Date.now();
    const from = now - IMPORT_PAST;
    const to = now + IMPORT_FUTURE;
    const imported = new Set(db.settings.googleImportedCalendarIDs);
    db.events = db.events.filter((e) => !e.source.startsWith('google:') || imported.has(e.source.slice('google:'.length)));
    const candidates = courseCandidates();
    const errors: string[] = [];
    for (const calendarID of imported) {
      const name = this.calendars.find((c) => c.id === calendarID)?.summary ?? 'Google';
      try {
        const events: GEvent[] = [];
        let pageToken: string | undefined;
        do {
          const query: [string, string][] = [
            ['timeMin', new Date(from).toISOString()],
            ['timeMax', new Date(to).toISOString()],
            ['singleEvents', 'true'],
            ['orderBy', 'startTime'],
            ['maxResults', '2500']
          ];
          if (pageToken) query.push(['pageToken', pageToken]);
          const page = await google<{ items?: GEvent[]; nextPageToken?: string }>('GET', `calendars/${esc(calendarID)}/events`, query);
          events.push(...(page.items ?? []));
          pageToken = page.nextPageToken;
        } while (pageToken);
        const converted: CachedEvent[] = [];
        for (const event of events) {
          const start = gDate(event.start);
          const end = gDate(event.end);
          if (event.status === 'cancelled' || event.extendedProperties?.private?.[MARKER] || start === null || end === null) continue;
          const title = event.summary ?? 'Sans titre';
          converted.push({
            uid: `g:${calendarID}:${event.id}`,
            source: `google:${calendarID}`,
            calendarName: name,
            title,
            location: event.location ?? '',
            notes: event.description ?? '',
            start,
            end,
            isAllDay: !!event.start?.date,
            courseCode: matchCourse(title, candidates)
          });
        }
        upsert(converted, `google:${calendarID}`, [from, to]);
      } catch (error) {
        this.handleAuthFailure(error);
        errors.push(`${name} : ${errorMessage(error)}`);
      }
    }
    return errors;
  }

  private async importICS(): Promise<string[]> {
    try {
      const events = await call<IcsEvent[]>('ics_fetch', { url: db.settings.icsURL });
      const candidates = courseCandidates();
      const converted = events.map<CachedEvent>((e) => ({
        uid: `ics:${e.uid}`,
        source: 'ics',
        calendarName: 'Emploi du temps',
        title: e.summary,
        location: e.location,
        notes: e.description,
        start: e.start,
        end: e.end,
        isAllDay: e.isAllDay,
        courseCode: matchCourse(`${e.summary} ${e.description}`, candidates)
      }));
      upsert(converted, 'ics', null);
      return [];
    } catch (error) {
      return [`Emploi du temps : ${errorMessage(error)}`];
    }
  }

  /** Ré-applique le rattachement aux UE (après modification des mots-clés d'une UE). */
  rematchEvents() {
    const candidates = courseCandidates();
    for (const event of db.events) {
      const text = event.source === 'ics' ? `${event.title} ${event.notes}` : event.title;
      const code = matchCourse(text, candidates);
      if (event.courseCode !== code) event.courseCode = code;
    }
  }

  private handleAuthFailure(error: unknown) {
    if (errorKind(error) === 'googleAuth') this.isSignedIn = false;
  }
}

/** Met à jour le cache d'une source et retire ce qui a disparu (dans la fenêtre importée). */
function upsert(events: CachedEvent[], source: string, window: [number, number] | null) {
  const fresh = new Map(events.map((e) => [e.uid, e]));
  const kept = db.events.filter((e) => {
    if (e.source !== source) return true;
    if (fresh.has(e.uid)) return false; // remplacé ci-dessous
    return window !== null && (e.start < window[0] || e.start > window[1]);
  });
  db.events = [...kept, ...fresh.values()];
}

function courseCandidates(): MatchCandidate[] {
  return db.courses.map((c) => ({ code: c.code, title: c.title, keywords: c.calendarKeywords }));
}

function gDate(time: GTime | undefined): number | null {
  if (!time) return null;
  if (time.dateTime) {
    const value = Date.parse(time.dateTime);
    return Number.isNaN(value) ? null : value;
  }
  if (time.date) {
    const [y, m, d] = time.date.split('-').map(Number);
    return new Date(y, m - 1, d).getTime();
  }
  return null;
}

/** Examens et soutenances commencent à l'heure indiquée (2 h / 30 min) ; les autres finissent à l'échéance. */
export function eventPayload(assignment: Assignment) {
  const due = assignment.dueDate;
  const [start, end] =
    assignment.kind === 'Examen' ? [due, due + 2 * 3_600_000] : assignment.kind === 'Soutenance' ? [due, due + 30 * 60_000] : [due - 30 * 60_000, due];
  const course = courseById(assignment.courseId);
  const priority = ['Basse', 'Normale', 'Haute'][assignment.priority];
  const description: string[] = [];
  if (course) description.push(`${course.code} — ${course.title}`);
  description.push(`Type : ${assignment.kind} · Priorité : ${priority}`);
  if (assignment.submitURL) description.push(`Rendu : ${assignment.submitURL}`);
  if (assignment.instructions) description.push(`\n${assignment.instructions}`);
  description.push('\nCréé depuis Master CHPS.');
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
  return {
    summary: `${course ? `[${course.code}] ` : ''}${assignment.kind} · ${assignment.title}`,
    description: description.join('\n'),
    location: course?.rooms[0] ?? null,
    start: { dateTime: new Date(start).toISOString(), timeZone: zone },
    end: { dateTime: new Date(end).toISOString(), timeZone: zone },
    colorId: course ? TINTS.find((t) => t.id === course.tint)?.google : null,
    reminders: {
      useDefault: false,
      overrides: assignment.reminderMinutes > 0 ? [{ method: 'popup', minutes: Math.min(assignment.reminderMinutes, 40_320) }] : []
    },
    extendedProperties: { private: { [MARKER]: 'assignment' } }
  };
}

export const sync = new SyncEngine();
