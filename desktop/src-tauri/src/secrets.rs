//! Secrets dans le trousseau du système (Trousseau macOS, Gestionnaire d'identification Windows,
//! Secret Service sous Linux). Rien de sensible n'est écrit dans data.json.

use crate::error::{AppError, AppResult};

const SERVICE: &str = "fr.urca.chps.dashboard";

/// Sous Linux, le trousseau passe par Secret Service : sans démon actif, on dit quoi installer.
#[cfg(target_os = "linux")]
const HINT: &str = " (sous Linux, installe et démarre GNOME Keyring ou KWallet : paquet gnome-keyring ou kwalletmanager)";
#[cfg(not(target_os = "linux"))]
const HINT: &str = "";

fn entry(account: &str) -> AppResult<keyring::Entry> {
    keyring::Entry::new(SERVICE, account).map_err(|e| AppError::other(format!("Trousseau indisponible : {e}{HINT}")))
}

pub fn get(account: &str) -> AppResult<Option<String>> {
    match entry(account)?.get_password() {
        Ok(value) => Ok(Some(value)),
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(AppError::other(format!("Lecture du trousseau impossible : {e}{HINT}"))),
    }
}

pub fn set(account: &str, value: &str) -> AppResult<()> {
    entry(account)?.set_password(value).map_err(|e| AppError::other(format!("Écriture dans le trousseau impossible : {e}{HINT}")))
}

pub fn delete(account: &str) -> AppResult<()> {
    match entry(account)?.delete_credential() {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(AppError::other(format!("Suppression dans le trousseau impossible : {e}"))),
    }
}
