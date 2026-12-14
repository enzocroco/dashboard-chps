// Glisser-déposer de fichiers depuis l'explorateur : Tauri fournit les chemins et la position,
// la zone visée est l'élément portant `data-drop-course` sous le pointeur.
import { getCurrentWebview } from '@tauri-apps/api/webview';
import { courseById } from './db.svelte';
import { library } from './library.svelte';

class DragState {
  active = $state(false);
  courseId: string | null = $state(null);
  /** Zone de dépôt personnalisée (feuille de dépôt Moodle). */
  handler: ((paths: string[]) => void) | null = null;

  private target(x: number, y: number): string | null {
    const ratio = window.devicePixelRatio || 1;
    const element = document.elementFromPoint(x / ratio, y / ratio);
    return element?.closest<HTMLElement>('[data-drop-course]')?.dataset.dropCourse ?? null;
  }

  async install() {
    await getCurrentWebview().onDragDropEvent((event) => {
      const payload = event.payload;
      if (payload.type === 'enter' || payload.type === 'over') {
        this.active = true;
        this.courseId = this.handler ? null : this.target(payload.position.x, payload.position.y);
      } else if (payload.type === 'drop') {
        const courseId = this.handler ? null : this.target(payload.position.x, payload.position.y);
        this.active = false;
        this.courseId = null;
        if (this.handler) return this.handler(payload.paths);
        const course = courseById(courseId);
        if (course) void library.importFiles(payload.paths, course);
      } else {
        this.active = false;
        this.courseId = null;
      }
    });
  }
}

export const drag = new DragState();
