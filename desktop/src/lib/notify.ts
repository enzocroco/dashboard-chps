// Notifications du système (nouveaux mails, nouvelles notes), demandées une seule fois.
import { isPermissionGranted, requestPermission, sendNotification } from '@tauri-apps/plugin-notification';

let granted: boolean | null = null;

export async function notify(title: string, body: string) {
  try {
    if (granted === null) {
      granted = await isPermissionGranted();
      if (!granted) granted = (await requestPermission()) === 'granted';
    }
    if (granted) sendNotification({ title, body });
  } catch {
    // Pas de service de notification (certains bureaux Linux) : l'app reste utilisable.
  }
}
