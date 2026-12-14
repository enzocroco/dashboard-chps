# Dashboard CHPS

Application pour **macOS, Windows et Linux** qui aide à organiser une année de **Master CHPS** (Calcul Haute Performance et Simulation — URCA Reims) : matières, devoirs, emploi du temps, notes Obsidian et fichiers de cours, réunis dans une seule fenêtre.

L'application démarre **vide** : aucune donnée de démonstration, tout ce qui s'y trouve est ce que vous y ajoutez. Tout est stocké **localement** sur votre ordinateur. Le thème **clair ou sombre suit celui du système**.

| Système | Version | Téléchargement |
|---|---|---|
| macOS 14+ | app native (Swift) | `DashboardCHPS-macOS.zip` |
| Windows 10 / 11 | app Tauri, mêmes fonctions | `Dashboard.CHPS_x.y.z_x64-setup.exe` |
| Linux (x86_64) | app Tauri, mêmes fonctions | `.deb`, `.rpm` ou `.AppImage` |

Tous les fichiers se trouvent sur la page [**Releases**](../../releases).

---

## Sommaire

- [Installation](#installation)
  - [macOS](#macos) · [Windows](#windows) · [Linux](#linux)
  - [Mettre à jour](#mettre-à-jour) · [Désinstaller](#désinstaller) · [Problèmes fréquents](#problèmes-fréquents)
- [Premier lancement](#premier-lancement)
- [Utilisation](#utilisation)
- [Raccourcis clavier](#raccourcis-clavier)
- [Réglages et intégrations](#réglages-et-intégrations)
- [Où sont stockées mes données ?](#où-sont-stockées-mes-données-)
- [Compiler depuis les sources](#compiler-depuis-les-sources)

---

## Installation

Sur la page [**Releases**](../../releases), ouvrez la version la plus récente, dépliez **Assets** et téléchargez le fichier de votre système. Le numéro de version (`x.y.z`, par ex. `0.3.0`) change à chaque mise à jour.

> Les applications ne sont **pas signées** (projet étudiant, sans certificat payant). Au premier lancement, votre système affiche donc un avertissement. Les étapes ci-dessous expliquent comment l'accepter. Ça n'arrive qu'une fois.

### macOS

**Prérequis :** macOS 14 Sonoma ou plus récent (Apple Silicon ou Intel).

1. Téléchargez **`DashboardCHPS-macOS.zip`**.
2. Double-cliquez sur l'archive, puis glissez **DashboardCHPS.app** dans le dossier **Applications**.
3. Ouvrez **Applications**, faites **clic droit → Ouvrir** sur l'app, puis confirmez **Ouvrir**.
4. Si macOS refuse encore (« impossible de vérifier le développeur ») : **Réglages Système → Confidentialité et sécurité**, descendez jusqu'au message concernant DashboardCHPS et cliquez **Ouvrir quand même**.

En dernier recours, depuis le Terminal :
```bash
xattr -dr com.apple.quarantine /Applications/DashboardCHPS.app
```

### Windows

**Prérequis :** Windows 10 ou 11, 64 bits.

1. Téléchargez **`Dashboard.CHPS_x.y.z_x64-setup.exe`** (recommandé).
   L'installateur **`.msi`** est une alternative destinée aux postes gérés ou aux déploiements en masse.
2. Lancez le fichier. Si **« Windows a protégé votre ordinateur »** (SmartScreen) s'affiche : cliquez **Informations complémentaires**, puis **Exécuter quand même**.
3. Suivez l'installateur (aucun droit administrateur n'est nécessaire avec le `.exe`). L'app apparaît dans le menu **Démarrer** sous *Dashboard CHPS*.

Le moteur d'affichage **WebView2** est déjà présent sur Windows 10/11 à jour. S'il manque, l'installateur le télécharge automatiquement (connexion Internet requise).

### Linux

**Prérequis :** distribution 64 bits (x86_64) récente : Ubuntu 22.04+, Debian 12+, Fedora 38+, Linux Mint 21+, openSUSE Tumbleweed…

Choisissez **un seul** des trois formats :

| Votre distribution | Fichier | Installation |
|---|---|---|
| Ubuntu, Debian, Mint, Pop!_OS, elementary | `Dashboard.CHPS_x.y.z_amd64.deb` | `sudo apt install ./Dashboard.CHPS_*_amd64.deb` |
| Fedora, openSUSE, RHEL, Rocky | `Dashboard.CHPS-x.y.z-1.x86_64.rpm` | `sudo dnf install ./Dashboard.CHPS-*.x86_64.rpm` (openSUSE : `sudo zypper install ./…rpm`) |
| Toute autre distribution (Arch, Manjaro…), ou sans droits administrateur | `Dashboard.CHPS_x.y.z_amd64.AppImage` | voir ci-dessous |

Lancez les commandes depuis le dossier où se trouve le fichier (en général `cd ~/Téléchargements`). Les paquets `.deb` et `.rpm` installent automatiquement les dépendances et ajoutent **Dashboard CHPS** au menu des applications.

**AppImage** (aucune installation) :
```bash
chmod +x Dashboard.CHPS_*_amd64.AppImage
./Dashboard.CHPS_*_amd64.AppImage
```
Sur Ubuntu 22.04 et plus récent, l'AppImage a besoin de FUSE 2 : `sudo apt install libfuse2` (Ubuntu 24.04+ : `sudo apt install libfuse2t64`).

**Trousseau obligatoire pour Moodle et Google :** les identifiants sont rangés dans le trousseau du système (Secret Service). Il est déjà actif sur GNOME, Cinnamon, KDE et la plupart des bureaux. Sur un bureau minimal (i3, Sway…), installez et démarrez `gnome-keyring` ou `kwalletmanager`, sinon la connexion à Moodle et à Google échouera avec un message « Trousseau indisponible ».

### Mettre à jour

L'app ne se met pas à jour toute seule. Téléchargez la nouvelle version sur la page Releases et installez-la **par-dessus** l'ancienne : vos UE, devoirs, réglages et fichiers sont conservés.
- **macOS :** remplacez `DashboardCHPS.app` dans Applications.
- **Windows :** relancez le nouvel installateur.
- **Linux :** même commande `apt install` / `dnf install` qu'à l'installation, ou remplacez le fichier `.AppImage`.

### Désinstaller

| Système | Méthode |
|---|---|
| macOS | Glissez `DashboardCHPS.app` dans la Corbeille |
| Windows | **Paramètres → Applications → Applications installées → Dashboard CHPS → Désinstaller** |
| Debian / Ubuntu | `sudo apt remove dashboard-chps` |
| Fedora / openSUSE | `sudo dnf remove dashboard-chps` (ou `sudo zypper remove dashboard-chps`) |
| AppImage | Supprimez le fichier |

La désinstallation **garde vos données** (voir [Où sont stockées mes données ?](#où-sont-stockées-mes-données-)). Supprimez ce dossier pour repartir de zéro.

### Problèmes fréquents

| Symptôme | Solution |
|---|---|
| macOS : « L'app est endommagée » ou « développeur non vérifié » | Commande `xattr` ci-dessus, ou *Ouvrir quand même* dans Confidentialité et sécurité |
| Windows : SmartScreen bloque l'installateur | *Informations complémentaires → Exécuter quand même* |
| Windows : fenêtre blanche au lancement | Installez [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/) (programme d'amorçage « Evergreen ») |
| Linux : l'AppImage ne démarre pas (`libfuse.so.2`) | `sudo apt install libfuse2` (ou `libfuse2t64` sur Ubuntu 24.04+) |
| Linux : « Trousseau indisponible » à la connexion Moodle / Google | Installez et démarrez `gnome-keyring` ou KWallet, puis reconnectez-vous |
| Linux : fenêtre vide ou clignotante (pilote graphique) | Lancez avec `WEBKIT_DISABLE_DMABUF_RENDERER=1 dashboard-chps` |
| Moodle : identifiants refusés | Vérifiez-les sur [cours.univ-reims.fr](https://cours.univ-reims.fr) ; l'app ne réessaie pas pour ne pas bloquer votre compte |
| Autre problème (Windows / Linux) | Joignez le fichier `app.log` du dossier de données à votre signalement dans [Issues](../../issues) |

## Premier lancement

L'app s'ouvre sur un tableau de bord vide. Pour la remplir, dans l'ordre conseillé (sur Windows et Linux, remplacez `⌘` par `Ctrl` et `⇧` par `Maj`) :

1. **Créer vos UE** — `⇧⌘N` (ou section *Matières* → bouton d'ajout) : code (ex. `CHPS-701`), intitulé, semestre (S7 à S10), enseignant, salle, crédits ECTS et pondérations CC / TP / CT.
2. **Ajouter vos devoirs** — `⌘N` : titre, matière, type (TP, Projet, Examen, Rendu, Soutenance), échéance, priorité, lien de rendu (Moodle, Git) et consignes.
3. **(Optionnel) Connecter vos sources** dans **Réglages** (`⌘,`) : Vault Obsidian, Moodle URCA, Google Calendar, emploi du temps ADE en `.ics`. Voir [Réglages et intégrations](#réglages-et-intégrations).

## Utilisation

L'app est organisée en six sections, accessibles par la barre latérale ou `⌘1` à `⌘6` (`Ctrl+1` à `Ctrl+6` sur Windows et Linux).

### Tableau de bord — `⌘1`
Vue d'ensemble : prochain cours, prochains rendus classés par urgence, progression par UE et charge de travail à venir.

### Matières — `⌘2`
La liste des UE, regroupées par semestre. Chaque fiche matière contient :
- les **informations de l'UE** (code, ECTS, coefficients, enseignant, salle) ;
- une **liste de choses à faire** propre à la matière (révisions, exercices, préparation de TP), filtrable par statut ;
- les **devoirs** liés à cette UE ;
- les **notes Obsidian** associées, consultables et éditables directement (Markdown, `[[wikilinks]]`, formules `$…$` / `$$…$$`, blocs de code C, C++, CUDA, Fortran, Python, Bash, Slurm) ;
- les **fichiers** de la matière : glissez-déposez des PDF ou des images sur la fiche pour les importer, sélectionnez-en un et appuyez sur `Espace` pour un aperçu rapide.

### Devoirs — `⌘3`
Tous les devoirs, toutes matières confondues, triés par échéance. Survolez une ligne pour révéler ses actions (terminer, modifier, ouvrir le lien de rendu).

### Calendrier — `⌘4`
Vue Jour / Semaine / Mois qui croise les cours importés (Google Calendar, ADE) et les échéances de vos devoirs.

### Bibliothèque — `⌘5`
Vue globale de tous vos **fichiers de cours** et de toutes vos **notes Obsidian**, rangés par semestre puis par UE :
- basculez entre **Fichiers** et **Notes** ; la colonne de gauche filtre par semestre, par UE ou « Hors UE » ;
- **Fichiers** : liste en colonnes (catégorie, pages, taille, date d'ajout), filtre par catégorie (Cours, Sujet TP, Article, Schéma), tri par date, nom ou taille ; `↑` `↓` pour parcourir, `Espace` pour l'aperçu, `↵` ou double-clic pour ouvrir ; glissez des PDF sur la vue d'une UE pour les importer ;
- **Notes** : notes liées à chaque UE (note index en tête), puis les autres notes du Vault ; recherche dans les titres, extraits et `#tags`, ouverture dans l'app ou dans Obsidian.

### Moodle — `⌘6`
Votre Moodle URCA ([cours.univ-reims.fr](https://cours.univ-reims.fr)) dans l'app, une fois connecté (voir [Moodle URCA](#moodle-urca)) :
- **Échéances** des 14 derniers jours et 60 prochains (en retard, 7 prochains jours, plus tard), y compris les **devoirs non rendus sans date** dans Moodle ; une échéance à 00:00 est signalée « la veille au soir » ;
- **Notifications** (annonces, forums, rappels) et **cours suivis** avec progression et note globale ;
- **rattachement** de chaque cours Moodle à une UE (une UE probable est suggérée) : ses échéances deviennent des devoirs, et sa fiche affiche le **contenu du cours** (supports téléchargeables en un clic vers les fichiers de l'UE) et vos **notes détaillées** ;
- **dépôt d'un devoir** depuis l'app : choix des fichiers, récapitulatif vérifié sur Moodle (rien n'est envoyé), confirmation, puis relecture de la page du devoir pour prouver que les fichiers sont en ligne.

### Palette de commandes — `⌘K`
Recherche rapide pour sauter vers une matière, un devoir ou une section, ou lancer une action sans toucher la souris.

## Raccourcis clavier

| macOS | Windows / Linux | Action |
|---|---|---|
| `⌘N` | `Ctrl+N` | Nouveau devoir |
| `⇧⌘N` | `Ctrl+Maj+N` | Nouvelle UE |
| `⌘K` | `Ctrl+K` | Palette de commandes |
| `⌘1` … `⌘6` | `Ctrl+1` … `Ctrl+6` | Tableau de bord, Matières, Devoirs, Calendrier, Bibliothèque, Moodle |
| `⌘R` | `Ctrl+R` | Actualiser Moodle (section Moodle) |
| `⌘[` | `Ctrl+[` | Retour à la liste des matières |
| `⌘←` / `⌘→` / `⌘T` | `Ctrl+←` / `Ctrl+→` / `Ctrl+T` | Calendrier : période précédente / suivante / aujourd'hui |
| `Espace` | `Espace` | Aperçu rapide du fichier sélectionné |
| `⌘,` | `Ctrl+,` | Réglages |

## Réglages et intégrations

Toutes les intégrations sont **facultatives** : l'app fonctionne entièrement hors ligne sans elles.

### Vault Obsidian
**Réglages → Vault Obsidian → Choisir le Vault…**, puis sélectionnez la racine de votre vault.
- L'accès est mémorisé entre deux lancements : pas besoin de le resélectionner.
- Les notes sont indexées et **surveillées en temps réel** : une modification faite dans Obsidian apparaît immédiatement dans l'app, et inversement.
- Vous pouvez choisir un dossier d'attachements : chaque UE y obtient son sous-dossier (ex. `Attachments/CHPS/CHPS-701`), et les fichiers importés dans l'app y sont rangés — un PDF déposé là depuis le Finder ou Obsidian apparaît aussi dans la fiche.

### Moodle URCA
**Réglages → Moodle URCA** (ou section **Moodle**, `⌘6`) : saisissez l'identifiant et le mot de passe de votre compte universitaire, puis **Se connecter**.
- Les identifiants sont d'abord testés auprès du CAS, puis gardés dans le trousseau du système (Trousseau macOS, Gestionnaire d'identification Windows, GNOME Keyring / KWallet sous Linux). Le mot de passe n'est envoyé qu'à `cas.univ-reims.fr`, et l'app ne contacte que `cours.univ-reims.fr` et `cas.univ-reims.fr`.
- Si le CAS refuse les identifiants, l'app ne réessaie pas (pour ne pas bloquer le compte) : corrigez-les dans les Réglages. La double authentification n'est pas prise en charge.
- **Import automatique** (activé par défaut) : les échéances des cours rattachés à une UE deviennent des devoirs, synchronisés avec Google Calendar selon vos préférences. Une date déplacée dans Moodle est mise à jour ; un devoir importé puis supprimé n'est pas recréé.
- Les supports PDF et images rejoignent les fichiers de l'UE ; les autres formats sont enregistrés dans `Téléchargements/URCA/<CODE-UE>/`.
- Les liens qui déclencheraient une action et les tentatives de test sont refusés ; la seule écriture possible est le dépôt d'un devoir, toujours après votre confirmation. Si le devoir exige une validation finale, faites-la dans le navigateur.

Intégration native (Swift sur macOS, Rust sur Windows et Linux) inspirée du serveur MCP [urca-moodle-mcp](https://github.com/Lappom/urca-moodle-mcp). Projet indépendant, non affilié à l'URCA.

### Google Calendar
Permet d'**importer** vos agendas et de **pousser automatiquement** chaque devoir daté comme événement (avec rappel).

1. Dans la [Google Cloud Console](https://console.cloud.google.com/), créez un projet et activez l'**API Google Calendar**.
2. *Identifiants → Créer un ID client OAuth* :
   - **macOS** : type **iOS** (aucun secret client n'est nécessaire, l'app utilise PKCE) ;
   - **Windows / Linux** : type **Application de bureau** ; notez l'ID client **et** le code secret.
3. Collez l'ID client (`…apps.googleusercontent.com`), et sur Windows / Linux le code secret, dans **Réglages → Calendrier**, puis **Se connecter à Google**. La connexion s'ouvre dans votre navigateur.
4. Choisissez le calendrier cible pour les devoirs, ou cliquez **Créer « Master CHPS »** pour un calendrier dédié.

Les échéances créées par l'app ne sont pas réimportées (pas de doublon). Le jeton est conservé dans le trousseau du système.

### Emploi du temps ADE (iCal)
Dans ADE : *Export → Exporter l'agenda* et copiez le lien `.ics`, puis collez-le dans **Réglages → Emploi du temps ADE (iCal)**. Les cours sont rattachés aux UE par code, intitulé ou mots-clés (définis dans la fiche UE). Les cours apparaissent dans le calendrier et sur le tableau de bord.

### Nouveaux devoirs
Choisissez le **rappel par défaut** appliqué aux devoirs synchronisés (aucun, 1 h, 3 h, 1 jour ou 2 jours avant).

## Où sont stockées mes données ?

| Donnée | macOS | Windows | Linux |
|---|---|---|---|
| UE, devoirs, tâches, réglages | Base SwiftData dans le conteneur de l'app (`~/Library/Containers/…`) | `%APPDATA%\fr.urca.chps.dashboard\data.json` | `~/.local/share/fr.urca.chps.dashboard/data.json` |
| Fichiers importés (sans Vault) | `Application Support/…/Fichiers/<CODE-UE>/` dans le conteneur | `%APPDATA%\fr.urca.chps.dashboard\Fichiers\<CODE-UE>\` | `~/.local/share/fr.urca.chps.dashboard/Fichiers/<CODE-UE>/` |
| Fichiers importés (avec Vault) | Dossier d'attachements du Vault | idem | idem |
| Jeton Google, identifiants URCA | Trousseau macOS | Gestionnaire d'identification | GNOME Keyring / KWallet |
| Supports Moodle (hors PDF / images) | `~/Downloads/URCA/<CODE-UE>/` | `Téléchargements\URCA\<CODE-UE>\` | `~/Téléchargements/URCA/<CODE-UE>/` |
| Journal d'erreurs | — | `%APPDATA%\fr.urca.chps.dashboard\app.log` | `~/.local/share/fr.urca.chps.dashboard/app.log` |

Astuce Windows : tapez `%APPDATA%\fr.urca.chps.dashboard` dans la barre d'adresse de l'Explorateur pour ouvrir le dossier.

Rien n'est envoyé ailleurs que vers Google Calendar et le Moodle de l'URCA (si vous les avez connectés) et l'URL iCal que vous avez fournie.

## Compiler depuis les sources

La version Windows / Linux se compile depuis [`desktop/`](desktop/README.md#développement) (Node 22 + Rust). Ci-dessous, l'app macOS native.

Prérequis : **Xcode 16 ou plus récent** (Swift 6).

```bash
git clone https://github.com/enzocroco/dashboard-chps.git
cd dashboard-chps
open ChpsCompanion.xcodeproj
```

Puis `⌘R` dans Xcode. En ligne de commande :

```bash
xcodebuild -project ChpsCompanion.xcodeproj -scheme ChpsCompanion -configuration Release build
```

### Structure du projet

```
ChpsCompanion/
├── App/          Point d'entrée, routeur, commandes de menu
├── Features/     Vues par section (Dashboard, Courses, Assignments, Calendar, Vault, Files, Settings…)
├── Models/       Modèles SwiftData (UE, devoirs, tâches, fichiers)
├── Services/     Vault Obsidian, FSEvents, Google OAuth/Calendar, import iCal, bibliothèque de fichiers, Moodle URCA (CAS)
└── Theme/        Design tokens et composants partagés
Config/           Entitlements (sandbox, accès fichiers, réseau)
SPEC.md           Cahier des charges fonctionnel
```

**Stack :** Swift 6 (concurrence stricte), SwiftUI, SwiftData, PDFKit, QuickLook, FSEvents.
