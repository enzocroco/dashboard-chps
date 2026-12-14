//! Connexion au CAS de l'URCA (cas.univ-reims.fr), partagée par Moodle, le webmail et THoR.
//! Portage de `Services/CASLogin.swift`.

use std::time::Duration;

use reqwest::Method;

use crate::error::{AppError, AppResult};
use crate::moodle::html::{self, Page};
use crate::moodle::http::{form_encode, MoodleHttp, Response};
use crate::moodle::{Credentials, CAS_HOST};

/// Si `response` est la page de connexion du CAS, envoie le formulaire avec les identifiants et renvoie
/// la réponse du service après redirection. Sinon (session CAS déjà ouverte), la renvoie telle quelle.
///
/// Renvoie une erreur `rejected` quand le CAS refuse : l'appelant doit alors cesser de réessayer
/// avec ces identifiants (risque de blocage du compte).
pub async fn complete(response: Response, http: &MoodleHttp, credentials: &Credentials) -> AppResult<Response> {
    if response.url.host_str() != Some(CAS_HOST) {
        return Ok(response);
    }
    let changed = || AppError::unexpected("Formulaire CAS introuvable : la page de connexion a changé.");
    let (mut fields, action) = {
        let page = Page::new(response.url.clone(), &response.body);
        let form = page.first("form#fm1").ok_or_else(changed)?;
        let mut fields: Vec<(String, String)> = Vec::new();
        for input in form.select(&html::selector("input[type=hidden][name]")) {
            let name = input.value().attr("name").unwrap_or_default().to_string();
            fields.push((name, input.value().attr("value").unwrap_or_default().to_string()));
        }
        (fields, form.value().attr("action").unwrap_or("login").to_string())
    };
    if !fields.iter().any(|(k, _)| k == "execution") {
        return Err(changed());
    }
    fields.push(("username".into(), credentials.username.clone()));
    fields.push(("password".into(), credentials.password.clone()));
    let target = response.url.join(&action).map_err(|_| AppError::unexpected("Adresse du formulaire CAS invalide."))?;
    let result = http
        .request(target, Method::POST, Some(form_encode(&fields)), Some("application/x-www-form-urlencoded"), Duration::from_secs(30))
        .await?;

    if result.url.host_str() != Some(CAS_HOST) {
        return Ok(result);
    }
    if result.status == 401 {
        return Err(AppError::rejected("Le CAS a refusé l'identifiant ou le mot de passe. Vérifie-les dans Réglages → Moodle."));
    }
    let page = Page::new(result.url.clone(), &result.body);
    let title = html::text(page.first("h1, h2, title"));
    let quoted = if title.is_empty() { String::new() } else { format!(" : « {title} »") };
    Err(AppError::rejected(format!(
        "Le CAS demande une étape supplémentaire (double authentification, mot de passe expiré…){quoted}. \
         Connecte-toi une fois dans ton navigateur, puis réessaie."
    )))
}
