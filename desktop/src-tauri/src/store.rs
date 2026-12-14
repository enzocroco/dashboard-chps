//! Persistance : un document JSON unique dans le dossier de données de l'app, écrit de façon atomique.

use std::path::{Path, PathBuf};

use crate::error::AppResult;

pub struct Store {
    pub dir: PathBuf,
}

impl Store {
    pub fn new(dir: PathBuf) -> Self {
        let _ = std::fs::create_dir_all(&dir);
        Self { dir }
    }

    fn data_path(&self) -> PathBuf {
        self.dir.join("data.json")
    }

    /// Dossier des fichiers importés quand aucun Vault n'est connecté.
    pub fn files_root(&self) -> PathBuf {
        self.dir.join("Fichiers")
    }

    pub fn load(&self) -> AppResult<Option<String>> {
        let path = self.data_path();
        if !path.exists() {
            return Ok(None);
        }
        Ok(Some(std::fs::read_to_string(path)?))
    }

    /// Journal des erreurs de l'interface (app.log), tronqué au-delà de 512 Kio.
    pub fn log(&self, level: &str, message: &str) -> AppResult<()> {
        use std::io::Write;
        let path = self.dir.join("app.log");
        if std::fs::metadata(&path).map(|m| m.len() > 512 * 1024).unwrap_or(false) {
            let _ = std::fs::rename(&path, self.dir.join("app.old.log"));
        }
        let mut file = std::fs::OpenOptions::new().create(true).append(true).open(path)?;
        let line: String = message.chars().take(4000).collect();
        writeln!(file, "{} [{}] {}", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), level, line.replace('\n', " ⏎ "))?;
        Ok(())
    }

    pub fn save(&self, json: &str) -> AppResult<()> {
        // Vérifie que le document est valide avant d'écraser la version précédente.
        serde_json::from_str::<serde_json::Value>(json)?;
        write_atomic(&self.data_path(), json.as_bytes())?;
        Ok(())
    }
}

pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let temp = path.with_extension(format!("tmp-{}", uuid::Uuid::new_v4()));
    std::fs::write(&temp, bytes)?;
    std::fs::rename(&temp, path).inspect_err(|_| {
        let _ = std::fs::remove_file(&temp);
    })
}
