// Appels au back-end Rust (commandes Tauri).
import { invoke } from '@tauri-apps/api/core';

export interface AppError {
  kind: string;
  message: string;
}

export function errorMessage(error: unknown): string {
  if (typeof error === 'string') return error;
  if (error && typeof error === 'object' && 'message' in error) return String((error as AppError).message);
  return String(error);
}

export function errorKind(error: unknown): string {
  return error && typeof error === 'object' && 'kind' in error ? String((error as AppError).kind) : 'other';
}

export const call = <T>(command: string, args?: Record<string, unknown>) => invoke<T>(command, args);

// Moodle
export interface MoodleCourse {
  id: number;
  fullName: string;
  shortName: string;
  category: string;
  progress: number | null;
  viewUrl: string;
}
export interface MoodleDeadline {
  id: number;
  name: string;
  due: number; // secondes
  module: string;
  courseId: number | null;
  courseName: string;
  url: string | null;
  actionName: string | null;
}
export interface MoodleUndated {
  name: string;
  courseId: number;
  courseName: string;
  url: string;
  needsCheck: boolean;
}
export interface MoodleModule {
  id: string;
  name: string;
  module: string;
  url: string | null;
  isVisible: boolean;
  isCompleted: boolean;
}
export interface MoodleSection {
  id: string;
  title: string;
  isVisible: boolean;
  isSubsection: boolean;
  url: string | null;
  modules: MoodleModule[];
}
export interface MoodleNotification {
  id: number;
  subject: string;
  body: string;
  date: number; // secondes
  isRead: boolean;
  url: string | null;
}
export interface MoodleGradeLine {
  index: number;
  name: string;
  grade: string;
  range: string | null;
  feedback: string | null;
}
export interface DownloadedFile {
  path: string;
  name: string;
  byteSize: number;
}
export interface SubmissionPlan {
  id: string;
  assignmentId: number;
  title: string;
  pageUrl: string;
  dates: string[];
  status: [string, string][];
  mode: 'add' | 'replace';
  files: { path: string; name: string; size: number; sha256: string }[];
  existing: { filename: string; filepath: string; size: number }[];
  statement: string;
  notice: string;
}
export interface SubmissionResult {
  isDraft: boolean;
  pageUrl: string;
  status: [string, string][];
}

// Vault
export interface VaultNote {
  path: string;
  title: string;
  tags: string[];
  links: string[];
  modified: number;
  excerpt: string;
}
export interface VaultSnapshot {
  notes: VaultNote[];
  folders: string[];
  hasObsidian: boolean;
}

export interface IcsEvent {
  uid: string;
  summary: string;
  location: string;
  description: string;
  start: number;
  end: number;
  isAllDay: boolean;
}

export interface ImportedEntry {
  name: string;
  relativePath: string;
  byteSize: number;
  isPdf: boolean;
}
export type ImportOutcome = { Ok: ImportedEntry } | { Err: string };

// Mails (webmail Roundcube de l'URCA)
export type MailFolderRole = 'inbox' | 'drafts' | 'sent' | 'junk' | 'trash' | 'archive' | 'other';
export interface MailFolder {
  id: string;
  name: string;
  role: MailFolderRole;
  depth: number;
}
export interface MailBootstrap {
  folders: MailFolder[];
  quotaPercent: number | null;
  quotaText: string | null;
}
export interface MailAddress {
  name: string;
  email: string;
}
export interface MailSummary {
  uid: number;
  mailbox: string;
  people: MailAddress[];
  subject: string;
  dateText: string;
  sizeText: string;
  isSeen: boolean;
  isAnswered: boolean;
  isForwarded: boolean;
  isFlagged: boolean;
  hasAttachment: boolean;
  isHighPriority: boolean;
}
export interface MailListPage {
  messages: MailSummary[];
  totalCount: number;
  pageCount: number;
  page: number;
  searchId: string | null;
  unread: Record<string, number>;
  quotaPercent: number | null;
  quotaText: string | null;
}
export interface MailAttachment {
  part: string;
  name: string;
  sizeText: string;
  mimeType: string;
}
export interface MailMessage {
  uid: number;
  mailbox: string;
  subject: string;
  from: MailAddress[];
  to: MailAddress[];
  cc: MailAddress[];
  replyTo: MailAddress[];
  dateText: string;
  bodyHtml: string;
  attachments: MailAttachment[];
  hasBlockedRemoteContent: boolean;
  isSafe: boolean;
}
export type MailComposeMode =
  | { kind: 'new'; to?: string; subject?: string }
  | { kind: 'reply' | 'replyAll' | 'forward' | 'draft'; uid: number; mailbox: string };
export interface ComposeAttachment {
  id: string;
  name: string;
  sizeText: string;
}
export interface MailDraft {
  composeId: string;
  identities: { id: string; label: string }[];
  identityId: string;
  to: string;
  cc: string;
  bcc: string;
  subject: string;
  quote: string;
  quoteIsHtml: boolean;
  body: string;
  attachments: ComposeAttachment[];
  draftSaveId: string;
  maxFileSize: number;
  formFields: [string, string][];
}

// Notes THoR
export interface ThorResult {
  grade: number | null;
  text: string;
  weight: number | null;
}
export interface ThorExam {
  name: string;
  results: (ThorResult | null)[];
}
export interface ThorTotal {
  text: string;
  points: number | null;
  maxPoints: number | null;
  grade: number | null;
  note: string | null;
}
export interface ThorUnit {
  code: string;
  title: string;
  ects: number | null;
  points: number | null;
  sessions: string[];
  exams: ThorExam[];
  totals: ThorTotal[];
}
export interface ThorSemester {
  name: string;
  units: ThorUnit[];
  total: ThorTotal | null;
}
export interface ThorSnapshot {
  fetchedAt: number; // secondes
  semesters: ThorSemester[];
}
