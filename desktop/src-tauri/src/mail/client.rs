//! Accès au webmail étudiant URCA (Roundcube) au nom de l'utilisateur, via le CAS.
//! Portage de `RoundcubeClient.swift`.
//!
//! Roundcube n'a pas d'API publique : le client rejoue les requêtes de l'interface web
//! (actions `_remote=1` authentifiées par le jeton `X-Roundcube-Request`) et lit le HTML des aperçus.
//! Le mot de passe n'est envoyé qu'au CAS ; les cookies ne quittent jamais roundcube/cas.univ-reims.fr.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::Duration;

use base64::Engine;
use regex::Regex;
use reqwest::Method;
use serde_json::Value;
use url::Url;

use super::parser;
use super::*;
use crate::error::{AppError, AppResult};
use crate::moodle::http::{form_encode, MoodleHttp, Response};
use crate::moodle::{Credentials, CAS_HOST};

const TIMEOUT: Duration = Duration::from_secs(30);
/// Images internes intégrées au message : au plus 40, 8 Mo chacune.
const MAX_INLINE_IMAGES: usize = 40;
const MAX_INLINE_BYTES: usize = 8 * 1024 * 1024;
pub const MAX_DOWNLOAD_BYTES: u64 = 200 * 1024 * 1024;

fn expired() -> AppError {
    AppError::new("expired", "La session du webmail expire aussitôt après la connexion. Réessaie dans un instant.")
}

enum Outcome {
    Json(Value),
    Expired,
}

pub enum Flag {
    Read,
    Unread,
    Flagged,
    Unflagged,
}

impl Flag {
    fn as_str(&self) -> &'static str {
        match self {
            Flag::Read => "read",
            Flag::Unread => "unread",
            Flag::Flagged => "flagged",
            Flag::Unflagged => "unflagged",
        }
    }
}

pub struct RoundcubeClient {
    http: Mutex<Arc<MoodleHttp>>,
    credentials: Mutex<Option<Credentials>>,
    token: Mutex<Option<String>>,
    rejection: Mutex<Option<AppError>>,
    login_lock: tokio::sync::Mutex<()>,
    pub temp_dir: PathBuf,
}

impl RoundcubeClient {
    pub fn new(temp_dir: PathBuf) -> Self {
        Self {
            http: Mutex::new(Arc::new(MoodleHttp::with_hosts(&ALLOWED_HOSTS))),
            credentials: Mutex::new(None),
            token: Mutex::new(None),
            rejection: Mutex::new(None),
            login_lock: tokio::sync::Mutex::new(()),
            temp_dir,
        }
    }

    fn http(&self) -> Arc<MoodleHttp> {
        self.http.lock().unwrap().clone()
    }

    fn token(&self) -> String {
        self.token.lock().unwrap().clone().unwrap_or_default()
    }

    fn has_session(&self) -> bool {
        self.token.lock().unwrap().is_some()
    }

    fn drop_session(&self) {
        *self.token.lock().unwrap() = None;
    }

    /// Change d'identifiants (ou les retire) : toute session ouverte est oubliée.
    pub fn use_credentials(&self, credentials: Option<Credentials>) {
        *self.credentials.lock().unwrap() = credentials;
        *self.token.lock().unwrap() = None;
        *self.rejection.lock().unwrap() = None;
        *self.http.lock().unwrap() = Arc::new(MoodleHttp::with_hosts(&ALLOWED_HOSTS));
    }

    // MARK: Session

    /// Ouvre (ou rouvre) la session et renvoie les dossiers.
    pub async fn connect(&self) -> AppResult<Bootstrap> {
        self.drop_session();
        self.login().await
    }

    async fn login(&self) -> AppResult<Bootstrap> {
        // Une seule connexion à la fois : les appels concurrents attendent la même.
        let _guard = self.login_lock.lock().await;
        if let Some(rejection) = self.rejection.lock().unwrap().clone() {
            return Err(rejection);
        }
        let credentials = self.credentials.lock().unwrap().clone();
        let Some(credentials) = credentials.filter(|c| !c.username.is_empty() && !c.password.is_empty()) else {
            return Err(AppError::no_credentials());
        };
        let http = self.http();
        let response = http.request(Url::parse(INBOX_URL).unwrap(), Method::GET, None, None, TIMEOUT).await?;
        let response = match crate::cas::complete(response, &http, &credentials).await {
            Ok(response) => response,
            Err(error) => {
                if error.kind == "rejected" {
                    *self.rejection.lock().unwrap() = Some(error.clone());
                }
                return Err(error);
            }
        };
        let html = response.text();
        let env = parser::env(&html).filter(|env| env.contains_key("mailboxes"));
        let token = env.as_ref().and_then(|env| env.get("request_token")).and_then(Value::as_str).filter(|t| !t.is_empty());
        let (Some(env), Some(token), true) = (env.as_ref(), token, response.url.host_str() == Some(HOST)) else {
            return Err(AppError::unexpected(format!(
                "Connexion CAS réussie, mais le webmail n'a pas ouvert la boîte de réception ({}, HTTP {}).",
                response.url.path(),
                response.status
            )));
        };
        *self.token.lock().unwrap() = Some(token.to_string());
        let quota = env.get("quota").and_then(Value::as_object);
        Ok(Bootstrap {
            folders: parser::folders(env),
            quota_percent: quota.and_then(|q| crate::moodle::html::json::int(q.get("percent"))),
            quota_text: quota.and_then(|q| q.get("title")).and_then(Value::as_str).map(plain),
        })
    }

    async fn ensure_session(&self) -> AppResult<()> {
        if !self.has_session() {
            self.login().await?;
        }
        Ok(())
    }

    // MARK: Requêtes

    fn ajax_headers(&self) -> [(&'static str, String); 2] {
        [("X-Roundcube-Request", self.token()), ("X-Requested-With", "XMLHttpRequest".into())]
    }

    /// Action AJAX : renvoie le JSON, en se reconnectant une fois si la session a expiré.
    async fn remote(&self, query: &[(&str, &str)], form: Option<Vec<(String, String)>>) -> AppResult<Value> {
        self.ensure_session().await?;
        for attempt in 0..2 {
            match self.remote_once(query, form.clone()).await? {
                Outcome::Json(json) => return Ok(json),
                Outcome::Expired if attempt == 0 => {
                    self.drop_session();
                    self.login().await?;
                }
                Outcome::Expired => {}
            }
        }
        Err(expired())
    }

    async fn remote_once(&self, query: &[(&str, &str)], form: Option<Vec<(String, String)>>) -> AppResult<Outcome> {
        let mut params = vec![("_task", "mail")];
        params.extend_from_slice(query);
        params.push(("_remote", "1"));
        let target = url(&params);
        let headers = self.ajax_headers();
        let http = self.http();
        let response = match form {
            Some(mut fields) => {
                fields.push(("_token".into(), self.token()));
                http.request_with(target, Method::POST, Some(form_encode(&fields)), Some("application/x-www-form-urlencoded"), &headers, TIMEOUT)
                    .await?
            }
            None => http.request_with(target, Method::GET, None, None, &headers, TIMEOUT).await?,
        };
        Ok(outcome(&response))
    }

    /// Page HTML (aperçu, rédaction), avec reconnexion si le CAS ou Roundcube la refuse.
    async fn page(&self, query: &[(&str, &str)]) -> AppResult<Response> {
        self.ensure_session().await?;
        for attempt in 0..2 {
            let response = self.http().request(url(query), Method::GET, None, None, TIMEOUT).await?;
            let is_expired = response.url.host_str() != Some(HOST)
                || response.text().contains("\"task\":\"login\"")
                || response.url.query().is_some_and(|q| q.contains("_task=login"));
            if !is_expired {
                return Ok(response);
            }
            if attempt == 0 {
                self.drop_session();
                self.login().await?;
            }
        }
        Err(expired())
    }

    // MARK: Lecture

    pub async fn list(&self, mailbox: &str, page: i64, query: Option<&str>, search_id: Option<&str>) -> AppResult<ListPage> {
        let trimmed = query.map(str::trim).unwrap_or_default();
        let page_text = page.to_string();
        let json = if !trimmed.is_empty() && search_id.is_none() {
            self.remote(
                &[("_action", "search"), ("_q", trimmed), ("_headers", "subject,from,to,cc"), ("_mbox", mailbox), ("_filter", "ALL"), ("_scope", "base")],
                None,
            )
            .await?
        } else {
            let mut params = vec![("_action", "list"), ("_mbox", mailbox), ("_page", page_text.as_str())];
            if let (false, Some(id)) = (trimmed.is_empty(), search_id) {
                params.push(("_search", id));
            }
            self.remote(&params, None).await?
        };
        check(&json)?;
        let keep = if trimmed.is_empty() { None } else { search_id.map(str::to_string) };
        Ok(parser::list_page(&json, mailbox, keep))
    }

    pub async fn unread_counts(&self) -> AppResult<HashMap<String, i64>> {
        let json = self.remote(&[("_action", "getunread")], None).await?;
        Ok(parser::unread_counts(json.get("exec").and_then(Value::as_str).unwrap_or_default()))
    }

    /// Ouvre un message (Roundcube le marque comme lu). Les images internes sont intégrées au corps.
    pub async fn message(&self, uid: i64, mailbox: &str, allow_remote: bool) -> AppResult<Message> {
        let uid_text = uid.to_string();
        let mut query = vec![("_task", "mail"), ("_action", "preview"), ("_uid", uid_text.as_str()), ("_mbox", mailbox), ("_framed", "1")];
        if allow_remote {
            query.push(("_safe", "1"));
        }
        let response = self.page(&query).await?;
        if response.status != 200 {
            return Err(AppError::unexpected(format!("Message introuvable (HTTP {}). Il a peut-être été déplacé.", response.status)));
        }
        let mut message = parser::message(&response.text(), uid, mailbox, allow_remote);
        message.body_html = self.inline_resources(&message.body_html).await;
        Ok(message)
    }

    /// Remplace les ressources internes à Roundcube (images intégrées, icônes) par des `data:` URI,
    /// et rend absolus les liens internes (ouverts ensuite dans le navigateur).
    async fn inline_resources(&self, body: &str) -> String {
        static RESOURCE: LazyLock<Regex> = LazyLock::new(|| {
            Regex::new(r#"\b(src|background|href)="((?:\./|static\.php/|program/|skins/)[^"]*)""#).unwrap()
        });
        let base = Url::parse(BASE).unwrap();
        let mut fetched: HashMap<String, Option<String>> = HashMap::new();
        for caps in RESOURCE.captures_iter(body) {
            let (attribute, path) = (&caps[1], caps[2].to_string());
            if attribute == "href" || fetched.contains_key(&path) || fetched.len() >= MAX_INLINE_IMAGES {
                continue;
            }
            let data = self.resource(&base, &decode_entities(&path)).await.ok().map(|(bytes, mime)| {
                format!("data:{};base64,{}", if mime.is_empty() { "application/octet-stream" } else { &mime }, base64::engine::general_purpose::STANDARD.encode(bytes))
            });
            fetched.insert(path, data);
        }
        RESOURCE
            .replace_all(body, |caps: &regex::Captures| {
                let (attribute, path) = (&caps[1], &caps[2]);
                let value = match fetched.get(path) {
                    Some(Some(data)) if attribute != "href" => data.clone(),
                    _ => base.join(&decode_entities(path)).map(|u| escape_html(u.as_str())).unwrap_or_default(),
                };
                format!("{attribute}=\"{value}\"")
            })
            .into_owned()
    }

    async fn resource(&self, base: &Url, path: &str) -> AppResult<(Vec<u8>, String)> {
        let target = base.join(path).map_err(|_| AppError::unexpected("Ressource refusée."))?;
        if target.host_str() != Some(HOST) || !target.path().starts_with(base.path()) {
            return Err(AppError::unexpected("Ressource refusée."));
        }
        let response = self.http().request(target, Method::GET, None, None, TIMEOUT).await?;
        if response.status != 200 || response.url.host_str() != Some(HOST) || response.body.len() > MAX_INLINE_BYTES {
            return Err(AppError::unexpected("Ressource indisponible."));
        }
        let mime = response.content_type.split(';').next().unwrap_or_default().trim().to_string();
        Ok((response.body, mime))
    }

    /// Télécharge une pièce jointe dans un dossier temporaire, sous son nom.
    pub async fn download_attachment(&self, uid: i64, mailbox: &str, part: &str, name: &str) -> AppResult<PathBuf> {
        self.ensure_session().await?;
        let token = self.token();
        let uid_text = uid.to_string();
        let target = url(&[
            ("_task", "mail"),
            ("_action", "get"),
            ("_uid", &uid_text),
            ("_mbox", mailbox),
            ("_part", part),
            ("_download", "1"),
            ("_token", &token),
        ]);
        let download = self.http().download(target, &self.temp_dir, MAX_DOWNLOAD_BYTES).await?;
        if download.status != 200 || download.url.host_str() != Some(HOST) {
            if download.url.host_str() != Some(CAS_HOST) {
                let _ = std::fs::remove_file(&download.path);
            }
            self.drop_session();
            return Err(AppError::unexpected(format!("Téléchargement refusé (HTTP {}).", download.status)));
        }
        let folder = self.temp_dir.join(format!("mail-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&folder)?;
        let target = folder.join(safe_file_name(name));
        std::fs::rename(&download.path, &target).or_else(|_| std::fs::copy(&download.path, &target).map(|_| ()))?;
        let _ = std::fs::remove_file(&download.path);
        Ok(target)
    }

    pub async fn autocomplete(&self, text: &str) -> AppResult<Vec<String>> {
        let request_id = chrono::Utc::now().timestamp().to_string();
        let json = self.remote(&[("_action", "autocomplete"), ("_search", text), ("_reqid", &request_id)], None).await?;
        let exec = json.get("exec").and_then(Value::as_str).unwrap_or_default();
        for call in parser::calls(exec) {
            if call.name != "ksearch_query_results" {
                continue;
            }
            let entries = call.args.first().and_then(Value::as_array).cloned().unwrap_or_default();
            return Ok(entries
                .iter()
                .filter_map(|entry| match entry {
                    Value::Object(map) => map.get("name").and_then(Value::as_str).map(decode_entities),
                    Value::String(s) => Some(decode_entities(s)),
                    _ => None,
                })
                .collect());
        }
        Ok(Vec::new())
    }

    // MARK: Actions

    pub async fn mark(&self, uids: &[i64], mailbox: &str, flag: Flag) -> AppResult<()> {
        let form = vec![("_uid".into(), uid_list(uids)), ("_flag".into(), flag.as_str().into()), ("_mbox".into(), mailbox.into())];
        check(&self.remote(&[("_action", "mark")], Some(form)).await?)
    }

    pub async fn move_to(&self, uids: &[i64], mailbox: &str, target: &str) -> AppResult<()> {
        let form = vec![("_uid".into(), uid_list(uids)), ("_mbox".into(), mailbox.into()), ("_target_mbox".into(), target.into())];
        check(&self.remote(&[("_action", "move")], Some(form)).await?)
    }

    /// Suppression définitive (dans la corbeille ou les indésirables uniquement : ailleurs, on déplace vers la corbeille).
    pub async fn delete_permanently(&self, uids: &[i64], mailbox: &str) -> AppResult<()> {
        let form = vec![("_uid".into(), uid_list(uids)), ("_mbox".into(), mailbox.into())];
        check(&self.remote(&[("_action", "delete")], Some(form)).await?)
    }

    // MARK: Rédaction

    pub async fn compose(&self, mode: &ComposeMode) -> AppResult<Draft> {
        let mut query: Vec<(&str, String)> = vec![("_task", "mail".into()), ("_action", "compose".into())];
        match mode {
            ComposeMode::New { to, subject } => {
                if !to.is_empty() {
                    query.push(("_to", to.clone()));
                }
                if !subject.is_empty() {
                    query.push(("_subject", subject.clone()));
                }
            }
            ComposeMode::Reply { uid, mailbox } => query.extend([("_reply_uid", uid.to_string()), ("_mbox", mailbox.clone())]),
            ComposeMode::ReplyAll { uid, mailbox } => {
                query.extend([("_reply_uid", uid.to_string()), ("_mbox", mailbox.clone()), ("_all", "all".into())])
            }
            ComposeMode::Forward { uid, mailbox } => query.extend([("_forward_uid", uid.to_string()), ("_mbox", mailbox.clone())]),
            ComposeMode::Draft { uid, mailbox } => query.extend([("_draft_uid", uid.to_string()), ("_mbox", mailbox.clone())]),
        }
        let pairs: Vec<(&str, &str)> = query.iter().map(|(k, v)| (*k, v.as_str())).collect();
        let response = self.page(&pairs).await?;
        let mut draft = parser::draft(&response.text(), mode).ok_or_else(|| {
            AppError::unexpected(format!("Le webmail n'a pas ouvert de fenêtre de rédaction (HTTP {}).", response.status))
        })?;
        if let ComposeMode::New { to, .. } = mode {
            if draft.to.is_empty() {
                draft.to = to.clone();
            }
        }
        Ok(draft)
    }

    /// Ajoute une pièce jointe à la session de rédaction.
    pub async fn attach(&self, file: &Path, compose_id: &str, max_size: i64) -> AppResult<ComposeAttachment> {
        self.ensure_session().await?;
        let name = file.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "fichier".into());
        let size = std::fs::metadata(file)?.len();
        if max_size > 0 && size > max_size as u64 {
            return Err(AppError::refused(format!("« {name} » dépasse la taille maximale de {}.", human_size(max_size as u64))));
        }
        let contents = tokio::fs::read(file).await?;
        let boundary = format!("----chps{}", uuid::Uuid::new_v4().simple());
        let quoted = name.replace('"', "'").replace(['\r', '\n'], "");
        let mut body = format!("--{boundary}\r\nContent-Disposition: form-data; name=\"_token\"\r\n\r\n{}\r\n", self.token()).into_bytes();
        body.extend(
            format!("--{boundary}\r\nContent-Disposition: form-data; name=\"_attachments[]\"; filename=\"{quoted}\"\r\nContent-Type: application/octet-stream\r\n\r\n")
                .into_bytes(),
        );
        body.extend(contents);
        body.extend(format!("\r\n--{boundary}--\r\n").into_bytes());

        let upload_id = format!("upload{}", chrono::Utc::now().timestamp_millis());
        let target = url(&[("_task", "mail"), ("_action", "upload"), ("_id", compose_id), ("_uploadid", &upload_id), ("_from", "compose"), ("_remote", "1")]);
        let length = body.len() as u64;
        let headers = self.ajax_headers();
        let response = self
            .http()
            .upload_with(target, reqwest::Body::from(body), length, &format!("multipart/form-data; boundary={boundary}"), &headers, Duration::from_secs(300))
            .await?;
        let Outcome::Json(json) = outcome(&response) else { return Err(expired()) };
        check(&json)?;
        for call in parser::calls(json.get("exec").and_then(Value::as_str).unwrap_or_default()) {
            if call.name != "add2attachment_list" {
                continue;
            }
            let Some(raw_id) = call.args.first().and_then(Value::as_str) else { continue };
            let label = call.args.get(1).and_then(|i| i.get("name")).and_then(Value::as_str).map(plain).filter(|l| !l.is_empty());
            return Ok(ComposeAttachment { id: raw_id.replace("rcmfile", ""), name: label.unwrap_or(name), size_text: human_size(size) });
        }
        Err(AppError::unexpected(format!("Le webmail n'a pas accepté « {name} » (taille ou type refusés ?).")))
    }

    pub async fn remove_attachment(&self, id: &str, compose_id: &str) -> AppResult<()> {
        let form = vec![("_file".into(), format!("rcmfile{id}"))];
        check(&self.remote(&[("_action", "remove-attachment"), ("_id", compose_id)], Some(form)).await?)
    }

    /// Envoie le message, ou l'enregistre dans « Brouillons ». Renvoie l'identifiant du brouillon le cas échéant.
    pub async fn send(&self, draft: &Draft, save_only: bool) -> AppResult<Option<String>> {
        const OVERRIDDEN: [&str; 16] = [
            "_token", "_task", "_action", "_id", "_attachments", "_from", "_to", "_cc", "_bcc", "_subject", "_draft_saveid", "_draft",
            "_is_html", "_framed", "_message", "editorSelector",
        ];
        self.ensure_session().await?;
        let (message, is_html) = compose_body(draft);
        let mut fields: Vec<(String, String)> =
            draft.form_fields.iter().filter(|(name, _)| !OVERRIDDEN.contains(&name.as_str())).cloned().collect();
        let attachments = draft.attachments.iter().map(|a| format!("rcmfile{}", a.id)).collect::<Vec<_>>().join(",");
        for (name, value) in [
            ("_token", self.token()),
            ("_task", "mail".into()),
            ("_action", "send".into()),
            ("_id", draft.compose_id.clone()),
            ("_attachments", attachments),
            ("_from", draft.identity_id.clone()),
            ("_to", draft.to.clone()),
            ("_cc", draft.cc.clone()),
            ("_bcc", draft.bcc.clone()),
            ("_subject", draft.subject.clone()),
            ("_draft_saveid", draft.draft_save_id.clone()),
            ("_draft", if save_only { "1".into() } else { String::new() }),
            ("_is_html", if is_html { "1".into() } else { "0".into() }),
            ("_framed", "1".into()),
            ("_message", message),
        ] {
            fields.push((name.into(), value));
        }
        let unlock = format!("loading{}", chrono::Utc::now().timestamp_millis());
        let target = url(&[("_task", "mail"), ("_unlock", &unlock), ("_framed", "1")]);
        let response = self
            .http()
            .request(target, Method::POST, Some(form_encode(&fields)), Some("application/x-www-form-urlencoded"), Duration::from_secs(120))
            .await?;
        if response.url.host_str() != Some(HOST) {
            self.drop_session();
            return Err(expired());
        }
        parser::send_outcome(&response.text(), save_only)
    }
}

fn outcome(response: &Response) -> Outcome {
    if response.url.host_str() != Some(HOST) || response.status == 401 || response.status == 403 {
        return Outcome::Expired;
    }
    let Ok(json) = serde_json::from_slice::<Value>(&response.body) else { return Outcome::Expired };
    let exec = json.get("exec").and_then(Value::as_str).unwrap_or_default();
    if exec.contains("session_error") || exec.contains("_task=login") {
        return Outcome::Expired;
    }
    Outcome::Json(json)
}

fn check(json: &Value) -> AppResult<()> {
    for call in parser::calls(json.get("exec").and_then(Value::as_str).unwrap_or_default()) {
        if call.name == "display_message" && call.args.get(1).and_then(Value::as_str) == Some("error") {
            let message = call.args.first().and_then(Value::as_str).unwrap_or("Le webmail a refusé l'opération.");
            return Err(AppError::new("server", plain(message)));
        }
    }
    Ok(())
}

fn uid_list(uids: &[i64]) -> String {
    uids.iter().map(i64::to_string).collect::<Vec<_>>().join(",")
}

/// Corps envoyé : HTML si Roundcube a cité le message en HTML, texte sinon.
pub fn compose_body(draft: &Draft) -> (String, bool) {
    if draft.quote_is_html {
        let quote = if draft.quote.is_empty() { String::new() } else { format!("<br>{}", draft.quote) };
        return (format!("<div>{}{quote}</div>", html_from_text(&draft.body)), true);
    }
    if draft.quote.is_empty() {
        (draft.body.clone(), false)
    } else {
        (format!("{}\n\n{}", draft.body, draft.quote), false)
    }
}

pub fn safe_file_name(name: &str) -> String {
    let cleaned: String = name.chars().map(|c| if "/\\:*?\"<>|".contains(c) || c.is_control() { '-' } else { c }).collect();
    let trimmed = cleaned.trim().trim_start_matches('.').to_string();
    if trimmed.is_empty() { "piece-jointe".into() } else { trimmed }
}

pub fn human_size(bytes: u64) -> String {
    let units = ["o", "Ko", "Mo", "Go"];
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1000.0 && unit < units.len() - 1 {
        value /= 1000.0;
        unit += 1;
    }
    if unit == 0 { format!("{bytes} o") } else { format!("{:.1} {}", value, units[unit]).replace('.', ",") }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_names_are_sanitized() {
        assert_eq!(safe_file_name("../TP 1: MPI.pdf"), "-TP 1- MPI.pdf");
        assert_eq!(safe_file_name("   "), "piece-jointe");
        assert_eq!(human_size(2_500_000), "2,5 Mo");
    }
}
