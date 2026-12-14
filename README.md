# Dashboard CHPS

Application **macOS native** pour organiser une année de **Master CHPS** (Calcul Haute Performance et Simulation — URCA Reims) : matières, devoirs, emploi du temps, notes Obsidian et fichiers de cours, réunis dans une seule fenêtre.

L'application démarre **vide** : aucune donnée de démonstration, tout ce qui s'y trouve est ce que vous y ajoutez. Tout est stocké **localement** sur votre ordinateur. Le thème **clair ou sombre suit celui du système**.

> **Windows et Linux :** une version multiplateforme aux fonctions identiques se trouve dans [`desktop/`](desktop/README.md) (installateurs `.exe`, `.msi`, `.deb`, `.rpm`, `.AppImage`).

---

## Sommaire

- [Installation](#installation)
- [Premier lancement](#premier-lancement)
- [Utilisation](#utilisation)
- [Raccourcis clavier](#raccourcis-clavier)
- [Réglages et intégrations](#réglages-et-intégrations)
- [Où sont stockées mes données ?](#où-sont-stockées-mes-données-)
- [Compiler depuis les sources](#compiler-depuis-les-sources)

---

## Installation

**Prérequis :** macOS 14 Sonoma ou plus récent (Apple Silicon ou Intel). Pour Windows et Linux, voir [`desktop/README.md`](desktop/README.md#installation).

1. Téléchargez `DashboardCHPS-macOS.zip` depuis la page [Releases](../../releases/latest).
2. Décompressez l'archive et glissez **DashboardCHPS.app** dans le dossier **Applications**.
3. L'application n'est pas notariée par Apple. Au premier lancement :
   - faites **clic droit → Ouvrir** sur l'app, puis confirmez **Ouvrir** ;
   - ou, si macOS bloque quand même : **Réglages Système → Confidentialité et sécurité → « Ouvrir quand même »**.

   En dernier recours, depuis le Terminal :
   ```bash
   xattr -dr com.apple.quarantine /Applications/DashboardCHPS.app
   ```

## Premier lancement

L'app s'ouvre sur un tableau de bord vide. Pour la remplir, dans l'ordre conseillé :

1. **Créer vos UE** — `⇧⌘N` (ou section *Matières* → bouton d'ajout) : code (ex. `CHPS-701`), intitulé, semestre (S7 à S10), enseignant, salle, crédits ECTS et pondérations CC / TP / CT.
2. **Ajouter vos devoirs** — `⌘N` : titre, matière, type (TP, Projet, Examen, Rendu, Soutenance), échéance, priorité, lien de rendu (Moodle, Git) et consignes.
3. **(Optionnel) Connecter vos sources** dans **Réglages** (`⌘,`) : Vault Obsidian, Moodle URCA, Google Calendar, emploi du temps ADE en `.ics`. Voir [Réglages et intégrations](#réglages-et-intégrations).

## Utilisation

L'app est organisée en cinq sections, accessibles par la barre latérale ou `⌘1` à `⌘5`.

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

| Raccourci | Action |
|---|---|
| `⌘N` | Nouveau devoir |
| `⇧⌘N` | Nouvelle UE |
| `⌘K` | Palette de commandes |
| `⌘1` | Tableau de bord |
| `⌘2` | Matières |
| `⌘3` | Devoirs |
| `⌘4` | Calendrier |
| `⌘5` | Bibliothèque |
| `⌘6` | Moodle (`⌘R` pour actualiser) |
| `Espace` | Aperçu rapide du fichier sélectionné |
| `⌘,` | Réglages |

## Réglages et intégrations

Toutes les intégrations sont **facultatives** : l'app fonctionne entièrement hors ligne sans elles.

### Vault Obsidian
**Réglages → Vault Obsidian → Choisir le Vault…**, puis sélectionnez la racine de votre vault.
- L'accès est mémorisé entre deux lancements (autorisation macOS « security-scoped bookmark ») : pas besoin de le resélectionner.
- Les notes sont indexées et **surveillées en temps réel** : une modification faite dans Obsidian apparaît immédiatement dans l'app, et inversement.
- Vous pouvez choisir un dossier d'attachements : chaque UE y obtient son sous-dossier (ex. `Attachments/CHPS/CHPS-701`), et les fichiers importés dans l'app y sont rangés — un PDF déposé là depuis le Finder ou Obsidian apparaît aussi dans la fiche.

### Moodle URCA
**Réglages → Moodle URCA** (ou section **Moodle**, `⌘6`) : saisissez l'identifiant et le mot de passe de votre compte universitaire, puis **Se connecter**.
- Les identifiants sont d'abord testés auprès du CAS, puis gardés dans le **Trousseau** macOS. Le mot de passe n'est envoyé qu'à `cas.univ-reims.fr`, et l'app ne contacte que `cours.univ-reims.fr` et `cas.univ-reims.fr`.
- Si le CAS refuse les identifiants, l'app ne réessaie pas (pour ne pas bloquer le compte) : corrigez-les dans les Réglages. La double authentification n'est pas prise en charge.
- **Import automatique** (activé par défaut) : les échéances des cours rattachés à une UE deviennent des devoirs, synchronisés avec Google Calendar selon vos préférences. Une date déplacée dans Moodle est mise à jour ; un devoir importé puis supprimé n'est pas recréé.
- Les supports PDF et images rejoignent les fichiers de l'UE ; les autres formats sont enregistrés dans `Téléchargements/URCA/<CODE-UE>/`.
- Les liens qui déclencheraient une action et les tentatives de test sont refusés ; la seule écriture possible est le dépôt d'un devoir, toujours après votre confirmation. Si le devoir exige une validation finale, faites-la dans le navigateur.

Intégration native (Swift) inspirée du serveur MCP [urca-moodle-mcp](https://github.com/Lappom/urca-moodle-mcp). Projet indépendant, non affilié à l'URCA.

### Google Calendar
Permet d'**importer** vos agendas et de **pousser automatiquement** chaque devoir daté comme événement (avec rappel).

1. Dans la [Google Cloud Console](https://console.cloud.google.com/), créez un projet et activez l'**API Google Calendar**.
2. *Identifiants → Créer un ID client OAuth* de type **iOS** (aucun secret client n'est nécessaire, l'app utilise PKCE).
3. Collez l'ID client (`…apps.googleusercontent.com`) dans **Réglages → Google Calendar**, puis **Se connecter à Google**.
4. Choisissez le calendrier cible pour les devoirs, ou cliquez **Créer « Master CHPS »** pour un calendrier dédié.

Les échéances créées par l'app ne sont pas réimportées (pas de doublon). Le jeton est conservé dans le **Trousseau** macOS.

### Emploi du temps ADE (iCal)
Dans ADE : *Export → Exporter l'agenda* et copiez le lien `.ics`, puis collez-le dans **Réglages → Emploi du temps ADE (iCal)**. Les cours sont rattachés aux UE par code, intitulé ou mots-clés (définis dans la fiche UE). Les cours apparaissent dans le calendrier et sur le tableau de bord.

### Nouveaux devoirs
Choisissez le **rappel par défaut** appliqué aux devoirs synchronisés (aucun, 1 h, 3 h, 1 jour ou 2 jours avant).

## Où sont stockées mes données ?

| Donnée | Emplacement |
|---|---|
| UE, devoirs, tâches | Base SwiftData locale dans le conteneur sandbox de l'app (`~/Library/Containers/…`) |
| Fichiers importés (sans vault) | `Application Support/…/Fichiers/<CODE-UE>/` dans le conteneur de l'app |
| Fichiers importés (avec vault) | Dossier d'attachements de votre vault Obsidian |
| Jeton Google, identifiants URCA | Trousseau macOS |
| Supports Moodle (hors PDF / images) | `~/Downloads/URCA/<CODE-UE>/` |

Rien n'est envoyé ailleurs que vers Google Calendar et le Moodle de l'URCA (si vous les avez connectés) et l'URL iCal que vous avez fournie.

## Compiler depuis les sources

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
