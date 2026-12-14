use serde::Serialize;

/// Erreur renvoyée au front : `kind` permet de distinguer les échecs d'authentification.
#[derive(Debug, Clone, Serialize)]
pub struct AppError {
    pub kind: &'static str,
    pub message: String,
}

impl AppError {
    pub fn new(kind: &'static str, message: impl Into<String>) -> Self {
        Self { kind, message: message.into() }
    }
    pub fn other(message: impl Into<String>) -> Self {
        Self::new("other", message)
    }
    /// Identifiants absents.
    pub fn no_credentials() -> Self {
        Self::new("noCredentials", "Aucun identifiant URCA enregistré. Connecte-toi dans Réglages → Moodle.")
    }
    /// Refus du CAS : ne jamais réessayer automatiquement.
    pub fn rejected(message: impl Into<String>) -> Self {
        Self::new("rejected", message)
    }
    pub fn expired() -> Self {
        Self::new("expired", "La session Moodle expire aussitôt après la connexion.")
    }
    pub fn http(status: u16, message: Option<String>) -> Self {
        let suffix = message.map(|m| format!(" : {m}")).unwrap_or_default();
        Self::new("http", format!("Moodle a répondu HTTP {status}{suffix}."))
    }
    pub fn unexpected(message: impl Into<String>) -> Self {
        Self::new("unexpected", message)
    }
    pub fn refused(message: impl Into<String>) -> Self {
        Self::new("refused", message)
    }
}

impl std::fmt::Display for AppError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}

impl From<std::io::Error> for AppError {
    fn from(error: std::io::Error) -> Self {
        Self::other(error.to_string())
    }
}

impl From<reqwest::Error> for AppError {
    fn from(error: reqwest::Error) -> Self {
        if error.is_timeout() {
            Self::other("Le serveur ne répond pas (délai dépassé).")
        } else if error.is_connect() {
            Self::other("Connexion impossible : vérifie ta connexion Internet.")
        } else {
            Self::other(format!("Erreur réseau : {error}"))
        }
    }
}

impl From<serde_json::Error> for AppError {
    fn from(error: serde_json::Error) -> Self {
        Self::other(format!("Données illisibles : {error}"))
    }
}

pub type AppResult<T> = Result<T, AppError>;
