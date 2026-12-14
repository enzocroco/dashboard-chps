# Dashboard CHPS — Windows et Linux

Version **Windows / Linux** de Dashboard CHPS, avec les mêmes fonctions que l'app macOS : tableau de bord, UE, devoirs, calendrier ADE / Google, notes Obsidian, bibliothèque de PDF, Moodle URCA, messagerie URCA (webmail), notes THoR et palette de commandes. Le thème **clair ou sombre suit celui du système**.

Construite avec [Tauri 2](https://tauri.app) : interface SvelteKit (Svelte 5, TypeScript), cœur en Rust (réseau Moodle/Google, fichiers, Vault, trousseau).

## Installation

Le guide pas à pas (Windows, Debian/Ubuntu, Fedora, AppImage, mises à jour, désinstallation, problèmes fréquents) se trouve dans le [README principal](../README.md#installation).

En bref, sur la page [Releases](../../../releases) :

| Système | Fichier | Installation |
|---|---|---|
| Windows 10 / 11 | `Dashboard.CHPS_x.y.z_x64-setup.exe` (ou `.msi`) | double-clic ; SmartScreen → *Informations complémentaires* → *Exécuter quand même* |
| Debian, Ubuntu, Mint | `Dashboard.CHPS_x.y.z_amd64.deb` | `sudo apt install ./Dashboard.CHPS_*_amd64.deb` |
| Fedora, openSUSE | `Dashboard.CHPS-x.y.z-1.x86_64.rpm` | `sudo dnf install ./Dashboard.CHPS-*.x86_64.rpm` |
| Autres distributions | `Dashboard.CHPS_x.y.z_amd64.AppImage` | `chmod +x` puis lancer (nécessite `libfuse2`) |

Sous Linux, Moodle, les mails et Google ont besoin d'un trousseau actif (GNOME Keyring ou KWallet).

## Mails et notes THoR

- **Mails** (`Ctrl+7`) : la messagerie étudiante (roundcube.univ-reims.fr) avec le même identifiant URCA que Moodle. Lecture, réponse, transfert, brouillons, pièces jointes (bouton trombone ou glisser-déposer), dossiers, recherche. Les images distantes sont bloquées tant que vous ne les autorisez pas ; aucun script d'un message n'est exécuté. Relève toutes les 2 minutes, avec notification du système quand l'app est en arrière-plan.
- **Notes** (`Ctrl+8`) : notes provisoires de THoR (thor.univ-reims.fr), joignable uniquement via le VPN de l'URCA. *Actualiser* lit directement si THoR répond ; sinon l'app ouvre [eduVPN](https://www.eduvpn.org) (vous cliquez sur *Connecter*), lit les notes dès que THoR répond, puis rappelle de couper le VPN : sous Windows et Linux, l'app ne peut pas fermer le tunnel elle-même. Les notes restent consultables hors VPN ; la moyenne THoR remplace la moyenne provisoire du tableau de bord dès qu'une note est saisie.

## Raccourcis

`Ctrl+1…8` sections · `Ctrl+K` palette · `Ctrl+N` nouveau devoir · `Ctrl+Maj+N` nouvelle UE · `Ctrl+,` réglages · `Ctrl+[` retour aux matières · `Espace` aperçu d'un fichier · `Ctrl+←/→/T` navigation dans le calendrier · `Ctrl+R` actualiser Moodle / les notes, répondre à un mail · `Ctrl+Maj+R` répondre à tous · `Ctrl+Maj+F` transférer · `Ctrl+Alt+N` nouveau message · `Ctrl+↩` envoyer · `↑/↓` message précédent / suivant · `Suppr` supprimer · `Ctrl+E` / `Ctrl+S` édition / enregistrement d'une note.

## Google Calendar

Dans la [Google Cloud Console](https://console.cloud.google.com/apis/credentials), activez l'API Google Calendar puis créez un **ID client OAuth de type « Application de bureau »**. Collez l'ID client **et** le code secret dans *Réglages → Calendrier*. La connexion s'ouvre dans votre navigateur (PKCE + retour sur `127.0.0.1`).

## Données

| Donnée | Windows | Linux |
|---|---|---|
| UE, devoirs, tâches, réglages (`data.json`) | `%APPDATA%\fr.urca.chps.dashboard\` | `~/.local/share/fr.urca.chps.dashboard/` |
| Fichiers importés (sans Vault) | même dossier, sous `Fichiers\<CODE-UE>\` | même dossier, sous `Fichiers/<CODE-UE>/` |
| Journal d'erreurs (`app.log`) | même dossier | même dossier |
| Notes THoR (`thor-notes.json`) | même dossier | même dossier |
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
│   ├── views/        Tableau de bord, Matières, fiche UE, Devoirs, Calendrier, Bibliothèque, Moodle, Mails, Notes
│   ├── sheets/       Éditeurs (UE, devoir, note), aperçu PDF/image, dépôt Moodle, rédaction de mail, réglages
│   ├── components/   Barre latérale, palette, lignes, cartes de la fiche UE, calendrier, UI
│   ├── stores/       État (données, routeur, synchro Google/ICS, Vault, bibliothèque, Moodle, mails, notes THoR, glisser-déposer)
│   └── styles/       Design tokens clair/sombre (repris de DesignTokens.swift) et styles de base
└── src-tauri/src/
    ├── cas.rs        Connexion CAS URCA partagée (Moodle, webmail, THoR)
    ├── moodle/       Client Moodle URCA (pages, AJAX, téléchargements, dépôt vérifié)
    ├── mail/         Client Roundcube (dossiers, liste, aperçu, rédaction, pièces jointes, envoi)
    ├── thor.rs       Notes THoR (lecture, cache local) et lancement d'eduVPN
    ├── google.rs     OAuth (boucle locale + PKCE) et proxy API Calendar
    ├── ics.rs        Import iCal (ADE)
    ├── vault.rs      Index et surveillance du Vault Obsidian
    ├── files.rs      Import, corbeille, ouverture des fichiers
    └── secrets.rs    Trousseau du système
```
