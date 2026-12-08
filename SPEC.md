# SPEC.md — Companion App macOS (Master CHPS - URCA Reims)

## 1. Vision & Stack Technique
Application native **macOS 14.0+ (Sonoma / Sequoia)** conçue pour un étudiant en **Master Calcul Haute Performance et Simulation (CHPS)** à l'Université de Reims Champagne-Ardenne (URCA).

* **Stack :** Swift 6, SwiftUI, SwiftData (persistance locale), PDFKit, QuickLook, FSEvents (synchronisation temps réel avec Obsidian).
* **Architecture :** MVVM modulaire, local-first, réactive au clavier (palette de commandes `Cmd+K`, raccourcis natifs `Cmd+N`, navigation rapide).

---

## 2. Direction Artistique, Anti-Slop & Design System (PRIORITAIRE)

### 2.1. Inspiration visuelle depuis la racine du projet
* Avant de coder la moindre vue, analyser **toutes les captures d'écran placées à la racine (`./*.png`, `./*.jpg`, `./*.webp`)**.
* Extraire fidèlement : palette de couleurs exacte (surfaces, élévations, couleurs d'accent), hiérarchie typographique, rayons de bordure (`cornerRadius`), transparence (`Materials` macOS), densité d'information et structure des cartes/dashboards.

### 2.2. Règles strictes issues des Skills UI/UX installés
L'interface doit appliquer les principes de **`taste-skill`**, **`impeccable`**, **`unslop`**, **`dashboard-design-skill`**, **`ui-ux-pro-max-skill`**, **`emilkowalski/skills`** et **`make-interfaces-feel-better`** adaptés à **SwiftUI natif** :
* **Zéro "AI Slop" :** Aucun dégradé violet générique, aucune carte uniforme sans hiérarchie, aucun texte de remplissage ni icône décorative inutile. Privilégier le contraste net, les alignements rigoureux (grille 4pt/8pt) et une vraie hiérarchie visuelle.
* **Dashboard & Densité maîtrisée (`dashboard-design-skill`) :** Organisation de type Bento / panneaux modulaires inspirée des captures d'écran, avec affichage clair des priorités (prochain cours, prochain rendu, progression par UE).
* **Micro-interactions & Tactilité (`emilkowalski/skills` & `make-interfaces-feel-better`) :**
  * Utiliser des animations physiques naturelles (`Animation.snappy`, `.spring(response: 0.28, dampingFraction: 0.82)`).
  * Retour visuel immédiat sur chaque action : survol (*hover states*), validation d'une tâche, glisser-déposer de fichiers, ouverture de tiroirs/modales, transitions fluides entre vues (`matchedGeometryEffect`).
* **Clarté des diagrammes & visualisations (`diagram-design`) :** Graphiques de charge de travail, barres de progression ECTS et plannings lisibles d'un coup d'œil sans surcharge visuelle.

---

## 3. Fonctionnalités Principales (Core Features)

### 3.1. Fiches Matières (Unités d'Enseignement - UE) & To-Do par matière
* Organisation par semestre (**M1 : S7/S8**, **M2 : S9/S10**).
* Chaque fiche matière regroupe :
  * Code UE, intitulé, enseignant(s), salle(s) (ex: Moulin de la Housse, UFR SEN), crédits ECTS et coefficients (CC / TP / CT).
  * Liste dédiée des **choses à faire** spécifiques à la matière (révisions, exercices, préparation de TP) avec cases à cocher animées et filtrage par statut.
  * Vue synthétique des devoirs à venir, notes Obsidian liées et fichiers importés.

### 3.2. Ajout de Devoirs & Synchronisation Automatique Calendrier
* Création rapide d'un devoir (`Cmd+N`) avec : titre, matière associée, type (`TP`, `Projet`, `Examen`, `Rendu`, `Soutenance`), date/heure d'échéance, priorité, lien de rendu (Moodle/Git) et consignes.
* **Push automatique vers Google Calendar :** À la création ou modification d'un devoir daté, création/mise à jour automatique d'un événement dans Google Calendar (calendrier dédié ou principal) avec rappel configurable et code couleur de la matière.

### 3.3. Intégration Google Calendar (Import & Vue unifiée)
* Connexion OAuth 2.0 (Google Sign-In macOS) pour importer les calendriers existants + support d'URL iCal (`.ics`) pour importer l'emploi du temps ADE de l'URCA.
* Vue Calendrier intégrée (Jour / Semaine / Mois) croisant les cours importés et les échéances de devoirs créées dans l'application.

### 3.4. Connexion Bidirectionnelle avec le Vault Obsidian
* Sélection du dossier racine du Vault Obsidian via `NSOpenPanel` avec persistance des droits macOS (*Security-Scoped Bookmark*).
* Association d'un dossier ou d'une note index `.md` à chaque matière.
* Lecture, création et édition rapide de notes Markdown directement dans l'app, avec support des wikilinks `[[...]]` et tags `#chps/...`.
* Surveillance temps réel du système de fichiers (`DispatchSource` / `FSEvents`) pour synchroniser immédiatement toute modification effectuée dans Obsidian.

### 3.5. Importation & Gestionnaire de Fichiers par Matière (PDF & Images)
* Zone de **Drag & Drop** (et sélecteur de fichiers) dans chaque fiche matière pour importer des **PDF** (cours, sujets de TP, articles) et des **images** (schémas, architectures parallèles, courbes de speedup).
* Classement automatique dans une arborescence structurée par matière (synchronisable dans un sous-dossier d'attachements du Vault Obsidian).
* Aperçu natif instantané via `PDFKit` et QuickLook (`QLPreviewPanel`).

---

## 4. Spécificités Master CHPS (Reims)

1. **Rendu LaTeX & Coloration Syntaxique HPC :** Support des équations mathématiques (`$...$`, `$$...$$` pour analyse numérique, EDP, algèbre linéaire) et blocs de code pour **C, C++, CUDA, OpenMP, MPI, Python, Fortran, Bash/Slurm**. 2. **Compagnon TP, Git & Cluster ROMEO (URCA) :** * Lien vers un dossier/dépôt Git local par TP ou projet (affichage de la branche courante, dernier commit, bouton d'ouverture directe dans Terminal / VS Code). * Tiroir mémo **Slurm / ROMEO** (commandes `sbatch`, `squeue -u $USER`, `sinfo`, `scancel`, modèles de scripts de soumission).
3. **Simulateur de Moyenne & Validation UE :** Calcul en direct des moyennes par UE selon les pondérations CC/TP/CT et simulation de validation du semestre.
4. **Suivi TER (M1) / Stage (M2) & BibTeX :** Suivi des jalons de recherche, gestion des articles PDF et stockage des références **BibTeX**.