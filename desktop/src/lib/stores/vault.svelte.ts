// Vault Obsidian : portage de Services/VaultService.swift (indexation et surveillance côté Rust).
import { listen } from '@tauri-apps/api/event';
import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { openUrl } from '@tauri-apps/plugin-opener';
import { call, errorMessage, type VaultNote, type VaultSnapshot } from '$lib/api';
import type { Course } from '$lib/model';
import { db } from './db.svelte';

class VaultService {
  notes: VaultNote[] = $state([]);
  folders: string[] = $state([]);
  isIndexing = $state(false);
  lastError: string | null = $state(null);
  revision = $state(0);
  changedPaths: Set<string> = $state(new Set());
  private listening = false;
  private onIndexed: (() => void)[] = [];

  get isConnected() {
    return !!db.settings.vaultPath;
  }

  get vaultName() {
    const path = db.settings.vaultPath ?? '';
    return path.split(/[\\/]/).filter(Boolean).pop() ?? '';
  }

  /** Appelé après chaque réindexation (rapprochement des fichiers de cours). */
  afterIndex(callback: () => void) {
    this.onIndexed.push(callback);
  }

  async restore() {
    if (!this.listening) {
      this.listening = true;
      await listen<string[]>('vault:changed', (event) => void this.reindex(new Set(event.payload)));
    }
    if (db.settings.vaultPath) await this.open(db.settings.vaultPath);
  }

  async choose() {
    const picked = await openDialog({ directory: true, multiple: false, title: 'Choisis le dossier racine de ton Vault Obsidian' });
    if (typeof picked !== 'string') return;
    db.settings.vaultPath = picked;
    await this.open(picked, true);
  }

  private async open(path: string, checkObsidian = false) {
    this.isIndexing = true;
    try {
      const snapshot = await call<VaultSnapshot>('vault_open', { path });
      this.apply(snapshot, new Set());
      this.lastError =
        checkObsidian && !snapshot.hasObsidian ? "Ce dossier ne contient pas de .obsidian : vérifie que c'est bien la racine du Vault." : null;
    } catch (error) {
      this.lastError = errorMessage(error);
      this.notes = [];
      this.folders = [];
    } finally {
      this.isIndexing = false;
    }
  }

  async disconnect() {
    await call('vault_close');
    db.settings.vaultPath = null;
    this.notes = [];
    this.folders = [];
    this.lastError = null;
  }

  async reindex(changed: Set<string> = new Set()) {
    if (!this.isConnected) return;
    this.isIndexing = true;
    try {
      this.apply(await call<VaultSnapshot>('vault_index'), changed);
    } finally {
      this.isIndexing = false;
    }
  }

  private apply(snapshot: VaultSnapshot, changed: Set<string>) {
    this.notes = snapshot.notes;
    this.folders = snapshot.folders;
    this.changedPaths = changed;
    this.revision += 1;
    this.onIndexed.forEach((callback) => callback());
  }

  static tag(course: Course) {
    return `chps/${course.code.toLowerCase()}`;
  }

  notesFor(course: Course): VaultNote[] {
    const tag = VaultService.tag(course);
    const folder = course.vaultFolder ? (course.vaultFolder.endsWith('/') ? course.vaultFolder : `${course.vaultFolder}/`) : null;
    return this.notes
      .filter((n) => n.path === course.vaultIndexNote || (folder !== null && n.path.startsWith(folder)) || n.tags.includes(tag))
      .sort((a, b) => {
        if (a.path === course.vaultIndexNote) return -1;
        if (b.path === course.vaultIndexNote) return 1;
        return b.modified - a.modified;
      });
  }

  note(path: string) {
    return this.notes.find((n) => n.path === path) ?? null;
  }

  resolve(wikilink: string): VaultNote | null {
    const wanted = wikilink.toLowerCase().replace(/\.md$/, '');
    const base = wanted.split('/').pop();
    return (
      this.notes.find((n) => n.path.toLowerCase().replace(/\.md$/, '') === wanted) ??
      this.notes.find((n) => (n.path.split('/').pop() ?? '').toLowerCase().replace(/\.md$/, '') === base) ??
      null
    );
  }

  read(path: string) {
    return call<string>('vault_read', { relative: path });
  }

  write(path: string, text: string) {
    return call('vault_write', { relative: path, text });
  }

  async createNote(rawTitle: string, course: Course): Promise<string> {
    const title = rawTitle.trim();
    const folder = course.vaultFolder ?? `CHPS/${course.code}`;
    const safe = title.replace(/[/\\:*?"<>|#^[\]]/g, '-').trim() || 'Sans titre';
    let path = `${folder}/${safe}.md`;
    for (let index = 2; await call<boolean>('vault_exists', { relative: path }); index++) path = `${folder}/${safe} ${index}.md`;
    const template = `---\ntags: [${VaultService.tag(course)}]\nue: ${course.code}\n---\n\n# ${title || 'Sans titre'}\n\n`;
    await this.write(path, template);
    await this.reindex(new Set([path]));
    return path;
  }

  async openInObsidian(path: string) {
    const url = `obsidian://open?vault=${encodeURIComponent(this.vaultName)}&file=${encodeURIComponent(path)}`;
    try {
      await openUrl(url);
    } catch (error) {
      this.lastError = `Obsidian introuvable : ${errorMessage(error)}`;
    }
  }
}

export const vault = new VaultService();
export { VaultService };
