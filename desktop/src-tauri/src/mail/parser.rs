//! Lecture des réponses de Roundcube 1.6 (portage de `MailParser.swift`).
//!
//! Les actions « distantes » (`_remote=1`) renvoient un JSON dont le champ `exec` contient des appels
//! JavaScript, un par ligne (`this.add_message_row(12,{…},{…},false);`) : leurs arguments sont du JSON valide.
//! Les pages (aperçu, rédaction) sont du HTML produit par le thème Elastic.

use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

use regex::Regex;
use serde_json::{Map, Value};
use url::Url;

use super::*;
use crate::error::AppError;
use crate::moodle::html::{json as jv, json_object_after};

pub struct Call {
    pub name: String,
    pub args: Vec<Value>,
}

// MARK: Appels `exec`

pub fn calls(exec: &str) -> Vec<Call> {
    exec.lines()
        .filter_map(|raw| {
            let line = raw.trim();
            let rest = line.strip_prefix("this.")?;
            let open = rest.find('(')?;
            let close = rest.rfind(");")?;
            if open >= close {
                return None;
            }
            let name = rest[..open].to_string();
            let inner = &rest[open + 1..close];
            let args = serde_json::from_str::<Vec<Value>>(&format!("[{inner}]")).unwrap_or_default();
            Some(Call { name, args })
        })
        .collect()
}

fn exec_of(json: &Value) -> &str {
    json.get("exec").and_then(Value::as_str).unwrap_or_default()
}

// MARK: Liste

pub fn list_page(json: &Value, mailbox: &str, search_id: Option<String>) -> ListPage {
    let empty = Map::new();
    let env = json.get("env").and_then(Value::as_object).unwrap_or(&empty);
    let env_mailbox = env.get("mailbox").and_then(Value::as_str).unwrap_or(mailbox);
    let mut messages = Vec::new();
    let mut unread = HashMap::new();
    let mut quota: Option<Map<String, Value>> = None;
    for call in calls(exec_of(json)) {
        match call.name.as_str() {
            "add_message_row" => {
                if let Some(summary) = summary(&call.args, env_mailbox) {
                    messages.push(summary);
                }
            }
            "set_unread_count" => {
                if let (Some(folder), Some(count)) = (call.args.first().and_then(Value::as_str), jv::int(call.args.get(1))) {
                    unread.insert(folder.to_string(), count);
                }
            }
            "set_quota" => quota = call.args.first().and_then(Value::as_object).cloned(),
            _ => {}
        }
    }
    let count = messages.len() as i64;
    ListPage {
        messages,
        total_count: jv::int(env.get("messagecount")).unwrap_or(count),
        page_count: jv::int(env.get("pagecount")).unwrap_or(1).max(1),
        page: jv::int(env.get("current_page")).unwrap_or(1),
        search_id: env.get("search_request").and_then(Value::as_str).map(str::to_string).or(search_id),
        unread,
        quota_percent: quota.as_ref().and_then(|q| jv::int(q.get("percent"))),
        quota_text: quota.as_ref().and_then(|q| q.get("title")).and_then(Value::as_str).map(plain),
    }
}

pub fn summary(args: &[Value], mailbox: &str) -> Option<Summary> {
    let uid = jv::int(args.first())?;
    let cols = args.get(1)?.as_object()?;
    let empty = Map::new();
    let flags = args.get(2).and_then(Value::as_object).unwrap_or(&empty);
    let ctype = flags.get("ctype").and_then(Value::as_str).unwrap_or_default().to_lowercase();
    let is_set = |key: &str| jv::int(flags.get(key)).unwrap_or(0) != 0;
    let col = |key: &str| cols.get(key).and_then(Value::as_str).unwrap_or_default();
    let people = ["fromto", "from", "to"].iter().map(|k| col(k)).find(|v| !v.is_empty()).unwrap_or_default();
    Some(Summary {
        uid,
        mailbox: flags.get("mbox").and_then(Value::as_str).unwrap_or(mailbox).to_string(),
        people: addresses(people),
        subject: plain(col("subject")),
        date_text: plain(col("date")),
        size_text: plain(col("size")),
        is_seen: is_set("seen"),
        is_answered: is_set("answered"),
        is_forwarded: is_set("forwarded"),
        is_flagged: is_set("flagged"),
        has_attachment: ctype.starts_with("multipart/m") || ctype.starts_with("application/"),
        is_high_priority: jv::int(flags.get("prio")).unwrap_or(3) < 3,
    })
}

pub fn unread_counts(exec: &str) -> HashMap<String, i64> {
    calls(exec)
        .into_iter()
        .filter(|c| c.name == "set_unread_count")
        .filter_map(|c| Some((c.args.first()?.as_str()?.to_string(), jv::int(c.args.get(1))?)))
        .collect()
}

// MARK: Adresses

/// Adresses balisées par Roundcube (`<span title="adresse" class="rcmContactAddress">Nom</span>`).
pub fn addresses(html: &str) -> Vec<Address> {
    static SPAN: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"<span\b([^>]*class="[^"]*rcmContactAddress[^"]*"[^>]*)>([\s\S]*?)</span>"#).unwrap());
    static LINK: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"<a\b([^>]*class="[^"]*rcmContactAddress[^"]*"[^>]*)>([\s\S]*?)</a>"#).unwrap());
    let mut found: Vec<(usize, Address)> = Vec::new();
    for re in [&*SPAN, &*LINK] {
        for caps in re.captures_iter(html) {
            let attributes = &caps[1];
            let label = plain(&caps[2]);
            let mut email = attribute("title", attributes).map(|t| decode_entities(&t)).unwrap_or_default();
            if !email.contains('@') {
                if let Some(href) = attribute("href", attributes).map(|h| decode_entities(&h)) {
                    if href.to_lowercase().starts_with("mailto:") {
                        let raw = href[7..].split('?').next().unwrap_or_default();
                        email = percent_decode(raw);
                    }
                }
            }
            if !email.contains('@') && label.contains('@') {
                email = label.clone();
            }
            let name = if label == email { String::new() } else { label };
            found.push((caps.get(0).unwrap().start(), Address { name, email }));
        }
    }
    if !found.is_empty() {
        found.sort_by_key(|(at, _)| *at);
        return found.into_iter().map(|(_, a)| a).collect();
    }
    let text = plain(html);
    if text.is_empty() {
        return Vec::new();
    }
    let is_email = text.contains('@');
    vec![Address { name: if is_email { String::new() } else { text.clone() }, email: if is_email { text } else { String::new() } }]
}

fn percent_decode(text: &str) -> String {
    url::form_urlencoded::parse(format!("x={}", text.replace('+', "%2B")).as_bytes())
        .next()
        .map(|(_, v)| v.into_owned())
        .unwrap_or_else(|| text.to_string())
}

// MARK: Message (aperçu)

pub fn message(html: &str, uid: i64, mailbox: &str, safe: bool) -> Message {
    static VOICE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<span class="voice">[\s\S]*?</span>|<a\b[\s\S]*?</a>"#).unwrap());
    let subject = first_match(r#"<h2[^>]*class="subject"[^>]*>([\s\S]*?)</h2>"#, html).unwrap_or_default();
    let subject = VOICE.replace_all(&subject, "");
    let header = |name: &str| first_match(&format!(r#"<td[^>]*class="header {name}\b[^"]*"[^>]*>([\s\S]*?)</td>"#), html).unwrap_or_default();
    Message {
        uid,
        mailbox: mailbox.to_string(),
        subject: plain(&subject),
        from: addresses(&header("from")),
        to: addresses(&header("to")),
        cc: addresses(&header("cc")),
        reply_to: addresses(&header("replyto")),
        date_text: plain(&header("date")),
        body_html: element("messagebody", html).unwrap_or_default(),
        attachments: attachments(html),
        has_blocked_remote_content: !safe && html.contains("remote-objects-message"),
        is_safe: safe,
    }
}

pub fn attachments(html: &str) -> Vec<Attachment> {
    let Some(list) = first_match(r#"(<ul[^>]*id="attachment-list"[\s\S]*?</ul>)"#, html) else { return Vec::new() };
    let mut seen = HashSet::new();
    matches(r#"<li\b([^>]*)>([\s\S]*?)</li>"#, &list)
        .into_iter()
        .filter_map(|groups| {
            let item = &groups[1];
            let href = first_match(r#"href="([^"]*_part=[^"]*)""#, item).map(|h| decode_entities(&h))?;
            let absolute = Url::parse(BASE).ok()?.join(&href).ok()?;
            let part = absolute.query_pairs().find(|(k, _)| k == "_part").map(|(_, v)| v.into_owned())?;
            if !seen.insert(part.clone()) {
                return None;
            }
            let name = first_match(r#"class="attachment-name"[^>]*>([\s\S]*?)</span>"#, item)
                .map(|n| plain(&n))
                .or_else(|| attribute("title", item).map(|t| decode_entities(&t)))
                .unwrap_or_else(|| format!("Pièce jointe {part}"));
            let size = first_match(r#"class="attachment-size"[^>]*>([\s\S]*?)</span>"#, item).map(|s| plain(&s)).unwrap_or_default();
            let classes = attribute("class", &groups[0]).unwrap_or_default();
            Some(Attachment {
                part,
                name,
                size_text: size.trim_matches(|c: char| "()~ ".contains(c)).to_string(),
                mime_type: classes.replace(' ', "/"),
            })
        })
        .collect()
}

/// Contenu d'un `<div id="…">`, en suivant l'imbrication des `<div>`.
pub fn element(id: &str, html: &str) -> Option<String> {
    static DIV: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<div\b|</div\s*>").unwrap());
    let start = html.find(&format!("<div id=\"{id}\"")).or_else(|| html.find(&format!("id=\"{id}\"")))?;
    let content_start = start + html[start..].find('>')? + 1;
    let mut depth = 1;
    for found in DIV.find_iter(&html[content_start..]) {
        depth += if found.as_str().starts_with("</") { -1 } else { 1 };
        if depth == 0 {
            return Some(html[content_start..content_start + found.start()].to_string());
        }
    }
    Some(html[content_start..].to_string())
}

// MARK: Pages et environnement

/// Objet passé à `rcmail.set_env({…})` (le premier, le plus complet).
pub fn env(html: &str) -> Option<Map<String, Value>> {
    json_object_after("rcmail.set_env(", html)?.as_object().cloned()
}

pub fn folders(env: &Map<String, Value>) -> Vec<Folder> {
    let empty = Map::new();
    let boxes = env.get("mailboxes").and_then(Value::as_object).unwrap_or(&empty);
    let delimiter = env.get("delimiter").and_then(Value::as_str).unwrap_or(".");
    let mut order: Vec<String> = env
        .get("mailboxes_list")
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(|v| v.as_str().map(str::to_string)).collect())
        .unwrap_or_default();
    if order.is_empty() {
        order = boxes.keys().cloned().collect();
        order.sort_by(|a, b| (a != "INBOX").cmp(&(b != "INBOX")).then_with(|| a.to_lowercase().cmp(&b.to_lowercase())));
    }
    order
        .into_iter()
        .filter_map(|id| {
            let mailbox = boxes.get(&id)?.as_object()?;
            if mailbox.get("virtual").and_then(Value::as_bool).unwrap_or(false) {
                return None;
            }
            let class = mailbox.get("class").and_then(Value::as_str).unwrap_or_default().to_lowercase();
            let role = match class.as_str() {
                "inbox" | "drafts" | "sent" | "junk" | "trash" | "archive" => class,
                _ => "other".to_string(),
            };
            let components = id.split(delimiter).count();
            let depth = if role == "other" {
                components.saturating_sub(if id.starts_with(&format!("INBOX{delimiter}")) { 2 } else { 1 })
            } else {
                0
            };
            let name = decode_entities(mailbox.get("name").and_then(Value::as_str).unwrap_or(&id));
            Some(Folder { id, name, role, depth })
        })
        .collect()
}

// MARK: Rédaction

pub fn draft(html: &str, mode: &ComposeMode) -> Option<Draft> {
    let env = env(html).unwrap_or_default();
    let compose_id = input_value("_id", html)
        .or_else(|| env.get("compose_id").and_then(Value::as_str).map(str::to_string))
        .filter(|id| !id.is_empty())?;

    let mut identities = Vec::new();
    let mut selected = None;
    if let Some(select) = first_match(r#"<select[^>]*name="_from"[^>]*>([\s\S]*?)</select>"#, html) {
        for groups in matches(r#"<option\b([^>]*)>([\s\S]*?)</option>"#, &select) {
            let Some(value) = attribute("value", &groups[0]) else { continue };
            if groups[0].contains("selected") {
                selected = Some(value.clone());
            }
            identities.push(Identity { id: value, label: plain(&groups[1]) });
        }
    }

    let prefill = textarea("_message", html).unwrap_or_default();
    let is_html = input_value("_is_html", html).as_deref() == Some("1");
    let (body, quote) = match mode {
        ComposeMode::Draft { .. } => (if is_html { text_from_html(&prefill) } else { prefill }, String::new()),
        _ => (String::new(), prefill),
    };

    let mut attachments = Vec::new();
    if let Some(list) = first_match(r#"(<ul[^>]*id="attachment-list"[\s\S]*?</ul>)"#, html) {
        for groups in matches(r#"<li\b([^>]*)>([\s\S]*?)</li>"#, &list) {
            let Some(id) = attribute("id", &groups[0]).filter(|id| id.starts_with("rcmfile")) else { continue };
            let name = first_match(r#"class="attachment-name"[^>]*>([\s\S]*?)</span>"#, &groups[1])
                .map(|n| plain(&n))
                .unwrap_or_else(|| plain(&groups[1]));
            attachments.push(ComposeAttachment { id: id["rcmfile".len()..].to_string(), name, size_text: String::new() });
        }
    }

    Some(Draft {
        compose_id,
        identity_id: selected.or_else(|| identities.first().map(|i| i.id.clone())).unwrap_or_default(),
        identities,
        to: textarea("_to", html).unwrap_or_default(),
        cc: textarea("_cc", html).unwrap_or_default(),
        bcc: textarea("_bcc", html).unwrap_or_default(),
        subject: input_value("_subject", html).unwrap_or_default(),
        quote: quote.trim().to_string(),
        quote_is_html: is_html,
        body,
        attachments,
        draft_save_id: input_value("_draft_saveid", html).unwrap_or_default(),
        max_file_size: jv::int(env.get("max_filesize")).unwrap_or(20 * 1024 * 1024),
        form_fields: form_fields(html),
    })
}

/// Champs du formulaire de rédaction (valeurs par défaut choisies par Roundcube).
/// Les options (dossier « Envoyés », priorité, accusés) sont hors de la balise <form> : on lit toute la page.
pub fn form_fields(html: &str) -> Vec<(String, String)> {
    const IGNORED: [&str; 4] = ["_q", "_attachments[]", "_search", "_scope"];
    let mut fields: Vec<(String, String)> = Vec::new();
    for groups in matches(r#"(<input\b[^>]*>)"#, html) {
        let tag = &groups[0];
        let Some(name) = attribute("name", tag) else { continue };
        if !name.starts_with('_') || IGNORED.contains(&name.as_str()) || fields.iter().any(|(n, _)| *n == name) {
            continue;
        }
        let kind = attribute("type", tag).unwrap_or_else(|| "text".into()).to_lowercase();
        if matches!(kind.as_str(), "file" | "button" | "submit") {
            continue;
        }
        if (kind == "checkbox" || kind == "radio") && !tag.contains("checked") {
            continue;
        }
        let value = attribute("value", tag).map(|v| decode_entities(&v)).unwrap_or_else(|| if kind == "checkbox" { "1".into() } else { String::new() });
        fields.push((name, value));
    }
    for groups in matches(r#"<select\b([^>]*)>([\s\S]*?)</select>"#, html) {
        let Some(name) = attribute("name", &groups[0]).filter(|n| n.starts_with('_')) else { continue };
        let options: Vec<String> = matches(r#"<option\b([^>]*)>"#, &groups[1]).into_iter().map(|g| g[0].clone()).collect();
        if let Some(chosen) = options.iter().find(|o| o.contains("selected")).or(options.first()) {
            fields.push((name, attribute("value", chosen).map(|v| decode_entities(&v)).unwrap_or_default()));
        }
    }
    fields
}

pub fn textarea(name: &str, html: &str) -> Option<String> {
    first_match(&format!(r#"<textarea[^>]*\bname="{}"[^>]*>([\s\S]*?)</textarea>"#, regex::escape(name)), html).map(|t| decode_entities(&t))
}

pub fn input_value(name: &str, html: &str) -> Option<String> {
    let tag = first_match(&format!(r#"(<input\b[^>]*\bname="{}"[^>]*>)"#, regex::escape(name)), html)?;
    attribute("value", &tag).map(|v| decode_entities(&v))
}

/// Issue d'un envoi (page renvoyée dans le cadre caché de Roundcube) : identifiant du brouillon le cas échéant.
pub fn send_outcome(html: &str, draft: bool) -> Result<Option<String>, AppError> {
    if html.contains("sent_successfully") {
        return Ok(None);
    }
    if draft {
        if let Some(at) = html.find("set_draft_id(") {
            let rest: String = html[at + "set_draft_id(".len()..].chars().take(80).collect();
            let id = rest.split(')').next().unwrap_or_default().trim_matches(|c: char| "\"' ".contains(c)).to_string();
            return Ok(Some(id));
        }
    }
    if let Some(raw) = first_match(r#"display_message\("((?:\\.|[^"\\])*)",\s*"error""#, html) {
        let decoded = serde_json::from_str::<String>(&format!("\"{raw}\"")).unwrap_or(raw);
        return Err(AppError::new("server", plain(&decoded)));
    }
    Err(AppError::unexpected("Le webmail n'a pas confirmé l'envoi. Vérifie le dossier « Envoyés » avant de réessayer."))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_list_rows() {
        let json: Value = serde_json::json!({
            "env": {"mailbox": "INBOX", "messagecount": 42, "pagecount": 3, "current_page": 1},
            "exec": "this.set_unread_count(\"INBOX\",5,true);\nthis.add_message_row(12,{\"fromto\":\"<span title=\\\"jean.dupont@univ-reims.fr\\\" class=\\\"adr\\\"><span class=\\\"rcmContactAddress\\\" title=\\\"jean.dupont@univ-reims.fr\\\">Jean Dupont</span></span>\",\"subject\":\"TP MPI &amp; OpenMP\",\"date\":\"Aujourd'hui 10:02\",\"size\":\"12 Ko\"},{\"seen\":0,\"flagged\":1,\"ctype\":\"multipart/mixed\",\"mbox\":\"INBOX\"},false);"
        });
        let page = list_page(&json, "INBOX", None);
        assert_eq!(page.total_count, 42);
        assert_eq!(page.page_count, 3);
        assert_eq!(page.unread.get("INBOX"), Some(&5));
        let row = &page.messages[0];
        assert_eq!(row.uid, 12);
        assert_eq!(row.subject, "TP MPI & OpenMP");
        assert_eq!(row.people[0].email, "jean.dupont@univ-reims.fr");
        assert_eq!(row.people[0].name, "Jean Dupont");
        assert!(!row.is_seen && row.is_flagged && row.has_attachment);
    }

    #[test]
    fn message_body_with_nested_divs() {
        let html = r#"<h2 class="subject"><span class="voice">Objet</span>Rappel examen</h2>
            <table><tr><td class="header from"><a href="mailto:prof%40univ-reims.fr" class="rcmContactAddress">Prof</a></td></tr></table>
            <div id="messagebody"><div class="pre">Bonjour<div>imbriqué</div></div></div><div>après</div>
            <ul id="attachment-list"><li class="application pdf"><a href="./?_task=mail&amp;_action=get&amp;_uid=3&amp;_part=2"><span class="attachment-name">sujet.pdf</span><span class="attachment-size">(~120 Ko)</span></a></li></ul>"#;
        let message = message(html, 3, "INBOX", false);
        assert_eq!(message.subject, "Rappel examen");
        assert_eq!(message.from[0].email, "prof@univ-reims.fr");
        assert_eq!(message.body_html, r#"<div class="pre">Bonjour<div>imbriqué</div></div>"#);
        assert_eq!(message.attachments[0].part, "2");
        assert_eq!(message.attachments[0].name, "sujet.pdf");
        assert_eq!(message.attachments[0].size_text, "120 Ko");
        assert_eq!(message.attachments[0].mime_type, "application/pdf");
    }

    #[test]
    fn folders_from_env() {
        let env: Map<String, Value> = serde_json::from_str(
            r#"{"delimiter":".","mailboxes_list":["INBOX","Sent","INBOX.Cours","INBOX.Cours.MPI"],
                "mailboxes":{"INBOX":{"name":"Réception","class":"inbox"},"Sent":{"name":"Envoyés","class":"sent"},
                "INBOX.Cours":{"name":"Cours"},"INBOX.Cours.MPI":{"name":"MPI"}}}"#,
        )
        .unwrap();
        let folders = folders(&env);
        assert_eq!(folders.iter().map(|f| f.depth).collect::<Vec<_>>(), vec![0, 0, 0, 1]);
        assert_eq!(folders[1].role, "sent");
    }

    #[test]
    fn send_outcomes() {
        assert!(matches!(send_outcome("parent.rcmail.sent_successfully('ok')", false), Ok(None)));
        assert_eq!(send_outcome("rcmail.set_draft_id(\"1234\");", true).unwrap(), Some("1234".into()));
        let error = send_outcome(r#"display_message("Adresse invalide : x", "error")"#, false).unwrap_err();
        assert_eq!(error.message, "Adresse invalide : x");
    }
}
