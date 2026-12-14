# Dashboard CHPS — Windows et Linux

Version **Windows / Linux** de Dashboard CHPS, avec les mêmes fonctions que l'app macOS : tableau de bord, UE, devoirs, calendrier ADE / Google, notes Obsidian, bibliothèque de PDF, Moodle URCA et palette de commandes. Le thème **clair ou sombre suit celui du système**.

Construite avec [Tauri 2](https://tauri.app) : interface SvelteKit (Svelte 5, TypeScript), cœur en Rust (réseau Moodle/Google, fichiers, Vault, trousseau).

## Installation

Téléchargez l'installateur depuis la page [Releases](../../../releases) :

| Système | Fichier |
|---|---|
| Windows 10 / 11 | `Dashboard CHPS_x.y.z_x64-setup.exe` (ou `.msi`) |
| Debian, Ubuntu, Mint | `dashboard-chps_x.y.z_amd64.deb` → `sudo apt install ./dashboard-chps_*.deb` |
| Fedora, openSUSE | `dashboard-chps-x.y.z-1.x86_64.rpm` → `sudo dnf install ./dashboard-chps-*.rpm` |
| Autres distributions | `dashboard-chps_x.y.z_amd64.AppImage` → `chmod +x` puis lancer |

- **Windows** : l'installateur n'est pas signé ; SmartScreen peut afficher « Windows a protégé votre ordinateur » → *Informations complémentaires* → *Exécuter quand même*. WebView2 est installé automatiquement s'il manque.
- **Linux** : les identifiants Moodle et le jeton Google vont dans le trousseau via Secret Service. Il faut donc **GNOME Keyring** (GNOME, Cinnamon, Xfce…) ou **KWallet** (KDE) actif.

## Raccourcis

`Ctrl+1…6` sections · `Ctrl+K` palette · `Ctrl+N` nouveau devoir · `Ctrl+Maj+N` nouvelle UE · `Ctrl+,` réglages · `Ctrl+[` retour aux matières · `Espace` aperçu d'un fichier · `Ctrl+←/→/T` navigation dans le calendrier · `Ctrl+R` actualiser Moodle · `Ctrl+E` / `Ctrl+S` édition / enregistrement d'une note.

## Google Calendar

Dans la [Google Cloud Console](https://console.cloud.google.com/apis/credentials), activez l'API Google Calendar puis créez un **ID client OAuth de type « Application de bureau »**. Collez l'ID client **et** le code secret dans *Réglages → Calendrier*. La connexion s'ouvre dans votre navigateur (PKCE + retour sur `127.0.0.1`).

## Données

| Donnée | Windows | Linux |
|---|---|---|
| UE, devoirs, tâches, réglages (`data.json`) | `%APPDATA%\fr.urca.chps.dashboard\` | `~/.local/share/fr.urca.chps.dashboard/` |
| Fichiers importés (sans Vault) | même dossier, sous `Fichiers\<CODE-UE>\` | même dossier, sous `Fichiers/<CODE-UE>/` |
| Journal d'erreurs (`app.log`) | même dossier | même dossier |
| Identifiants URCA, jeton Google | Gestionnaire d'identification | Secret Service (GNOME Keyring / KWallet) |
| Supports Moodle (hors PDF / images) | `Téléchargements\URCA\<CODE-UE>\` | `~/Téléchargements/URCA/<CODE-UE>/` |

## Développement

Prérequis : Node 22+, Rust stable ([rustup](https://rustup.rs)). Sous Linux, en plus : `libwebkit2gtk-4.1-dev libgtk-3-dev librsvg2-dev libdbus-1-dev libxdo-dev patchelf`.

```bash
cd desktop
npm ci
npm run tauri dev      # app en mode développement
npm run check          # vérification des types (svelte-check)
(cd src-tauri && cargo test)
npm run tauri build    # installateurs pour le système courant
```

Les installateurs Windows et Linux sont construits par GitHub Actions (`.github/workflows/desktop.yml`) :
- lancement manuel : installateurs disponibles en artefacts du run ;
- tag `desktop-vX.Y.Z` : installateurs joints à une release en brouillon.

```
desktop/
├── src/lib/
│   ├── views/        Tableau de bord, Matières, fiche UE, Devoirs, Calendrier, Bibliothèque, Moodle
│   ├── sheets/       Éditeurs (UE, devoir, note), aperçu PDF/image, dépôt Moodle, réglages
│   ├── components/   Barre latérale, palette, lignes, cartes de la fiche UE, calendrier, UI
│   ├── stores/       État (données, routeur, synchro Google/ICS, Vault, bibliothèque, Moodle, glisser-déposer)
│   └── styles/       Design tokens clair/sombre (repris de DesignTokens.swift) et styles de base
└── src-tauri/src/
    ├── moodle/       Client Moodle URCA (CAS, pages, AJAX, téléchargements, dépôt vérifié)
    ├── google.rs     OAuth (boucle locale + PKCE) et proxy API Calendar
    ├── ics.rs        Import iCal (ADE)
    ├── vault.rs      Index et surveillance du Vault Obsidian
    ├── files.rs      Import, corbeille, ouverture des fichiers
    └── secrets.rs    Trousseau du système
```
