// Dates en français, semaines commençant le lundi (comme DS.calendar sur macOS).

export const DAY = 86_400_000;
export const HOUR = 3_600_000;

const fr = 'fr-FR';
const fmt = (options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat(fr, options);
const cap = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

export function startOfDay(date: number | Date): number {
  const d = new Date(date);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function addDays(date: number, days: number): number {
  const d = new Date(date);
  d.setDate(d.getDate() + days);
  return d.getTime();
}

export function addMonths(date: number, months: number): number {
  const d = new Date(date);
  const day = d.getDate();
  d.setDate(1);
  d.setMonth(d.getMonth() + months);
  const last = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();
  d.setDate(Math.min(day, last));
  return d.getTime();
}

/** Lundi 00:00 de la semaine contenant `date`. */
export function startOfWeek(date: number): number {
  const d = new Date(startOfDay(date));
  const offset = (d.getDay() + 6) % 7;
  d.setDate(d.getDate() - offset);
  return d.getTime();
}

export function startOfMonth(date: number): number {
  const d = new Date(date);
  return new Date(d.getFullYear(), d.getMonth(), 1).getTime();
}

export const isSameDay = (a: number, b: number) => startOfDay(a) === startOfDay(b);
export const isToday = (date: number) => isSameDay(date, Date.now());

/** Numéro de semaine ISO 8601. */
export function isoWeek(date: number): number {
  const d = new Date(startOfDay(date));
  d.setDate(d.getDate() + 3 - ((d.getDay() + 6) % 7));
  const firstThursday = new Date(d.getFullYear(), 0, 4);
  return 1 + Math.round(((d.getTime() - firstThursday.getTime()) / DAY - 3 + ((firstThursday.getDay() + 6) % 7)) / 7);
}

export const time = (date: number) => fmt({ hour: '2-digit', minute: '2-digit' }).format(date);
export const timeRange = (start: number, end: number) => `${time(start)} – ${time(end)}`;
export const weekdayShort = (date: number) => cap(fmt({ weekday: 'short' }).format(date).replace('.', ''));
export const weekdayLong = (date: number) => cap(fmt({ weekday: 'long' }).format(date));
/** « lun. 8 déc. » (comme DateText.dayMonth sur macOS). */
export const dayMonth = (date: number) => fmt({ weekday: 'short', day: 'numeric', month: 'short' }).format(date);
export const shortDate = (date: number) => fmt({ day: 'numeric', month: 'short' }).format(date);
export const dayMonthLong = (date: number) => fmt({ weekday: 'long', day: 'numeric', month: 'long' }).format(date);
export const dayMonthTime = (date: number) => `${dayMonth(date)} · ${time(date)}`;
export const monthYear = (date: number) => cap(fmt({ month: 'long', year: 'numeric' }).format(date));
export const fullDate = (date: number) => fmt({ day: 'numeric', month: 'long', year: 'numeric' }).format(date);

/** « Aujourd'hui », « Demain », « Hier », sinon jour + date. */
export function relativeDay(date: number): string {
  const diff = Math.round((startOfDay(date) - startOfDay(Date.now())) / DAY);
  if (diff === 0) return "Aujourd'hui";
  if (diff === 1) return 'Demain';
  if (diff === -1) return 'Hier';
  return dayMonth(date);
}

/** Compte à rebours compact : « 2 j 4 h », « 3 h 12 min », « en retard de 1 j ». */
export function countdown(target: number, now = Date.now()): string {
  const delta = target - now;
  const abs = Math.abs(delta);
  const days = Math.floor(abs / DAY);
  const hours = Math.floor((abs % DAY) / HOUR);
  const minutes = Math.floor((abs % HOUR) / 60_000);
  const text = days > 0 ? `${days} j ${hours} h` : hours > 0 ? `${hours} h ${String(minutes).padStart(2, '0')} min` : `${minutes} min`;
  return delta < 0 ? `en retard de ${text}` : text;
}

/** « il y a 5 min », « dans 2 jours ». */
export function relativeTime(date: number, now = Date.now()): string {
  const rtf = new Intl.RelativeTimeFormat(fr, { numeric: 'auto' });
  const seconds = Math.round((date - now) / 1000);
  const abs = Math.abs(seconds);
  if (abs < 60) return "à l'instant";
  if (abs < 3600) return rtf.format(Math.round(seconds / 60), 'minute');
  if (abs < 86_400) return rtf.format(Math.round(seconds / 3600), 'hour');
  return rtf.format(Math.round(seconds / 86_400), 'day');
}

/** Valeur pour <input type="datetime-local">. */
export function toInputValue(date: number): string {
  const d = new Date(date);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function fromInputValue(value: string): number | null {
  const time = new Date(value).getTime();
  return Number.isNaN(time) ? null : time;
}

export function at(day: number, hour: number, minute = 0): number {
  const d = new Date(day);
  d.setHours(hour, minute, 0, 0);
  return d.getTime();
}

export function bytes(size: number): string {
  if (size < 1024) return `${size} o`;
  if (size < 1024 * 1024) return `${Math.max(1, Math.round(size / 1024))} Ko`;
  return `${(size / 1024 / 1024).toFixed(1).replace('.', ',')} Mo`;
}

export const number1 = (value: number) => value.toLocaleString(fr, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
export const number2 = (value: number) => value.toLocaleString(fr, { minimumFractionDigits: 0, maximumFractionDigits: 2 });
