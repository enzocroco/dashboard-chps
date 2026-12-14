//! Google Calendar : OAuth 2.0 « application de bureau » (redirection loopback + PKCE) et appels REST.
//! Les jetons restent côté Rust, dans le trousseau du système.

use std::time::Duration;

use base64::Engine;
use rand::Rng;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

use crate::error::{AppError, AppResult};
use crate::secrets;

const AUTH_ENDPOINT: &str = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_ENDPOINT: &str = "https://oauth2.googleapis.com/token";
const REVOKE_ENDPOINT: &str = "https://oauth2.googleapis.com/revoke";
const API_BASE: &str = "https://www.googleapis.com/calendar/v3/";
const SCOPES: &str = "https://www.googleapis.com/auth/calendar.calendarlist.readonly https://www.googleapis.com/auth/calendar.events https://www.googleapis.com/auth/calendar.app.created";
const CLIENT_ACCOUNT: &str = "google.client";
const TOKENS_ACCOUNT: &str = "google.tokens";

#[derive(Clone, Serialize, Deserialize)]
struct ClientConfig {
    client_id: String,
    client_secret: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct Tokens {
    access_token: String,
    refresh_token: Option<String>,
    /// Secondes depuis 1970.
    expiry: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    pub signed_in: bool,
    pub client_id: Option<String>,
}

pub struct Google {
    http: reqwest::Client,
    refresh_lock: tokio::sync::Mutex<()>,
}

fn not_signed_in() -> AppError {
    AppError::new("googleAuth", "Compte Google non connecté.")
}

fn random_string(length: usize) -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~";
    let mut rng = rand::thread_rng();
    (0..length).map(|_| ALPHABET[rng.gen_range(0..ALPHABET.len())] as char).collect()
}

fn challenge(verifier: &str) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

fn load<T: for<'de> Deserialize<'de>>(account: &str) -> AppResult<Option<T>> {
    Ok(secrets::get(account)?.and_then(|raw| serde_json::from_str(&raw).ok()))
}

fn save<T: Serialize>(account: &str, value: &T) -> AppResult<()> {
    secrets::set(account, &serde_json::to_string(value)?)
}

impl Google {
    pub fn new() -> Self {
        Self {
            http: reqwest::Client::builder().timeout(Duration::from_secs(60)).build().expect("client HTTP"),
            refresh_lock: tokio::sync::Mutex::new(()),
        }
    }

    pub fn status(&self) -> AppResult<Status> {
        let client: Option<ClientConfig> = load(CLIENT_ACCOUNT)?;
        let tokens: Option<Tokens> = load(TOKENS_ACCOUNT)?;
        Ok(Status { signed_in: tokens.is_some() && client.is_some(), client_id: client.map(|c| c.client_id) })
    }

    /// Ouvre le navigateur, attend la redirection sur 127.0.0.1, puis échange le code.
    pub async fn sign_in(&self, open: impl Fn(&str) -> AppResult<()>, client_id: &str, client_secret: &str) -> AppResult<()> {
        let client_id = client_id.trim();
        let client_secret = client_secret.trim();
        if !client_id.ends_with(".apps.googleusercontent.com") || client_id.len() <= ".apps.googleusercontent.com".len() {
            return Err(AppError::other("Identifiant client invalide : il doit se terminer par .apps.googleusercontent.com."));
        }
        if client_secret.is_empty() {
            return Err(AppError::other("Indique le code secret du client OAuth (type « Application de bureau »)."));
        }
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let redirect = format!("http://127.0.0.1:{}", listener.local_addr()?.port());
        let verifier = random_string(64);
        let state = random_string(24);
        let mut url = url::Url::parse(AUTH_ENDPOINT).unwrap();
        url.query_pairs_mut()
            .append_pair("client_id", client_id)
            .append_pair("redirect_uri", &redirect)
            .append_pair("response_type", "code")
            .append_pair("scope", SCOPES)
            .append_pair("code_challenge", &challenge(&verifier))
            .append_pair("code_challenge_method", "S256")
            .append_pair("state", &state)
            .append_pair("access_type", "offline")
            .append_pair("prompt", "consent");
        open(url.as_str())?;

        let code = tokio::time::timeout(Duration::from_secs(300), wait_for_code(&listener, &state))
            .await
            .map_err(|_| AppError::other("Connexion annulée : aucune réponse de Google après 5 minutes."))??;

        let response = self
            .http
            .post(TOKEN_ENDPOINT)
            .form(&[
                ("client_id", client_id),
                ("client_secret", client_secret),
                ("code", code.as_str()),
                ("code_verifier", verifier.as_str()),
                ("grant_type", "authorization_code"),
                ("redirect_uri", redirect.as_str()),
            ])
            .send()
            .await?;
        let tokens = parse_token_response(response, None).await?;
        save(CLIENT_ACCOUNT, &ClientConfig { client_id: client_id.into(), client_secret: client_secret.into() })?;
        save(TOKENS_ACCOUNT, &tokens)?;
        Ok(())
    }

    pub async fn sign_out(&self) -> AppResult<()> {
        if let Some(tokens) = load::<Tokens>(TOKENS_ACCOUNT)? {
            let token = tokens.refresh_token.unwrap_or(tokens.access_token);
            let _ = self.http.post(REVOKE_ENDPOINT).form(&[("token", token)]).send().await;
        }
        secrets::delete(TOKENS_ACCOUNT)
    }

    async fn access_token(&self, force_refresh: bool) -> AppResult<String> {
        let _guard = self.refresh_lock.lock().await;
        let tokens: Tokens = load(TOKENS_ACCOUNT)?.ok_or_else(not_signed_in)?;
        if !force_refresh && tokens.expiry > chrono::Utc::now().timestamp() + 60 {
            return Ok(tokens.access_token);
        }
        let client: ClientConfig = load(CLIENT_ACCOUNT)?.ok_or_else(not_signed_in)?;
        let refresh = tokens.refresh_token.clone().ok_or_else(not_signed_in)?;
        let response = self
            .http
            .post(TOKEN_ENDPOINT)
            .form(&[
                ("client_id", client.client_id.as_str()),
                ("client_secret", client.client_secret.as_str()),
                ("refresh_token", refresh.as_str()),
                ("grant_type", "refresh_token"),
            ])
            .send()
            .await?;
        if response.status().as_u16() == 400 || response.status().as_u16() == 401 {
            // Autorisation révoquée ou expirée : il faut se reconnecter.
            let _ = secrets::delete(TOKENS_ACCOUNT);
            return Err(not_signed_in());
        }
        let renewed = parse_token_response(response, Some(refresh)).await?;
        save(TOKENS_ACCOUNT, &renewed)?;
        Ok(renewed.access_token)
    }

    /// Appel REST Calendar v3. `path` est relatif (segments déjà échappés par le front).
    pub async fn api(&self, method: &str, path: &str, query: Vec<(String, String)>, body: Option<Value>) -> AppResult<Value> {
        let method = reqwest::Method::from_bytes(method.as_bytes()).map_err(|_| AppError::other("Méthode HTTP invalide."))?;
        let mut url = url::Url::parse(API_BASE).unwrap().join(path).map_err(|_| AppError::other("Chemin d'API invalide."))?;
        if !url.as_str().starts_with(API_BASE) {
            return Err(AppError::other("Chemin d'API refusé."));
        }
        if !query.is_empty() {
            url.query_pairs_mut().extend_pairs(query.iter().map(|(k, v)| (k.as_str(), v.as_str())));
        }
        for attempt in 0..2 {
            let token = self.access_token(attempt > 0).await?;
            let mut request = self.http.request(method.clone(), url.clone()).bearer_auth(token);
            if let Some(body) = &body {
                request = request.json(body);
            }
            let response = request.send().await?;
            let status = response.status().as_u16();
            if status == 401 && attempt == 0 {
                continue;
            }
            let text = response.text().await?;
            if !(200..300).contains(&status) {
                let message = serde_json::from_str::<Value>(&text)
                    .ok()
                    .and_then(|v| v.pointer("/error/message").and_then(Value::as_str).map(str::to_string))
                    .unwrap_or_else(|| "réponse inattendue".into());
                let kind = if status == 404 || status == 410 { "notFound" } else { "googleHttp" };
                return Err(AppError::new(kind, format!("Google Calendar ({status}) : {message}")));
            }
            return Ok(if text.trim().is_empty() { Value::Null } else { serde_json::from_str(&text)? });
        }
        Err(not_signed_in())
    }
}

async fn parse_token_response(response: reqwest::Response, previous_refresh: Option<String>) -> AppResult<Tokens> {
    let status = response.status();
    let body: Value = response.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        let message = body
            .get("error_description")
            .or_else(|| body.get("error"))
            .and_then(Value::as_str)
            .unwrap_or("réponse inattendue")
            .to_string();
        return Err(AppError::other(format!("Échange de jeton refusé : {message}")));
    }
    let access_token = body.get("access_token").and_then(Value::as_str).ok_or_else(|| AppError::other("Échange de jeton refusé : jeton absent."))?;
    let expires_in = body.get("expires_in").and_then(Value::as_i64).unwrap_or(3600);
    Ok(Tokens {
        access_token: access_token.to_string(),
        refresh_token: body.get("refresh_token").and_then(Value::as_str).map(str::to_string).or(previous_refresh),
        expiry: chrono::Utc::now().timestamp() + expires_in,
    })
}

/// Attend la requête de redirection de Google sur le port local et renvoie le code d'autorisation.
async fn wait_for_code(listener: &TcpListener, state: &str) -> AppResult<String> {
    loop {
        let (mut socket, _) = listener.accept().await?;
        let mut buffer = vec![0u8; 8192];
        let read = socket.read(&mut buffer).await.unwrap_or(0);
        let request = String::from_utf8_lossy(&buffer[..read]).into_owned();
        let target = request.lines().next().and_then(|l| l.split_whitespace().nth(1)).unwrap_or("/").to_string();
        let Ok(url) = url::Url::parse(&format!("http://127.0.0.1{target}")) else { continue };
        let params: std::collections::HashMap<String, String> = url.query_pairs().into_owned().collect();
        if params.is_empty() {
            // Favicon ou autre requête du navigateur.
            let _ = socket.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").await;
            continue;
        }
        let outcome = if params.get("state").map(String::as_str) != Some(state) {
            Err(AppError::other("Google n'a pas renvoyé d'autorisation (état de session inattendu)."))
        } else if let Some(code) = params.get("code") {
            Ok(code.clone())
        } else {
            let reason = params.get("error").cloned().unwrap_or_default();
            Err(AppError::other(if reason == "access_denied" { "Connexion annulée.".to_string() } else { format!("Google n'a pas renvoyé d'autorisation ({reason}).") }))
        };
        let message = if outcome.is_ok() {
            "Connexion à Google réussie. Tu peux fermer cet onglet et revenir à Dashboard CHPS."
        } else {
            "La connexion à Google n'a pas abouti. Reviens à Dashboard CHPS pour réessayer."
        };
        let page = format!(
            "<!doctype html><html lang=\"fr\"><meta charset=\"utf-8\"><title>Dashboard CHPS</title>\
             <body style=\"font:15px system-ui;margin:48px;color:#241C16;background:#F4EFE7\"><p>{message}</p></body></html>"
        );
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}",
            page.len()
        );
        let _ = socket.write_all(response.as_bytes()).await;
        let _ = socket.shutdown().await;
        return outcome;
    }
}
