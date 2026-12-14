//! Fichiers de cours (PDF, images) : copie dans le Vault ou dans le dossier de l'app, listes et corbeille.

use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::error::{AppError, AppResult};

const IMAGE_EXTENSIONS: [&str; 9] = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp"];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Entry {
    pub name: String,
    pub byte_size: u64,
    pub is_pdf: bool,
}

pub fn extension(path: &Path) -> String {
    path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default()
}

pub fn is_accepted(path: &Path) -> bool {
    let ext = extension(path);
    ext == "pdf" || IMAGE_EXTENSIONS.contains(&ext.as_str())
}

/// Nom libre dans `directory` : « nom 2.pdf », « nom 3.pdf »…
pub fn unique_path(directory: &Path, name: &str) -> PathBuf {
    let candidate = directory.join(name);
    if !candidate.exists() {
        return candidate;
    }
    let stem = Path::new(name).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let ext = Path::new(name).extension().map(|e| e.to_string_lossy().into_owned());
    (2..)
        .map(|i| directory.join(match &ext {
            Some(ext) => format!("{stem} {i}.{ext}"),
            None => format!("{stem} {i}"),
        }))
        .find(|p| !p.exists())
        .unwrap()
}

pub fn copy_into(source: &Path, directory: &Path, keep_source: bool) -> AppResult<Entry> {
    let name = source.file_name().ok_or_else(|| AppError::other("Nom de fichier invalide."))?.to_string_lossy().into_owned();
    std::fs::create_dir_all(directory)?;
    let destination = unique_path(directory, &name);
    if keep_source {
        std::fs::copy(source, &destination)?;
    } else if std::fs::rename(source, &destination).is_err() {
        // Volumes différents : copie puis suppression.
        std::fs::copy(source, &destination)?;
        let _ = std::fs::remove_file(source);
    }
    if !keep_source {
        // Dossier temporaire d'un téléchargement Moodle : supprimé une fois vide.
        if let Some(parent) = source.parent().filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().starts_with("moodle-"))) {
            let _ = std::fs::remove_dir(parent);
        }
    }
    describe(&destination)
}

pub fn describe(path: &Path) -> AppResult<Entry> {
    Ok(Entry {
        name: path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default(),
        byte_size: std::fs::metadata(path)?.len(),
        is_pdf: extension(path) == "pdf",
    })
}

pub fn list_accepted(directory: &Path) -> Vec<Entry> {
    let Ok(read) = std::fs::read_dir(directory) else { return vec![] };
    read.filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.is_file() && is_accepted(p) && !p.file_name().map(|n| n.to_string_lossy().starts_with('.')).unwrap_or(true))
        .filter_map(|p| describe(&p).ok())
        .collect()
}

pub fn move_to_trash(path: &Path) -> AppResult<()> {
    if !path.exists() {
        return Ok(());
    }
    trash::delete(path).map_err(|e| AppError::other(format!("Mise à la corbeille impossible : {e}")))
}
