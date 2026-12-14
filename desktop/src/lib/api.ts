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
