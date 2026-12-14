//! Client HTTP avec cookies en mémoire cloisonnés par hôte, et redirections suivies à la main :
//! chaque saut est vérifié contre les hôtes autorisés avant d'envoyer le moindre cookie.
//! Portage de `MoodleHTTP.swift` (lui-même issu de `src/http.ts` du serveur MCP urca-moodle-mcp).

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use futures_util::StreamExt;
use reqwest::header::{CONTENT_TYPE, COOKIE, LOCATION, SET_COOKIE};
use reqwest::{Body, Method, StatusCode};
use tokio::io::AsyncWriteExt;
use url::Url;

use super::{ALLOWED_HOSTS, CAS_HOST};
use crate::error::{AppError, AppResult};

const USER_AGENT: &str = "Mozilla/5.0 (compatible; DashboardCHPS; urca-moodle-mcp)";
const MAX_REDIRECTS: usize = 15;

pub struct Response {
    pub url: Url,
    pub status: u16,
    pub body: Vec<u8>,
    pub content_type: String,
}

impl Response {
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
    pub fn is_html(&self) -> bool {
        self.content_type.contains("html")
    }
    pub fn is_ok(&self) -> bool {
        (200..300).contains(&self.status)
    }
}

pub struct Download {
    pub url: Url,
    pub status: u16,
    pub path: PathBuf,
    pub size: u64,
    pub content_type: String,
}

pub struct MoodleHttp {
    client: reqwest::Client,
    cookies: Mutex<HashMap<String, HashMap<String, String>>>,
    /// Seuls ces hôtes reçoivent des requêtes (Moodle par défaut, Roundcube ou THoR pour les autres clients).
    allowed_hosts: &'static [&'static str],
}

impl MoodleHttp {
    pub fn new() -> Self {
        Self::with_hosts(&ALLOWED_HOSTS)
    }

    pub fn with_hosts(allowed_hosts: &'static [&'static str]) -> Self {
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .user_agent(USER_AGENT)
            .default_headers({
                let mut headers = reqwest::header::HeaderMap::new();
                headers.insert("Accept-Language", "fr-FR,fr;q=0.9".parse().unwrap());
                headers
            })
            .connect_timeout(Duration::from_secs(20))
            .build()
            .expect("client HTTP");
        Self { client, cookies: Mutex::new(HashMap::new()), allowed_hosts }
    }

    pub fn clear_cookies(&self) {
        self.cookies.lock().unwrap().clear();
    }

    fn check_host(&self, url: &Url) -> AppResult<String> {
        let host = url.host_str().unwrap_or_default().to_string();
        if url.scheme() != "https" || !self.allowed_hosts.contains(&host.as_str()) {
            return Err(AppError::new("external", format!("Lien externe non suivi : {url}")));
        }
        Ok(host)
    }

    fn builder(&self, url: &Url, method: Method, content_type: Option<&str>, timeout: Duration) -> AppResult<reqwest::RequestBuilder> {
        let host = self.check_host(url)?;
        let mut request = self.client.request(method, url.clone()).timeout(timeout);
        if let Some(content_type) = content_type {
            request = request.header(CONTENT_TYPE, content_type);
        }
        if let Some(jar) = self.cookies.lock().unwrap().get(&host) {
            if !jar.is_empty() {
                let header = jar.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>().join("; ");
                request = request.header(COOKIE, header);
            }
        }
        Ok(request)
    }

    fn store(&self, response: &reqwest::Response, url: &Url) {
        let Some(host) = url.host_str() else { return };
        let mut all = self.cookies.lock().unwrap();
        let jar = all.entry(host.to_string()).or_default();
        for value in response.headers().get_all(SET_COOKIE) {
            let Ok(raw) = value.to_str() else { continue };
            let Ok(parsed) = cookie::Cookie::parse(raw.to_string()) else { continue };
            let expired_by_age = parsed.max_age().map(|age| age.is_zero() || age.is_negative()).unwrap_or(false);
            let expired_by_date = parsed
                .expires_datetime()
                .map(|date| date <= cookie::time::OffsetDateTime::now_utc())
                .unwrap_or(false);
            if expired_by_age || expired_by_date || parsed.value().is_empty() || parsed.value() == "deleted" {
                jar.remove(parsed.name());
            } else {
                jar.insert(parsed.name().to_string(), parsed.value().to_string());
            }
        }
    }

    fn redirect_target(response: &reqwest::Response, from: &Url) -> Option<Url> {
        if !response.status().is_redirection() {
            return None;
        }
        let location = response.headers().get(LOCATION)?.to_str().ok()?;
        from.join(location).ok()
    }

    pub async fn request(
        &self,
        target: Url,
        method: Method,
        body: Option<Vec<u8>>,
        content_type: Option<&str>,
        timeout: Duration,
    ) -> AppResult<Response> {
        self.request_with(target, method, body, content_type, &[], timeout).await
    }

    /// Comme `request`, avec des en-têtes supplémentaires (jeton AJAX de Roundcube…).
    pub async fn request_with(
        &self,
        target: Url,
        method: Method,
        body: Option<Vec<u8>>,
        content_type: Option<&str>,
        headers: &[(&str, String)],
        timeout: Duration,
    ) -> AppResult<Response> {
        let mut url = target;
        let mut method = method;
        let mut body = body;
        let mut content_type = content_type.map(str::to_string);
        for _ in 0..=MAX_REDIRECTS {
            let mut request = self.builder(&url, method.clone(), content_type.as_deref(), timeout)?;
            for (name, value) in headers {
                request = request.header(*name, value);
            }
            if let Some(bytes) = &body {
                request = request.body(bytes.clone());
            }
            let response = request.send().await?;
            self.store(&response, &url);
            if let Some(next) = Self::redirect_target(&response, &url) {
                // Comme un navigateur : après une redirection, un POST devient un GET sans corps (sauf 307/308).
                let status = response.status();
                if status != StatusCode::TEMPORARY_REDIRECT && status != StatusCode::PERMANENT_REDIRECT {
                    method = Method::GET;
                    body = None;
                    content_type = None;
                }
                url = next;
                continue;
            }
            let status = response.status().as_u16();
            let mime = header_string(&response, CONTENT_TYPE);
            let bytes = response.bytes().await?.to_vec();
            return Ok(Response { url, status, body: bytes, content_type: mime });
        }
        Err(AppError::unexpected("Trop de redirections."))
    }

    /// Téléchargement en flux vers un fichier temporaire (limite : `max_bytes`).
    pub async fn download(&self, target: Url, directory: &Path, max_bytes: u64) -> AppResult<Download> {
        let mut url = target;
        for _ in 0..=MAX_REDIRECTS {
            let response = self.builder(&url, Method::GET, None, Duration::from_secs(300))?.send().await?;
            self.store(&response, &url);
            if let Some(next) = Self::redirect_target(&response, &url) {
                url = next;
                continue;
            }
            let status = response.status().as_u16();
            let mime = header_string(&response, CONTENT_TYPE);
            if url.host_str() == Some(CAS_HOST) {
                return Ok(Download { url, status, path: PathBuf::new(), size: 0, content_type: mime });
            }
            tokio::fs::create_dir_all(directory).await?;
            let path = directory.join(format!("download-{}", uuid::Uuid::new_v4()));
            let mut file = tokio::fs::File::create(&path).await?;
            let mut size: u64 = 0;
            let mut stream = response.bytes_stream();
            while let Some(chunk) = stream.next().await {
                let chunk = chunk?;
                size += chunk.len() as u64;
                if size > max_bytes {
                    drop(file);
                    let _ = tokio::fs::remove_file(&path).await;
                    return Err(AppError::refused("Fichier trop volumineux (plus de 500 Mo)."));
                }
                file.write_all(&chunk).await?;
            }
            file.flush().await?;
            return Ok(Download { url, status, path, size, content_type: mime });
        }
        Err(AppError::unexpected("Trop de redirections."))
    }

    /// Envoi d'un corps en flux (multipart des dépôts), sans redirection attendue.
    pub async fn upload(&self, target: Url, body: Body, length: u64, content_type: &str, timeout: Duration) -> AppResult<Response> {
        self.upload_with(target, body, length, content_type, &[], timeout).await
    }

    pub async fn upload_with(
        &self,
        target: Url,
        body: Body,
        length: u64,
        content_type: &str,
        headers: &[(&str, String)],
        timeout: Duration,
    ) -> AppResult<Response> {
        let mut request = self.builder(&target, Method::POST, Some(content_type), timeout)?;
        for (name, value) in headers {
            request = request.header(*name, value);
        }
        let response = request.header(reqwest::header::CONTENT_LENGTH, length).body(body).send().await?;
        self.store(&response, &target);
        let status = response.status().as_u16();
        let mime = header_string(&response, CONTENT_TYPE);
        let bytes = response.bytes().await?.to_vec();
        Ok(Response { url: target, status, body: bytes, content_type: mime })
    }
}

fn header_string(response: &reqwest::Response, name: reqwest::header::HeaderName) -> String {
    response.headers().get(name).and_then(|v| v.to_str().ok()).unwrap_or_default().to_lowercase()
}

/// Encodage `application/x-www-form-urlencoded`, champs dans l'ordre.
pub fn form_encode(fields: &[(String, String)]) -> Vec<u8> {
    url::form_urlencoded::Serializer::new(String::new())
        .extend_pairs(fields.iter().map(|(k, v)| (k.as_str(), v.as_str())))
        .finish()
        .into_bytes()
}
