//! Webmail étudiant de l'URCA (Roundcube 1.6 derrière le CAS) : portage de `Services/Mail/*.swift`.

pub mod client;
pub mod parser;

use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

use regex::Regex;
use serde::{Deserialize, Serialize};
use url::Url;

use crate::moodle::CAS_HOST;

pub const HOST: &str = "roundcube.univ-reims.fr";
pub const BASE: &str = "https://roundcube.univ-reims.fr/etud/";
pub const INBOX_URL: &str = "https://roundcube.univ-reims.fr/etud/?_task=mail&_mbox=INBOX";
/// Seuls ces hôtes reçoivent des requêtes (et donc des cookies ou le mot de passe).
pub const ALLOWED_HOSTS: [&str; 2] = [HOST, CAS_HOST];

pub fn url(query: &[(&str, &str)]) -> Url {
    let mut url = Url::parse(BASE).unwrap();
    url.query_pairs_mut().extend_pairs(query.iter());
    url
}

// MARK: Dossiers

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Folder {
    pub id: String,
    pub name: String,
    /// inbox, drafts, sent, junk, trash, archive ou other.
    pub role: String,
    pub depth: usize,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Bootstrap {
    pub folders: Vec<Folder>,
    pub quota_percent: Option<i64>,
    pub quota_text: Option<String>,
}

// MARK: Messages

#[derive(Clone, Serialize, PartialEq)]
pub struct Address {
    pub name: String,
    pub email: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub uid: i64,
    pub mailbox: String,
    pub people: Vec<Address>,
    pub subject: String,
    pub date_text: String,
    pub size_text: String,
    pub is_seen: bool,
    pub is_answered: bool,
    pub is_forwarded: bool,
    pub is_flagged: bool,
    pub has_attachment: bool,
    pub is_high_priority: bool,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ListPage {
    pub messages: Vec<Summary>,
    pub total_count: i64,
    pub page_count: i64,
    pub page: i64,
    /// Identifiant de recherche Roundcube (pages suivantes d'une recherche).
    pub search_id: Option<String>,
    pub unread: HashMap<String, i64>,
    pub quota_percent: Option<i64>,
    pub quota_text: Option<String>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Attachment {
    pub part: String,
    pub name: String,
    pub size_text: String,
    pub mime_type: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Message {
    pub uid: i64,
    pub mailbox: String,
    pub subject: String,
    pub from: Vec<Address>,
    pub to: Vec<Address>,
    pub cc: Vec<Address>,
    pub reply_to: Vec<Address>,
    pub date_text: String,
    /// Corps HTML nettoyé par Roundcube (sans scripts) ; images internes intégrées en `data:`.
    pub body_html: String,
    pub attachments: Vec<Attachment>,
    pub has_blocked_remote_content: bool,
    pub is_safe: bool,
}

// MARK: Rédaction

#[derive(Clone, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum ComposeMode {
    New {
        #[serde(default)]
        to: String,
        #[serde(default)]
        subject: String,
    },
    Reply { uid: i64, mailbox: String },
    ReplyAll { uid: i64, mailbox: String },
    Forward { uid: i64, mailbox: String },
    Draft { uid: i64, mailbox: String },
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Identity {
    pub id: String,
    pub label: String,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComposeAttachment {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub size_text: String,
}

/// Session de rédaction ouverte côté Roundcube (`_id`), avec les champs pré-remplis.
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Draft {
    pub compose_id: String,
    pub identities: Vec<Identity>,
    pub identity_id: String,
    pub to: String,
    pub cc: String,
    pub bcc: String,
    pub subject: String,
    /// Citation (réponse / transfert) renvoyée par Roundcube, en HTML si `quote_is_html`.
    pub quote: String,
    pub quote_is_html: bool,
    pub body: String,
    pub attachments: Vec<ComposeAttachment>,
    pub draft_save_id: String,
    pub max_file_size: i64,
    /// Autres champs du formulaire Roundcube (dossier d'enregistrement, priorité, accusés…), renvoyés tels quels.
    pub form_fields: Vec<(String, String)>,
}

// MARK: Texte

static NAMED: LazyLock<HashMap<&'static str, &'static str>> = LazyLock::new(|| {
    HashMap::from([
        ("amp", "&"), ("lt", "<"), ("gt", ">"), ("quot", "\""), ("apos", "'"), ("nbsp", "\u{00A0}"),
        ("eacute", "é"), ("egrave", "è"), ("ecirc", "ê"), ("agrave", "à"), ("acirc", "â"), ("ccedil", "ç"),
        ("ocirc", "ô"), ("ucirc", "û"), ("ugrave", "ù"), ("icirc", "î"), ("iuml", "ï"), ("euml", "ë"),
        ("Eacute", "É"), ("laquo", "«"), ("raquo", "»"), ("hellip", "…"), ("rsquo", "’"), ("lsquo", "‘"),
        ("ndash", "–"), ("mdash", "—"), ("euro", "€"),
    ])
});

/// Décode les entités HTML courantes (`&amp;`, `&#039;`, `&eacute;`…).
pub fn decode_entities(text: &str) -> String {
    static RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"&(#[xX][0-9a-fA-F]{1,8}|#[0-9]{1,8}|[A-Za-z]{2,10});").unwrap());
    if !text.contains('&') {
        return text.to_string();
    }
    RE.replace_all(text, |caps: &regex::Captures| {
        let entity = &caps[1];
        let decoded = if let Some(hex) = entity.strip_prefix("#x").or_else(|| entity.strip_prefix("#X")) {
            u32::from_str_radix(hex, 16).ok().and_then(char::from_u32).map(String::from)
        } else if let Some(dec) = entity.strip_prefix('#') {
            dec.parse::<u32>().ok().and_then(char::from_u32).map(String::from)
        } else {
            NAMED.get(entity).map(|s| s.to_string())
        };
        decoded.unwrap_or_else(|| caps[0].to_string())
    })
    .into_owned()
}

/// Texte visible d'un fragment HTML (balises retirées, entités décodées, espaces resserrés).
pub fn plain(html: &str) -> String {
    static SCRIPT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<script[\s\S]*?</script>|<style[\s\S]*?</style>").unwrap());
    static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^>]+>").unwrap());
    let text = SCRIPT.replace_all(html, "");
    let text = TAG.replace_all(&text, " ");
    decode_entities(&text).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// HTML → texte, en gardant les retours à la ligne (brouillons et citations).
pub fn text_from_html(html: &str) -> String {
    static BR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<br\s*/?>|</(p|div|li|h[1-6]|tr)>").unwrap());
    static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^>]+>").unwrap());
    static BLANKS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\n{3,}").unwrap());
    let text = BR.replace_all(html, "\n");
    let text = TAG.replace_all(&text, "");
    let text = decode_entities(&text);
    BLANKS.replace_all(&text, "\n\n").trim().to_string()
}

pub fn escape_html(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Texte saisi → HTML (paragraphes et retours à la ligne conservés).
pub fn html_from_text(text: &str) -> String {
    text.split("\n\n").map(|p| format!("<p>{}</p>", escape_html(p).replace('\n', "<br>"))).collect()
}

// MARK: Expressions régulières

static CACHE: LazyLock<Mutex<HashMap<String, Regex>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

fn regex(pattern: &str) -> Option<Regex> {
    let mut cache = CACHE.lock().unwrap();
    if let Some(re) = cache.get(pattern) {
        return Some(re.clone());
    }
    let re = Regex::new(pattern).ok()?;
    if cache.len() < 256 {
        cache.insert(pattern.to_string(), re.clone());
    }
    Some(re)
}

/// Premier groupe capturé du premier résultat.
pub fn first_match(pattern: &str, text: &str) -> Option<String> {
    regex(pattern)?.captures(text)?.get(1).map(|m| m.as_str().to_string())
}

/// Tous les résultats, groupes capturés (à partir du premier) ; groupe absent → chaîne vide.
pub fn matches(pattern: &str, text: &str) -> Vec<Vec<String>> {
    let Some(re) = regex(pattern) else { return Vec::new() };
    re.captures_iter(text)
        .map(|caps| (1..caps.len()).map(|i| caps.get(i).map(|m| m.as_str().to_string()).unwrap_or_default()).collect())
        .collect()
}

/// Valeur d'un attribut dans une balise (`name="…"`).
pub fn attribute(name: &str, tag: &str) -> Option<String> {
    first_match(&format!(r#"\b{}="([^"]*)""#, regex::escape(name)), tag)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn entities_and_plain_text() {
        assert_eq!(decode_entities("L&#039;&eacute;t&eacute; &amp; &#x41;"), "L'été & A");
        assert_eq!(plain("<p>Bonjour <b>Enzo</b></p><script>x()</script>"), "Bonjour Enzo");
        assert_eq!(text_from_html("a<br>b</p><p>c"), "a\nb\nc");
    }

    #[test]
    fn query_url() {
        let url = url(&[("_task", "mail"), ("_q", "a b&c")]);
        assert_eq!(url.as_str(), "https://roundcube.univ-reims.fr/etud/?_task=mail&_q=a+b%26c");
    }
}
