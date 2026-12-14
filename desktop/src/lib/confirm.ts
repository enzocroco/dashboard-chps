// Confirmation native (boîte de dialogue du système), pour les actions destructrices.
import { ask } from '@tauri-apps/plugin-dialog';

export function confirmAction(message: string, okLabel = 'Supprimer', detail?: string): Promise<boolean> {
  return ask(detail ? `${message}\n\n${detail}` : message, { title: 'Dashboard CHPS', kind: 'warning', okLabel, cancelLabel: 'Annuler' });
}
