//! Dépôt de fichiers sur un devoir Moodle, en deux temps : récapitulatif vérifié, puis envoi confirmé.
//! Rien n'est modifié sur Moodle tant que l'étudiant n'a pas validé le récapitulatif.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

use futures_util::StreamExt;
use regex::Regex;
use serde::Serialize;
use serde_json::Value;
use sha2::{Digest, Sha256};
use tokio::io::AsyncReadExt;
use unicode_normalization::UnicodeNormalization;
use url::Url;

use super::client::{moodle_url, readable, MoodleClient};
use super::html::{self, json as jv, Page};
use crate::error::{AppError, AppResult};

const PLAN_LIFETIME: Duration = Duration::from_secs(15 * 60);

#[derive(Clone, Copy, PartialEq, Eq, Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    Add,
    Replace,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalFile {
    pub path: String,
    pub name: String,
    pub size: u64,
    pub sha256: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteFile {
    pub filename: String,
    pub filepath: String,
    pub size: u64,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Plan {
    pub id: String,
    pub assignment_id: i64,
    pub title: String,
    pub page_url: String,
    pub dates: Vec<String>,
    pub status: Vec<(String, String)>,
    pub mode: Mode,
    pub files: Vec<LocalFile>,
    pub existing: Vec<RemoteFile>,
    pub statement: String,
    pub notice: String,
    #[serde(skip)]
    existing_fingerprint: String,
    #[serde(skip)]
    created: Option<Instant>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SubmissionResult {
    pub is_draft: bool,
    pub page_url: String,
    pub status: Vec<(String, String)>,
}

struct ManagerInfo {
    item_id: i64,
    list: Vec<RemoteFile>,
    max_bytes: i64,
    max_files: i64,
    client_id: String,
    accepted_types: Vec<String>,
    context_id: i64,
    area_max_bytes: i64,
    author: String,
}

struct SubmissionForm {
    fields: Vec<(String, String)>,
    manager: ManagerInfo,
    upload_repo: String,
    statement: String,
    notice: String,
}

impl SubmissionForm {
    fn value(&self, name: &str) -> Option<String> {
        self.fields.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone())
    }
    fn set(&mut self, name: &str, value: &str) {
        match self.fields.iter_mut().find(|(k, _)| k == name) {
            Some(field) => field.1 = value.to_string(),
            None => self.fields.push((name.to_string(), value.to_string())),
        }
    }
}

pub struct Plans(Mutex<HashMap<String, Plan>>);

impl Plans {
    pub fn new() -> Self {
        Self(Mutex::new(HashMap::new()))
    }
}

fn nfc(text: &str) -> String {
    text.nfc().collect()
}

impl MoodleClient {
    pub async fn prepare_submission(&self, plans: &Plans, assignment: &str, paths: Vec<String>, mode: Mode) -> AppResult<Plan> {
        let id = assignment_id(assignment)?;
        if paths.is_empty() {
            return Err(AppError::refused("Choisis au moins un fichier à déposer."));
        }
        if paths.len() > 20 {
            return Err(AppError::refused("20 fichiers au maximum par dépôt."));
        }
        let raw = self.page_path(&format!("/mod/assign/view.php?id={id}")).await?;
        let (title, dates, status) = {
            static SUFFIX: LazyLock<Regex> = LazyLock::new(|| Regex::new(r" \| URCA$").unwrap());
            let page = raw.parse();
            let title = SUFFIX.replace(&page.title(), "").into_owned();
            let dates_node = page.first("[data-region=activity-dates], .activity-dates");
            let mut dates: Vec<String> = dates_node
                .map(|node| html::children_elements(node).filter(|c| c.value().name() == "div").map(|c| html::text(Some(c))).collect())
                .unwrap_or_default();
            dates.retain(|d| !d.is_empty());
            if dates.is_empty() {
                let whole = html::text(dates_node);
                if !whole.is_empty() {
                    dates.push(whole);
                }
            }
            (title, dates, Page::key_value_rows(page.first(".submissionstatustable")))
        };
        let form = self.read_form(id).await?;
        let mut files = Vec::new();
        for path in &paths {
            files.push(inspect(Path::new(path)).await?);
        }
        check(&files, &form.manager, mode)?;
        let plan = Plan {
            id: uuid::Uuid::new_v4().to_string(),
            assignment_id: id,
            title,
            page_url: moodle_url(&format!("/mod/assign/view.php?id={id}")).to_string(),
            dates,
            status,
            mode,
            files,
            existing_fingerprint: fingerprint(&form.manager.list),
            existing: form.manager.list,
            statement: form.statement,
            notice: form.notice,
            created: Some(Instant::now()),
        };
        plans.0.lock().unwrap().insert(plan.id.clone(), plan.clone());
        Ok(plan)
    }

    pub async fn submit(&self, plans: &Plans, plan_id: &str, accept_statement: bool) -> AppResult<SubmissionResult> {
        let plan = plans
            .0
            .lock()
            .unwrap()
            .remove(plan_id)
            .ok_or_else(|| AppError::refused("Récapitulatif introuvable. Rien n'a été envoyé : vérifie à nouveau."))?;
        if plan.created.map(|c| c.elapsed() > PLAN_LIFETIME).unwrap_or(true) {
            return Err(AppError::refused("Récapitulatif expiré (15 min). Rien n'a été envoyé : vérifie à nouveau."));
        }
        if !plan.statement.is_empty() && !accept_statement {
            // Le récapitulatif reste valable : l'étudiant peut cocher la déclaration et renvoyer.
            let statement = plan.statement.clone();
            plans.0.lock().unwrap().insert(plan.id.clone(), plan);
            return Err(AppError::refused(format!("Rien n'a été envoyé. Accepte d'abord la déclaration : « {statement} »")));
        }
        let mut current = Vec::new();
        for file in &plan.files {
            current.push(inspect(Path::new(&file.path)).await?);
        }
        if current.iter().zip(&plan.files).any(|(a, b)| a.sha256 != b.sha256) {
            return Err(AppError::refused("Un fichier a changé depuis le récapitulatif. Rien n'a été envoyé : vérifie à nouveau."));
        }
        let mut form = self.read_form(plan.assignment_id).await?;
        if fingerprint(&form.manager.list) != plan.existing_fingerprint || form.statement != plan.statement {
            return Err(AppError::refused("Le dépôt a changé sur Moodle depuis le récapitulatif. Rien n'a été envoyé : vérifie à nouveau."));
        }
        self.fill_draft(&form, &current, plan.mode).await?;
        if !form.statement.is_empty() {
            form.set("submissionstatement", "1");
        }
        form.set("submitbutton", "Enregistrer");
        let link = format!("/mod/assign/view.php?id={}", plan.assignment_id);
        let refusal = match self.post("/mod/assign/view.php", &form.fields).await {
            Ok(raw) => {
                let page = raw.parse();
                let scope = page.main().unwrap_or_else(|| page.root());
                scope
                    .select(&html::selector(".invalid-feedback, .alert-danger, .errormessage"))
                    .map(|e| html::text(Some(e)))
                    .filter(|t| !t.is_empty())
                    .collect::<Vec<_>>()
                    .join(" ")
            }
            Err(error) => {
                return Err(AppError::unexpected(format!(
                    "État incertain : l'enregistrement a été demandé mais la réponse est illisible ({error}). Vérifie la page du devoir sur Moodle."
                )));
            }
        };
        let raw = self.page_path(&link).await?;
        let (online, status, is_draft) = {
            let page = raw.parse();
            let table = page.first(".submissionstatustable");
            let online: Vec<String> = table
                .map(|t| {
                    t.select(&html::selector("a[href*='assignsubmission_file']"))
                        .filter_map(|a| a.value().attr("href"))
                        .filter_map(|href| Url::parse(super::ORIGIN).ok()?.join(href).ok())
                        .filter_map(|u| u.path_segments().and_then(|mut s| s.next_back()).map(super::client::urlencoding_decode))
                        .map(|name| nfc(&name))
                        .collect()
                })
                .unwrap_or_default();
            let table_text = html::text(table);
            let is_draft = page.first("form input[name=action][value=submit]").is_some() || table_text.to_lowercase().contains("brouillon");
            (online, Page::key_value_rows(table), is_draft)
        };
        let missing: Vec<&str> = current.iter().filter(|f| !online.contains(&nfc(&f.name))).map(|f| f.name.as_str()).collect();
        if !missing.is_empty() {
            let site = if refusal.is_empty() { String::new() } else { format!(" Message du site : {refusal}") };
            return Err(AppError::unexpected(format!(
                "Dépôt NON confirmé : {} n'apparaît pas sur Moodle.{site} Vérifie la page du devoir.",
                missing.join(", ")
            )));
        }
        self.clear_cache();
        Ok(SubmissionResult { is_draft, page_url: moodle_url(&link).to_string(), status })
    }

    async fn read_form(&self, id: i64) -> AppResult<SubmissionForm> {
        let raw = self.page_path(&format!("/mod/assign/view.php?id={id}&action=editsubmission")).await?;
        parse_form(&raw.parse())
    }

    async fn fill_draft(&self, form: &SubmissionForm, files: &[LocalFile], mode: Mode) -> AppResult<()> {
        let manager = &form.manager;
        let base: Vec<(String, String)> = vec![
            ("sesskey".into(), form.value("sesskey").unwrap_or_else(|| self.sesskey())),
            ("itemid".into(), manager.item_id.to_string()),
            ("client_id".into(), manager.client_id.clone()),
        ];
        if mode == Mode::Replace {
            for old in &manager.list {
                let mut fields = base.clone();
                fields.push(("filepath".into(), old.filepath.clone()));
                fields.push(("filename".into(), old.filename.clone()));
                self.post_json("/repository/draftfiles_ajax.php?action=delete", &fields).await?;
            }
        }
        for file in files {
            let mut fields = base.clone();
            for (k, v) in [
                ("repo_id", form.upload_repo.clone()),
                ("env", "filemanager".into()),
                ("savepath", "/".into()),
                ("title", file.name.clone()),
                ("author", manager.author.clone()),
                ("license", "unknown".into()),
                ("ctx_id", manager.context_id.to_string()),
                ("maxbytes", manager.max_bytes.to_string()),
                ("areamaxbytes", manager.area_max_bytes.to_string()),
            ] {
                fields.push((k.into(), v));
            }
            let types = if manager.accepted_types.is_empty() { vec!["*".to_string()] } else { manager.accepted_types.clone() };
            for t in types {
                fields.push(("accepted_types[]".into(), t));
            }
            let boundary = format!("DashboardCHPS-{}", uuid::Uuid::new_v4());
            let (body, length) = multipart_body(&fields, file, "repo_upload_file", &boundary).await?;
            let reply = self.post_multipart("/repository/repository_ajax.php?action=upload", body, length, &boundary).await?;
            if reply.contains_key("error") || reply.contains_key("event") {
                let reason = jv::string(reply.get("error")).unwrap_or_else(|| "un fichier du même nom existe déjà".into());
                return Err(AppError::refused(format!("Envoi de {} refusé : {reason}. Le rendu en ligne n'a pas été modifié.", file.name)));
            }
        }
        let mut fields = base.clone();
        fields.push(("filepath".into(), "/".into()));
        let listing = self.post_json("/repository/draftfiles_ajax.php?action=list", &fields).await?;
        let list: Vec<(String, i64)> = jv::objects(listing.get("list"))
            .into_iter()
            .map(|f| (nfc(&jv::string(f.get("filename")).unwrap_or_default()), jv::int(f.get("size")).unwrap_or(-1)))
            .collect();
        let mut expected: Vec<(String, i64)> =
            if mode == Mode::Add { manager.list.iter().map(|f| (f.filename.clone(), f.size as i64)).collect() } else { vec![] };
        expected.extend(files.iter().map(|f| (f.name.clone(), f.size as i64)));
        let same = list.len() == expected.len() && expected.iter().all(|(name, size)| list.iter().any(|(n, s)| *n == nfc(name) && s == size));
        if !same {
            let received = list.iter().map(|(n, _)| n.as_str()).collect::<Vec<_>>().join(", ");
            let received = if received.is_empty() { "aucun".to_string() } else { received };
            return Err(AppError::unexpected(format!(
                "Les fichiers reçus par Moodle ne correspondent pas ({received}). Le rendu en ligne n'a pas été modifié."
            )));
        }
        Ok(())
    }
}

fn parse_form(page: &Page) -> AppResult<SubmissionForm> {
    let form = page
        .all("form")
        .into_iter()
        .find(|f| f.select(&html::selector("input[name=action][value=savesubmission]")).next().is_some());
    let Some(form) = form else {
        let scope = page.main().unwrap_or_else(|| page.root());
        let reason = html::text(scope.select(&html::selector(".alert, .errormessage, .submissionstatustable")).next());
        let reason: String = reason.chars().take(400).collect();
        let suffix = if reason.is_empty() { String::new() } else { format!(" {reason}") };
        return Err(AppError::refused(format!("Ce devoir n'accepte pas de dépôt actuellement.{suffix}")));
    };
    let item_id = html::attr(form.select(&html::selector("input[name=files_filemanager]")).next(), "value");
    let manager = html::json_object_after("form_filemanager.init(Y, {", &page.html)
        .and_then(|json| manager_info(&json))
        .filter(|m| Some(m.item_id.to_string()) == item_id)
        .ok_or_else(|| AppError::refused("Ce devoir n'accepte pas de fichier, ou son formulaire a changé."))?;
    static REPO: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#""id":"?(\d+)"?,"name":"[^"]*","type":"upload""#).unwrap());
    let upload_repo = REPO
        .captures(&page.html)
        .map(|c| c[1].to_string())
        .ok_or_else(|| AppError::refused("L'envoi de fichiers n'est pas disponible sur ce formulaire."))?;

    let mut fields: Vec<(String, String)> = Vec::new();
    for element in form.select(&html::selector("input[name], textarea[name], select[name]")) {
        let value = element.value();
        let name = value.attr("name").unwrap_or_default().to_string();
        match value.name() {
            "input" => {
                let kind = value.attr("type").unwrap_or("text").to_lowercase();
                if ["submit", "button", "file", "image", "reset"].contains(&kind.as_str()) || name == "submissionstatement" {
                    continue;
                }
                if kind == "checkbox" || kind == "radio" {
                    if value.attr("checked").is_none() {
                        continue;
                    }
                    fields.push((name, value.attr("value").unwrap_or("on").to_string()));
                } else {
                    fields.push((name, value.attr("value").unwrap_or_default().to_string()));
                }
            }
            "textarea" => fields.push((name, element.text().collect())),
            "select" => {
                let options: Vec<_> = element.select(&html::selector("option")).collect();
                let selected: Vec<_> = options.iter().filter(|o| o.value().attr("selected").is_some()).cloned().collect();
                let chosen = if selected.is_empty() && value.attr("multiple").is_none() { options.into_iter().take(1).collect() } else { selected };
                for option in chosen {
                    let v = option.value().attr("value").map(str::to_string).unwrap_or_else(|| html::collapse(&option.text().collect::<String>()));
                    fields.push((name.clone(), v));
                }
            }
            _ => {}
        }
    }

    let mut statement = String::new();
    if let Some(boxed) = form.select(&html::selector("input[type=checkbox][name=submissionstatement]")).next() {
        let container = boxed
            .ancestors()
            .filter_map(scraper::ElementRef::wrap)
            .find(|a| html::has_class(a, "fitem") || html::has_class(a, "form-group") || html::has_class(a, "form-check"));
        statement = html::text(container);
        if statement.is_empty() {
            statement = "Déclaration sur l'honneur".into();
        }
    }
    static NOTICE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"L.ensemble des fichiers envoyés seront soumis[^.]*\.?").unwrap());
    let main_text = html::text(page.main());
    let notice = NOTICE.find(&main_text).map(|m| m.as_str().to_string()).unwrap_or_default();
    Ok(SubmissionForm { fields, manager, upload_repo, statement, notice })
}

fn manager_info(json: &Value) -> Option<ManagerInfo> {
    let item_id = jv::int(json.get("itemid"))?;
    let list = jv::objects(json.get("list"))
        .into_iter()
        .map(|f| RemoteFile {
            filename: jv::string(f.get("filename")).unwrap_or_default(),
            filepath: jv::string(f.get("filepath")).unwrap_or_else(|| "/".into()),
            size: jv::int(f.get("size")).unwrap_or(0).max(0) as u64,
        })
        .collect();
    let types: Vec<String> = match json.get("accepted_types") {
        Some(Value::Array(items)) => items.iter().filter_map(|v| jv::string(Some(v))).collect(),
        Some(Value::String(single)) => vec![single.clone()],
        _ => vec![],
    };
    Some(ManagerInfo {
        item_id,
        list,
        max_bytes: jv::int(json.get("maxbytes")).unwrap_or(0),
        max_files: jv::int(json.get("maxfiles")).unwrap_or(0),
        client_id: jv::string(json.get("client_id")).unwrap_or_default(),
        accepted_types: types.into_iter().filter(|t| !t.is_empty() && t != "*").map(|t| t.to_lowercase()).collect(),
        context_id: jv::int(json.get("context").and_then(|c| c.get("id"))).unwrap_or(0),
        area_max_bytes: jv::int(json.get("areamaxbytes")).unwrap_or(-1),
        author: jv::string(json.get("author")).unwrap_or_default(),
    })
}

pub fn assignment_id(link: &str) -> AppResult<i64> {
    let url = readable(link)?;
    let id = url.query_pairs().find(|(k, _)| k == "id").and_then(|(_, v)| v.parse::<i64>().ok());
    match id {
        Some(id) if url.path() == "/mod/assign/view.php" && id > 0 => Ok(id),
        _ => Err(AppError::refused("Ce lien n'est pas celui d'un devoir Moodle (/mod/assign/view.php?id=…).")),
    }
}

pub async fn inspect(path: &Path) -> AppResult<LocalFile> {
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let metadata = tokio::fs::metadata(path).await.ok().filter(|m| m.is_file()).ok_or_else(|| {
        AppError::refused(format!("Fichier introuvable (un dossier doit d'abord être compressé en ZIP) : {name}"))
    })?;
    if metadata.len() == 0 {
        return Err(AppError::refused(format!("Fichier vide : {name}")));
    }
    if name.starts_with('.') {
        return Err(AppError::refused(format!("Fichier caché refusé : {name}")));
    }
    let mut file = tokio::fs::File::open(path).await?;
    let mut hasher = Sha256::new();
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        let read = file.read(&mut buffer).await?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }
    Ok(LocalFile { path: path.to_string_lossy().into_owned(), name, size: metadata.len(), sha256: hex::encode(hasher.finalize()) })
}

fn check(files: &[LocalFile], manager: &ManagerInfo, mode: Mode) -> AppResult<()> {
    let names: Vec<String> = files.iter().map(|f| f.name.to_lowercase()).collect();
    let unique: std::collections::HashSet<_> = names.iter().collect();
    if unique.len() != names.len() {
        return Err(AppError::refused("Deux fichiers portent le même nom."));
    }
    let kept: &[RemoteFile] = if mode == Mode::Add { &manager.list } else { &[] };
    if let Some(clash) = kept.iter().find(|f| names.contains(&f.filename.to_lowercase())) {
        return Err(AppError::refused(format!("{} est déjà déposé. Choisis « Remplacer tout » ou renomme le fichier.", clash.filename)));
    }
    if manager.max_files > 0 && (kept.len() + files.len()) as i64 > manager.max_files {
        return Err(AppError::refused(format!(
            "Ce devoir accepte {} fichier(s) au maximum ({} déjà déposé(s), {} à envoyer).",
            manager.max_files,
            kept.len(),
            files.len()
        )));
    }
    for file in files {
        if manager.max_bytes > 0 && file.size as i64 > manager.max_bytes {
            return Err(AppError::refused(format!(
                "{} dépasse la taille maximale ({} pour {}).",
                file.name,
                human(file.size as i64),
                human(manager.max_bytes)
            )));
        }
        let ext = format!(".{}", Path::new(&file.name).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default());
        if !manager.accepted_types.is_empty() && !manager.accepted_types.contains(&ext) {
            return Err(AppError::refused(format!(
                "{} : format refusé. Formats acceptés : {}.",
                file.name,
                manager.accepted_types.join(", ")
            )));
        }
    }
    Ok(())
}

fn fingerprint(files: &[RemoteFile]) -> String {
    let mut lines: Vec<String> = files.iter().map(|f| format!("{}|{}|{}", f.filepath, f.filename, f.size)).collect();
    lines.sort();
    lines.join("\n")
}

fn human(bytes: i64) -> String {
    if bytes < 1024 * 1024 {
        format!("{} Ko", ((bytes as f64 / 1024.0).round() as i64).max(1))
    } else {
        format!("{:.1} Mo", bytes as f64 / 1024.0 / 1024.0).replace('.', ",")
    }
}

/// Corps multipart diffusé depuis le disque : champs, fichier, puis fermeture.
async fn multipart_body(fields: &[(String, String)], file: &LocalFile, field_name: &str, boundary: &str) -> AppResult<(reqwest::Body, u64)> {
    fn quoted(text: &str) -> String {
        text.replace('\\', "\\\\").replace('"', "%22").replace(['\r', '\n'], " ")
    }
    let mut head = String::new();
    for (name, value) in fields {
        head.push_str(&format!("--{boundary}\r\nContent-Disposition: form-data; name=\"{}\"\r\n\r\n{value}\r\n", quoted(name)));
    }
    head.push_str(&format!(
        "--{boundary}\r\nContent-Disposition: form-data; name=\"{field_name}\"; filename=\"{}\"\r\nContent-Type: application/octet-stream\r\n\r\n",
        quoted(&file.name)
    ));
    let tail = format!("\r\n--{boundary}--\r\n");
    let handle = tokio::fs::File::open(PathBuf::from(&file.path)).await?;
    let length = head.len() as u64 + file.size + tail.len() as u64;
    let stream = futures_util::stream::once(async move { Ok::<_, std::io::Error>(bytes_from(head)) })
        .chain(tokio_util::io::ReaderStream::new(handle))
        .chain(futures_util::stream::once(async move { Ok(bytes_from(tail)) }));
    Ok((reqwest::Body::wrap_stream(stream), length))
}

fn bytes_from(text: String) -> bytes::Bytes {
    bytes::Bytes::from(text.into_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;

    const FORM: &str = r#"<html><body><div role="main">
        <p>L'ensemble des fichiers envoyés seront soumis à un contrôle anti-plagiat.</p>
        <form action="view.php" method="post">
          <input type="hidden" name="id" value="12">
          <input type="hidden" name="action" value="savesubmission">
          <input type="hidden" name="sesskey" value="K1">
          <input type="hidden" name="files_filemanager" value="99">
          <input type="checkbox" name="unchecked" value="1">
          <select name="lang"><option value="fr">FR</option><option value="en">EN</option></select>
          <div class="form-check"><input type="checkbox" name="submissionstatement" value="1"> Ce travail est le mien</div>
          <input type="submit" name="submitbutton" value="Enregistrer">
        </form></div>
        <script>M.form_filemanager.init(Y, {"itemid":99,"maxbytes":1048576,"maxfiles":2,"client_id":"c1","accepted_types":[".pdf",".zip"],"context":{"id":5},"areamaxbytes":-1,"author":"E","list":[{"filename":"old.pdf","filepath":"/","size":10}]});
        var repos = {"id":"4","name":"Déposer un fichier","type":"upload"};</script></body></html>"#;

    #[test]
    fn reads_submission_form() {
        let page = Page::new(Url::parse(super::super::ORIGIN).unwrap(), FORM.as_bytes());
        let form = parse_form(&page).expect("formulaire");
        assert_eq!(form.manager.item_id, 99);
        assert_eq!(form.upload_repo, "4");
        assert_eq!(form.statement, "Ce travail est le mien");
        assert!(form.notice.starts_with("L'ensemble des fichiers envoyés seront soumis"));
        assert_eq!(form.value("lang").as_deref(), Some("fr"));
        assert_eq!(form.value("unchecked"), None);
        assert_eq!(form.value("submitbutton"), None);
        assert_eq!(form.manager.list.len(), 1);

        let file = LocalFile { path: String::new(), name: "old.PDF".into(), size: 5, sha256: String::new() };
        assert!(check(std::slice::from_ref(&file), &form.manager, Mode::Add).is_err());
        assert!(check(std::slice::from_ref(&file), &form.manager, Mode::Replace).is_ok());
        let zip = LocalFile { name: "rendu.rar".into(), ..file.clone() };
        assert!(check(&[zip], &form.manager, Mode::Replace).is_err());
    }

    #[test]
    fn validates_assignment_links() {
        assert_eq!(assignment_id("https://cours.univ-reims.fr/mod/assign/view.php?id=77").unwrap(), 77);
        assert!(assignment_id("https://cours.univ-reims.fr/mod/forum/view.php?id=77").is_err());
        assert_eq!(human(2048), "2 Ko");
        assert_eq!(human(3 * 1024 * 1024 / 2), "1,5 Mo");
    }
}
