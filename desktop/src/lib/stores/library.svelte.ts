// Fichiers de cours (PDF, images) : portage de Services/FileLibrary.swift.
import { convertFileSrc } from '@tauri-apps/api/core';
import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { call, errorMessage, type ImportOutcome } from '$lib/api';
import { guessCategory, uid, type Course, type FileStorage, type ImportedFile } from '$lib/model';
import { db } from './db.svelte';
import { router } from './router.svelte';
import { vault } from './vault.svelte';

export const ACCEPTED_EXTENSIONS = ['pdf', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'tif', 'tiff', 'bmp'];

export const isAccepted = (path: string) => ACCEPTED_EXTENSIONS.includes(path.split('.').pop()?.toLowerCase() ?? '');

function folderFor(course: Course, storage: FileStorage) {
  return storage === 'vault' ? `${db.settings.attachmentsFolder.replace(/\/+$/, '')}/${course.code}` : course.code;
}

class FileLibrary {
  /** Chemins absolus résolus (pour l'aperçu), par identifiant de fichier. */
  private paths = new Map<string, string>();
  missing: Set<string> = $state(new Set());

  async absolutePath(file: ImportedFile): Promise<string> {
    const key = `${file.storage}:${file.relativePath}`;
    const cached = this.paths.get(key);
    if (cached) return cached;
    const path = await call<string>('files_path', { storage: file.storage, relative: file.relativePath });
    this.paths.set(key, path);
    return path;
  }

  async src(file: ImportedFile): Promise<string> {
    return convertFileSrc(await this.absolutePath(file));
  }

  /** Copie des fichiers dans le Vault (s'il est connecté) ou dans le dossier de l'app. */
  async importFiles(paths: string[], course: Course, keepSource = true): Promise<number> {
    const accepted = paths.filter(isAccepted);
    const rejected = paths.length - accepted.length;
    const storage: FileStorage = vault.isConnected ? 'vault' : 'local';
    const folder = folderFor(course, storage);
    let imported = 0;
    const failures: string[] = [];
    if (accepted.length) {
      try {
        const outcomes = await call<ImportOutcome[]>('files_import', { sources: accepted, storage, folder, keepSource });
        for (const outcome of outcomes) {
          if ('Err' in outcome) {
            failures.push(outcome.Err);
            continue;
          }
          const entry = outcome.Ok;
          const kind = entry.isPdf ? 'pdf' : 'image';
          db.files.push({
            id: uid(),
            courseId: course.id,
            fileName: entry.name,
            relativePath: entry.relativePath,
            storage,
            kind,
            category: guessCategory(entry.name, kind),
            byteSize: entry.byteSize,
            pageCount: null,
            importedAt: Date.now()
          });
          imported++;
        }
      } catch (error) {
        failures.push(errorMessage(error));
      }
    }
    const parts: string[] = [];
    if (imported > 0) parts.push(`${imported} fichier${imported > 1 ? 's' : ''} importé${imported > 1 ? 's' : ''} dans ${course.code}`);
    if (rejected > 0) parts.push(`${rejected} ignoré${rejected > 1 ? 's' : ''} (PDF et images uniquement)`);
    parts.push(...failures);
    if (parts.length) router.announce(parts.join(' · '));
    return imported;
  }

  async chooseAndImport(course: Course) {
    const picked = await openDialog({
      multiple: true,
      title: `PDF (cours, sujets, articles) et images (schémas, courbes) pour ${course.code}`,
      filters: [{ name: 'PDF et images', extensions: ACCEPTED_EXTENSIONS }]
    });
    if (!picked) return;
    await this.importFiles(Array.isArray(picked) ? picked : [picked], course);
  }

  async moveToTrash(file: ImportedFile) {
    try {
      await call('files_trash', { storage: file.storage, relative: file.relativePath });
    } catch (error) {
      router.announce(errorMessage(error));
    }
    db.files = db.files.filter((f) => f.id !== file.id);
  }

  async reveal(file: ImportedFile) {
    try {
      await call('files_reveal', { storage: file.storage, relative: file.relativePath });
    } catch (error) {
      router.announce(errorMessage(error));
    }
  }

  async openExternally(file: ImportedFile) {
    try {
      await call('files_open', { storage: file.storage, relative: file.relativePath });
    } catch (error) {
      router.announce(errorMessage(error));
    }
  }

  async refreshAvailability() {
    const missing = new Set<string>();
    await Promise.all(
      db.files.map(async (file) => {
        if (file.storage === 'vault' && !vault.isConnected) return missing.add(file.id);
        const exists = await call<boolean>('files_exists', { storage: file.storage, relative: file.relativePath }).catch(() => false);
        if (!exists) missing.add(file.id);
      })
    );
    this.missing = missing;
  }

  /** Rapprochement avec le disque : fichiers ajoutés ou retirés depuis Obsidian ou l'explorateur. */
  async reconcile() {
    if (!vault.isConnected) return this.refreshAvailability();
    for (const course of db.courses) {
      const folder = folderFor(course, 'vault');
      let onDisk: { name: string; byteSize: number; isPdf: boolean }[];
      try {
        onDisk = await call('files_list', { storage: 'vault', folder });
      } catch {
        continue;
      }
      const known = new Set(db.files.filter((f) => f.courseId === course.id && f.storage === 'vault').map((f) => f.relativePath));
      for (const entry of onDisk) {
        const relativePath = `${folder}/${entry.name}`;
        if (known.has(relativePath)) continue;
        const kind = entry.isPdf ? 'pdf' : 'image';
        db.files.push({
          id: uid(),
          courseId: course.id,
          fileName: entry.name,
          relativePath,
          storage: 'vault',
          kind,
          category: guessCategory(entry.name, kind),
          byteSize: entry.byteSize,
          pageCount: null,
          importedAt: Date.now()
        });
      }
      const present = new Set(onDisk.map((e) => `${folder}/${e.name}`));
      const stale = db.files.filter(
        (f) => f.courseId === course.id && f.storage === 'vault' && f.relativePath.startsWith(`${folder}/`) && !present.has(f.relativePath)
      );
      if (stale.length) db.files = db.files.filter((f) => !stale.includes(f));
    }
    await this.refreshAvailability();
  }
}

export const library = new FileLibrary();
