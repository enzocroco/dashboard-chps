// Notes THoR : portage de Services/Thor/GradesService.swift.
//
// 1. Si THoR répond déjà (VPN ouvert, réseau du campus), on lit sans toucher au VPN.
// 2. Sinon, on ouvre eduVPN (l'utilisateur clique « Connecter » : eduVPN ne se laisse pas piloter par une autre app),
//    on attend que THoR réponde, on lit les notes, puis on rappelle de couper le VPN s'il a été ouvert pour l'occasion
//    (sous Windows et Linux, l'app ne peut pas fermer le tunnel elle-même).
// Les notes sont gardées sur le disque : elles restent consultables VPN coupé.
import { call, errorMessage, type ThorSnapshot, type ThorUnit } from '$lib/api';
import { gradeText, normalize } from '$lib/metrics';
import type { Course, SemesterCode } from '$lib/model';
import { notify } from '$lib/notify';

type Phase =
  | { kind: 'idle' }
  | { kind: 'checking' }
  /** En attente du clic « Connecter » dans eduVPN. */
  | { kind: 'waitingForVPN' }
  | { kind: 'fetching' }
  | { kind: 'failed'; message: string };

export interface ThorNewGrade {
  unitCode: string;
  unitTitle: string;
  exam: string;
  grade: number;
}

/** Relevé automatique (sans VPN) au plus toutes les 6 h, si THoR est joignable de lui-même. */
const OPPORTUNISTIC_INTERVAL = 6 * 3_600_000;
/** Délai laissé pour cliquer « Connecter » (connexion CAS de eduVPN comprise). */
const VPN_TIMEOUT = 240_000;

export const gradedCount = (unit: ThorUnit) => unit.exams.reduce((n, e) => n + e.results.filter((r) => r?.grade != null).length, 0);

/** Code de semestre (« S7 ») contenu dans le nom THoR (« Semestre 7 (CHPS S7) »). */
export function semesterCode(name: string): SemesterCode | null {
  for (const code of ['S10', 'S7', 'S8', 'S9'] as SemesterCode[]) if (new RegExp(`\\b${code}\\b`).test(name)) return code;
  return null;
}

/** Correspondance avec une UE de l'app : mêmes chiffres de code (« CHPS0701 » ↔ « CHPS-701 »), sinon même intitulé. */
export function unitMatches(unit: ThorUnit, course: Course): boolean {
  const digits = (text: string) => text.replace(/\D/g, '').replace(/^0+/, '');
  const lhs = digits(unit.code);
  if (lhs && lhs === digits(course.code)) return true;
  const compact = (text: string) => normalize(text).replace(/[^\p{L}\p{N}]/gu, '');
  return !!course.title && compact(unit.title) === compact(course.title);
}

/** Notes présentes dans `fresh` mais absentes (ou différentes) dans `old`. */
export function newGrades(fresh: ThorSnapshot, old: ThorSnapshot | null): ThorNewGrade[] {
  if (!old) return [];
  const known = new Map<string, number>();
  for (const semester of old.semesters)
    for (const unit of semester.units)
      for (const exam of unit.exams)
        exam.results.forEach((r, i) => {
          if (r?.grade != null) known.set(`${unit.code}|${exam.name}|${i}`, r.grade);
        });
  const added: ThorNewGrade[] = [];
  for (const semester of fresh.semesters)
    for (const unit of semester.units)
      for (const exam of unit.exams)
        exam.results.forEach((r, i) => {
          if (r?.grade == null || known.get(`${unit.code}|${exam.name}|${i}`) === r.grade) return;
          added.push({ unitCode: unit.code, unitTitle: unit.title, exam: i === 0 ? exam.name : `${exam.name} (session ${i + 1})`, grade: r.grade });
        });
  return added;
}

class GradesService {
  snapshot: ThorSnapshot | null = $state(null);
  phase: Phase = $state({ kind: 'idle' });
  /** Dernière information sur le VPN (rappel de déconnexion…). */
  vpnNote: string | null = $state(null);
  /** Nouvelles notes du dernier relevé. */
  lastNewGrades: ThorNewGrade[] = $state([]);
  isEduVPNInstalled = $state(false);
  private run = 0;

  get isBusy() {
    return this.phase.kind === 'checking' || this.phase.kind === 'waitingForVPN' || this.phase.kind === 'fetching';
  }

  semester(code: SemesterCode) {
    return this.snapshot?.semesters.find((s) => semesterCode(s.name) === code) ?? null;
  }

  async restore() {
    this.snapshot = await call<ThorSnapshot | null>('thor_cached').catch(() => null);
    this.isEduVPNInstalled = await call<boolean>('eduvpn_installed').catch(() => false);
  }

  /** Relevé demandé par l'utilisateur : passe par eduVPN si nécessaire. */
  refresh() {
    if (this.isBusy) return;
    void this.perform(true);
  }

  /** Abandonne l'attente du VPN. */
  cancel() {
    this.run++;
    this.phase = { kind: 'idle' };
    this.vpnNote = null;
  }

  openEduVPN() {
    void call('eduvpn_open').catch((error) => (this.phase = { kind: 'failed', message: errorMessage(error) }));
  }

  /** Toutes les 15 min : si THoR est joignable sans rien faire et que les notes datent, on relève. */
  runPeriodically(hasCredentials: () => boolean) {
    setInterval(() => {
      if (this.isBusy || !hasCredentials()) return;
      const age = this.snapshot ? Date.now() - this.snapshot.fetchedAt * 1000 : Infinity;
      if (age > OPPORTUNISTIC_INTERVAL) void this.perform(false);
    }, 900_000);
  }

  private async perform(allowVPN: boolean) {
    const run = ++this.run;
    this.vpnNote = null;
    this.phase = { kind: 'checking' };
    if (await call<boolean>('thor_reachable').catch(() => false)) {
      if (run === this.run) await this.fetch();
      return;
    }
    if (run !== this.run) return;
    if (!allowVPN) {
      this.phase = { kind: 'idle' };
      return;
    }
    this.isEduVPNInstalled = await call<boolean>('eduvpn_installed').catch(() => false);
    if (this.isEduVPNInstalled) this.openEduVPN();
    this.phase = { kind: 'waitingForVPN' };
    const deadline = Date.now() + VPN_TIMEOUT;
    let reachable = false;
    while (run === this.run && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 1500));
      if (run !== this.run) return;
      if (await call<boolean>('thor_reachable').catch(() => false)) {
        reachable = true;
        break;
      }
    }
    if (run !== this.run) return;
    if (!reachable) {
      this.phase = { kind: 'failed', message: 'THoR ne répond toujours pas. Vérifie la connexion dans eduVPN, puis réessaie.' };
      return;
    }
    await this.fetch();
    if (run === this.run && (this.phase as Phase).kind === 'idle') this.vpnNote = 'Notes relevées : pense à déconnecter eduVPN si tu n’en as plus besoin.';
  }

  private async fetch() {
    this.phase = { kind: 'fetching' };
    try {
      const fresh = await call<ThorSnapshot>('thor_fetch');
      const added = newGrades(fresh, this.snapshot);
      this.snapshot = fresh;
      this.lastNewGrades = added;
      this.phase = { kind: 'idle' };
      if (added.length === 1) void notify(`Nouvelle note · ${added[0].unitTitle}`, `${added[0].exam} : ${gradeText(added[0].grade)} / 20`);
      else if (added.length > 1) void notify(`${added.length} nouvelles notes sur THoR`, [...new Set(added.map((g) => g.unitTitle))].sort().join(', '));
    } catch (error) {
      this.phase = { kind: 'failed', message: errorMessage(error) };
    }
  }
}

export const grades = new GradesService();
