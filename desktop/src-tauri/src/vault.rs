//! Vault Obsidian : indexation des notes Markdown, lecture/écriture et surveillance du dossier.

use std::collections::{HashMap, HashSet};
use std::path::{Component, Path, PathBuf};
use std::sync::{mpsc, LazyLock, Mutex};
use std::time::{Duration, UNIX_EPOCH};

use regex::Regex;
use serde::Serialize;
use tauri::{AppHandle, Emitter};

use crate::error::{AppError, AppResult};

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Note {
    pub path: String,
    pub title: String,
    pub tags: Vec<String>,
    pub links: Vec<String>,
    /// Millisecondes depuis 1970.
    pub modified: f64,
    pub excerpt: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub notes: Vec<Note>,
    pub folders: Vec<String>,
    pub has_obsidian: bool,
}

#[derive(Default)]
pub struct Vault {
    root: Mutex<Option<PathBuf>>,
    cache: Mutex<HashMap<String, Note>>,
    watcher: Mutex<Option<notify::RecommendedWatcher>>,
}

/// Chemin relatif avec `/`, quel que soit le système.
pub fn relative(path: &Path, root: &Path) -> String {
    path.strip_prefix(root)
        .unwrap_or(path)
        .components()
        .filter_map(|c| match c {
            Component::Normal(part) => Some(part.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}

/// Résout un chemin relatif sans jamais sortir du dossier racine.
pub fn resolve(root: &Path, relative: &str) -> AppResult<PathBuf> {
    let mut path = root.to_path_buf();
    for part in relative.split(['/', '\\']) {
        match part {
            "" | "." => continue,
            ".." => return Err(AppError::other("Chemin refusé.")),
            part => path.push(part),
        }
    }
    Ok(path)
}

fn is_hidden(relative: &str) -> bool {
    relative.split('/').any(|part| part.starts_with('.'))
}

impl Vault {
    pub fn root(&self) -> Option<PathBuf> {
        self.root.lock().unwrap().clone()
    }

    pub fn open(&self, app: &AppHandle, root: PathBuf) -> AppResult<Snapshot> {
        if !root.is_dir() {
            return Err(AppError::other("Dossier du Vault introuvable."));
        }
        self.close();
        *self.root.lock().unwrap() = Some(root.clone());
        self.start_watching(app, root)?;
        Ok(self.index())
    }

    pub fn close(&self) {
        *self.watcher.lock().unwrap() = None;
        *self.root.lock().unwrap() = None;
        self.cache.lock().unwrap().clear();
    }

    fn start_watching(&self, app: &AppHandle, root: PathBuf) -> AppResult<()> {
        use notify::{RecursiveMode, Watcher};
        let (sender, receiver) = mpsc::channel::<Vec<PathBuf>>();
        let mut watcher = notify::recommended_watcher(move |result: notify::Result<notify::Event>| {
            if let Ok(event) = result {
                let _ = sender.send(event.paths);
            }
        })
        .map_err(|e| AppError::other(format!("Surveillance du Vault impossible : {e}")))?;
        watcher
            .watch(&root, RecursiveMode::Recursive)
            .map_err(|e| AppError::other(format!("Surveillance du Vault impossible : {e}")))?;
        *self.watcher.lock().unwrap() = Some(watcher);
        let app = app.clone();
        // Regroupe les rafales d'événements (350 ms), comme la version macOS.
        std::thread::spawn(move || {
            while let Ok(first) = receiver.recv() {
                let mut changed: HashSet<String> = first.iter().map(|p| relative(p, &root)).collect();
                while let Ok(more) = receiver.recv_timeout(Duration::from_millis(350)) {
                    changed.extend(more.iter().map(|p| relative(p, &root)));
                }
                let relevant: Vec<String> = changed.into_iter().filter(|p| !p.is_empty() && !is_hidden(p)).collect();
                if !relevant.is_empty() && app.emit("vault:changed", relevant).is_err() {
                    break;
                }
            }
        });
        Ok(())
    }

    pub fn index(&self) -> Snapshot {
        let Some(root) = self.root() else {
            return Snapshot { notes: vec![], folders: vec![], has_obsidian: false };
        };
        let mut notes = Vec::new();
        let mut folders = Vec::new();
        let mut seen = HashSet::new();
        let mut cache = self.cache.lock().unwrap();
        let walker = walkdir::WalkDir::new(&root).min_depth(1).into_iter().filter_entry(|e| !e.file_name().to_string_lossy().starts_with('.'));
        for entry in walker.filter_map(Result::ok) {
            let rel = relative(entry.path(), &root);
            if entry.file_type().is_dir() {
                folders.push(rel);
                continue;
            }
            if entry.path().extension().map(|e| e.to_string_lossy().to_lowercase()) != Some("md".into()) {
                continue;
            }
            let modified = entry
                .metadata()
                .ok()
                .and_then(|m| m.modified().ok())
                .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as f64)
                .unwrap_or(0.0);
            seen.insert(rel.clone());
            if let Some(cached) = cache.get(&rel).filter(|n| n.modified == modified) {
                notes.push(cached.clone());
                continue;
            }
            let Ok(text) = std::fs::read_to_string(entry.path()) else { continue };
            let note = summary(&text, &rel, modified);
            cache.insert(rel, note.clone());
            notes.push(note);
        }
        cache.retain(|k, _| seen.contains(k));
        notes.sort_by(|a, b| b.modified.total_cmp(&a.modified));
        folders.sort_by_key(|f| f.to_lowercase());
        Snapshot { notes, folders, has_obsidian: root.join(".obsidian").is_dir() }
    }

    pub fn path(&self, relative: &str) -> AppResult<PathBuf> {
        let root = self.root().ok_or_else(|| AppError::other("Aucun Vault connecté."))?;
        resolve(&root, relative)
    }

    pub fn read(&self, relative: &str) -> AppResult<String> {
        Ok(std::fs::read_to_string(self.path(relative)?)?)
    }

    pub fn write(&self, relative: &str, text: &str) -> AppResult<()> {
        crate::store::write_atomic(&self.path(relative)?, text.as_bytes())?;
        Ok(())
    }
}

// MARK: Analyse Markdown (résumé d'une note)

pub fn summary(text: &str, path: &str, modified: f64) -> Note {
    let (front, body) = split_front_matter(text);
    let base = Path::new(path).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let mut title = front.get("title").map(|t| unquote(t)).unwrap_or_default();
    if title.is_empty() {
        if let Some(heading) = body.lines().find(|l| l.starts_with("# ")) {
            title = heading[2..].trim().to_string();
        }
    }
    if title.is_empty() {
        title = base;
    }
    let mut tags: HashSet<String> = front_matter_list(front.get("tags").map(String::as_str)).into_iter().map(|t| t.to_lowercase()).collect();
    tags.extend(inline_tags(&body));
    let mut tags: Vec<String> = tags.into_iter().collect();
    tags.sort();
    let excerpt = body
        .lines()
        .map(str::trim)
        .find(|l| !l.is_empty() && !l.starts_with('#') && !l.starts_with("```") && !l.starts_with("$$") && !l.starts_with("---"))
        .map(|l| l.chars().take(140).collect())
        .unwrap_or_default();
    Note { path: path.to_string(), title, tags, links: wikilinks(&body), modified, excerpt }
}

pub fn split_front_matter(text: &str) -> (HashMap<String, String>, String) {
    let normalized = text.replace("\r\n", "\n");
    let Some(rest) = normalized.strip_prefix("---\n") else { return (HashMap::new(), normalized) };
    let Some(end) = rest.find("\n---") else { return (HashMap::new(), normalized) };
    let mut values: HashMap<String, String> = HashMap::new();
    let mut current: Option<String> = None;
    for line in rest[..end].split('\n') {
        let trimmed = line.trim();
        if let (Some(item), Some(key)) = (trimmed.strip_prefix("- "), current.as_ref()) {
            let entry = values.entry(key.clone()).or_default();
            if !entry.is_empty() {
                entry.push(',');
            }
            entry.push_str(item);
        } else if let Some(colon) = line.find(':').filter(|_| !line.starts_with(' ')) {
            let key = line[..colon].trim().to_lowercase();
            values.insert(key.clone(), line[colon + 1..].trim().to_string());
            current = Some(key);
        }
    }
    let after = &rest[end + 4..];
    let body = after.find('\n').map(|i| after[i + 1..].to_string()).unwrap_or_default();
    (values, body)
}

pub fn front_matter_list(raw: Option<&str>) -> Vec<String> {
    let Some(raw) = raw else { return vec![] };
    raw.trim_matches(|c| c == '[' || c == ']' || c == ' ')
        .split(',')
        .map(|t| unquote(t).trim_matches(|c| c == '#' || c == ' ').to_string())
        .filter(|t| !t.is_empty())
        .collect()
}

pub fn inline_tags(body: &str) -> HashSet<String> {
    static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?:^|\s)#([\p{L}\p{N}_\-/]+)").unwrap());
    let mut tags = HashSet::new();
    let mut in_code = false;
    for line in body.split('\n') {
        if line.trim().starts_with("```") {
            in_code = !in_code;
            continue;
        }
        if in_code {
            continue;
        }
        for capture in TAG.captures_iter(line) {
            let tag = &capture[1];
            if tag.chars().any(char::is_alphabetic) {
                tags.insert(tag.to_lowercase());
            }
        }
    }
    tags
}

pub fn wikilinks(body: &str) -> Vec<String> {
    static LINK: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\[\[([^\]\|#]+)(?:#[^\]\|]*)?(?:\|[^\]]*)?\]\]").unwrap());
    LINK.captures_iter(body).map(|c| c[1].trim().to_string()).collect()
}

fn unquote(value: &str) -> String {
    value.trim_matches(|c| c == '"' || c == '\'' || c == ' ').to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn summarizes_note() {
        let text = "---\ntitle: \"MPI\"\ntags:\n  - chps/chps-701\n  - hpc\n---\n# Ignoré\nCommunications #mpi/collectives et [[Notes OpenMP|omp]].\n```c\n#include <mpi.h>\n```\n";
        let note = summary(text, "CHPS/CHPS-701/MPI.md", 1.0);
        assert_eq!(note.title, "MPI");
        assert_eq!(note.tags, ["chps/chps-701", "hpc", "mpi/collectives"]);
        assert_eq!(note.links, ["Notes OpenMP"]);
        assert_eq!(note.excerpt, "Communications #mpi/collectives et [[Notes OpenMP|omp]].");
    }

    #[test]
    fn refuses_escaping_paths() {
        let root = Path::new("/tmp/vault");
        assert!(resolve(root, "../etc/passwd").is_err());
        assert_eq!(resolve(root, "a/b.md").unwrap(), root.join("a").join("b.md"));
    }
}
