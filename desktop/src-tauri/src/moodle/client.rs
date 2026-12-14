//! Session CAS, appels AJAX et lecture des pages Moodle.

use std::collections::HashMap;
use std::future::Future;
use std::path::PathBuf;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};

use regex::Regex;
use reqwest::Method;
use serde_json::{json, Value};
use url::Url;

use super::html::{self, json as jv, Page};
use super::http::{form_encode, MoodleHttp, Response};
use super::*;
use crate::error::{AppError, AppResult};

const CACHE_LIFETIME: Duration = Duration::from_secs(5 * 60);
pub const MAX_DOWNLOAD_BYTES: u64 = 500 * 1024 * 1024;

pub enum Attempt<T> {
    Done(T),
    Expired,
}

/// Page reçue, analysée à la demande (l'arbre HTML n'est pas `Send`).
pub struct RawPage {
    pub url: Url,
    pub body: Vec<u8>,
}

impl RawPage {
    pub fn parse(&self) -> Page {
        Page::new(self.url.clone(), &self.body)
    }
}

pub struct MoodleClient {
    http: Mutex<Arc<MoodleHttp>>,
    credentials: Mutex<Option<Credentials>>,
    sesskey: Mutex<String>,
    rejection: Mutex<Option<AppError>>,
    login_lock: tokio::sync::Mutex<()>,
    cache: Mutex<HashMap<String, (Instant, Value)>>,
    pub temp_dir: PathBuf,
}

pub fn moodle_url(path: &str) -> Url {
    Url::parse(ORIGIN).unwrap().join(path).unwrap_or_else(|_| Url::parse(ORIGIN).unwrap())
}

impl MoodleClient {
    pub fn new(temp_dir: PathBuf) -> Self {
        Self {
            http: Mutex::new(Arc::new(MoodleHttp::new())),
            credentials: Mutex::new(None),
            sesskey: Mutex::new(String::new()),
            rejection: Mutex::new(None),
            login_lock: tokio::sync::Mutex::new(()),
            cache: Mutex::new(HashMap::new()),
            temp_dir,
        }
    }

    fn http(&self) -> Arc<MoodleHttp> {
        self.http.lock().unwrap().clone()
    }

    pub fn sesskey(&self) -> String {
        self.sesskey.lock().unwrap().clone()
    }

    pub fn use_credentials(&self, credentials: Option<Credentials>) {
        *self.credentials.lock().unwrap() = credentials;
        self.sesskey.lock().unwrap().clear();
        *self.rejection.lock().unwrap() = None;
        *self.http.lock().unwrap() = Arc::new(MoodleHttp::new());
        self.clear_cache();
    }

    pub fn clear_cache(&self) {
        self.cache.lock().unwrap().clear();
    }

    pub async fn ensure_login(&self) -> AppResult<()> {
        if let Some(rejection) = self.rejection.lock().unwrap().clone() {
            return Err(rejection);
        }
        if !self.sesskey().is_empty() {
            return Ok(());
        }
        // Une seule connexion à la fois : les appels concurrents attendent la même.
        let _guard = self.login_lock.lock().await;
        if let Some(rejection) = self.rejection.lock().unwrap().clone() {
            return Err(rejection);
        }
        if !self.sesskey().is_empty() {
            return Ok(());
        }
        let key = self.perform_login().await?;
        *self.sesskey.lock().unwrap() = key;
        Ok(())
    }

    async fn perform_login(&self) -> AppResult<String> {
        let credentials = self.credentials.lock().unwrap().clone();
        let Some(credentials) = credentials.filter(|c| !c.username.is_empty() && !c.password.is_empty()) else {
            return Err(AppError::no_credentials());
        };
        let http = self.http();
        http.clear_cookies();
        let mut response = http.request(Url::parse(LOGIN_URL).unwrap(), Method::GET, None, None, Duration::from_secs(30)).await?;
        if response.url.host_str() == Some(CAS_HOST) {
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
            let target = response
                .url
                .join(&action)
                .map_err(|_| AppError::unexpected("Adresse du formulaire CAS invalide."))?;
            response = http
                .request(target, Method::POST, Some(form_encode(&fields)), Some("application/x-www-form-urlencoded"), Duration::from_secs(30))
                .await?;
            if response.url.host_str() == Some(CAS_HOST) {
                let error = if response.status == 401 {
                    AppError::rejected("Le CAS a refusé l'identifiant ou le mot de passe. Vérifie-les dans Réglages → Moodle.")
                } else {
                    let page = Page::new(response.url.clone(), &response.body);
                    let title = html::text(page.first("h1, h2, title"));
                    let quoted = if title.is_empty() { String::new() } else { format!(" : « {title} »") };
                    AppError::rejected(format!(
                        "Le CAS demande une étape supplémentaire (double authentification, mot de passe expiré…){quoted}. \
                         Connecte-toi une fois dans ton navigateur, puis réessaie."
                    ))
                };
                *self.rejection.lock().unwrap() = Some(error.clone());
                return Err(error);
            }
        }
        let text = response.text();
        match html::sesskey(&text) {
            Some(key) if !html::is_logged_out(&response.url, &text) => Ok(key),
            _ => Err(AppError::unexpected(format!(
                "Connexion CAS réussie mais Moodle n'a pas ouvert de session ({}, HTTP {}).",
                response.url.path(),
                response.status
            ))),
        }
    }

    /// Reconnexion forcée (vérification des identifiants).
    pub async fn check(&self) -> AppResult<()> {
        self.sesskey.lock().unwrap().clear();
        self.ensure_login().await
    }

    async fn with_session<T, F, Fut>(&self, run: F) -> AppResult<T>
    where
        F: Fn(String) -> Fut,
        Fut: Future<Output = AppResult<Attempt<T>>>,
    {
        for _ in 0..2 {
            self.ensure_login().await?;
            let used = self.sesskey();
            match run(used.clone()).await? {
                Attempt::Done(value) => return Ok(value),
                Attempt::Expired => {
                    let mut key = self.sesskey.lock().unwrap();
                    if *key == used {
                        key.clear();
                    }
                }
            }
        }
        Err(AppError::expired())
    }

    fn cached(&self, key: &str) -> Option<Value> {
        let cache = self.cache.lock().unwrap();
        cache.get(key).filter(|(at, _)| at.elapsed() < CACHE_LIFETIME).map(|(_, v)| v.clone())
    }

    fn remember(&self, key: &str, value: &Value) {
        self.cache.lock().unwrap().insert(key.to_string(), (Instant::now(), value.clone()));
    }

    fn forget(&self, key: &str) {
        self.cache.lock().unwrap().remove(key);
    }

    pub async fn page(&self, url: Url) -> AppResult<RawPage> {
        let http = self.http();
        self.with_session(|_| {
            let http = http.clone();
            let url = url.clone();
            async move {
                let response = http.request(url, Method::GET, None, None, Duration::from_secs(30)).await?;
                let html_text = if response.is_html() { response.text() } else { String::new() };
                if html::is_logged_out(&response.url, &html_text) {
                    return Ok(Attempt::Expired);
                }
                if !response.is_html() {
                    return Err(AppError::refused(format!("Ce lien mène à un fichier ({}), pas à une page.", response.content_type)));
                }
                if !response.is_ok() {
                    let page = Page::new(response.url.clone(), &response.body);
                    let message = html::text(page.first(".errormessage, .alert-danger"));
                    return Err(AppError::http(response.status, (!message.is_empty()).then_some(message)));
                }
                Ok(Attempt::Done(RawPage { url: response.url, body: response.body }))
            }
        })
        .await
    }

    pub async fn page_path(&self, path: &str) -> AppResult<RawPage> {
        self.page(moodle_url(path)).await
    }

    pub async fn ajax(&self, method: &str, args: Value) -> AppResult<Value> {
        let payload = serde_json::to_vec(&json!([{ "index": 0, "methodname": method, "args": args }]))?;
        let http = self.http();
        self.with_session(|sesskey| {
            let http = http.clone();
            let payload = payload.clone();
            async move {
                let mut url = moodle_url("/lib/ajax/service.php");
                url.query_pairs_mut().append_pair("sesskey", &sesskey).append_pair("info", method);
                let response = http.request(url, Method::POST, Some(payload), Some("application/json"), Duration::from_secs(30)).await?;
                let Ok(parsed) = serde_json::from_slice::<Value>(&response.body) else {
                    if html::is_logged_out(&response.url, &response.text()) {
                        return Ok(Attempt::Expired);
                    }
                    return Err(AppError::unexpected(format!("Moodle ({method}) : réponse illisible (HTTP {}).", response.status)));
                };
                let reply = match &parsed {
                    Value::Array(items) => items.first().cloned(),
                    Value::Object(_) => Some(parsed.clone()),
                    _ => None,
                };
                let failed = match reply.as_ref().and_then(|r| r.get("error")) {
                    Some(Value::Bool(flag)) => *flag,
                    Some(Value::String(text)) => !text.is_empty(),
                    _ => false,
                };
                match reply {
                    Some(reply) if !failed => Ok(Attempt::Done(reply.get("data").cloned().unwrap_or(Value::Null))),
                    reply => {
                        let exception = reply.as_ref().and_then(|r| r.get("exception"));
                        let code = jv::string(exception.and_then(|e| e.get("errorcode")))
                            .or_else(|| jv::string(reply.as_ref().and_then(|r| r.get("errorcode"))))
                            .unwrap_or_default();
                        if ["servicerequireslogin", "invalidsesskey", "requireloginerror"].contains(&code.as_str()) {
                            return Ok(Attempt::Expired);
                        }
                        let message = jv::string(exception.and_then(|e| e.get("message")))
                            .or_else(|| jv::string(reply.as_ref().and_then(|r| r.get("error"))))
                            .unwrap_or_else(|| "réponse vide".into());
                        Err(AppError::unexpected(format!("Moodle ({method}) : {message}")))
                    }
                }
            }
        })
        .await
    }

    pub async fn post(&self, path: &str, fields: &[(String, String)]) -> AppResult<RawPage> {
        let response = self
            .http()
            .request(moodle_url(path), Method::POST, Some(form_encode(fields)), Some("application/x-www-form-urlencoded"), Duration::from_secs(60))
            .await?;
        if html::is_logged_out(&response.url, &response.text()) {
            return Err(AppError::unexpected("la session Moodle a expiré pendant l'envoi"));
        }
        if !response.is_ok() {
            return Err(AppError::http(response.status, None));
        }
        Ok(RawPage { url: response.url, body: response.body })
    }

    pub async fn post_json(&self, path: &str, fields: &[(String, String)]) -> AppResult<serde_json::Map<String, Value>> {
        let response = self
            .http()
            .request(moodle_url(path), Method::POST, Some(form_encode(fields)), Some("application/x-www-form-urlencoded"), Duration::from_secs(60))
            .await?;
        json_reply(&response)
    }

    pub async fn post_multipart(&self, path: &str, body: reqwest::Body, length: u64, boundary: &str) -> AppResult<serde_json::Map<String, Value>> {
        let response = self
            .http()
            .upload(moodle_url(path), body, length, &format!("multipart/form-data; boundary={boundary}"), Duration::from_secs(15 * 60))
            .await?;
        json_reply(&response)
    }

    // MARK: Données

    pub async fn courses(&self, force: bool) -> AppResult<Vec<Course>> {
        if force {
            self.forget("courses");
        }
        let data = match self.cached("courses") {
            Some(data) => data,
            None => {
                let data = self
                    .ajax(
                        "core_course_get_enrolled_courses_by_timeline_classification",
                        json!({ "classification": "all", "limit": 0, "offset": 0, "sort": "fullname" }),
                    )
                    .await?;
                self.remember("courses", &data);
                data
            }
        };
        Ok(jv::objects(data.get("courses"))
            .into_iter()
            .filter_map(|course| {
                let id = jv::int(course.get("id"))?;
                let has_progress = jv::boolean(course.get("hasprogress")).unwrap_or(false);
                Some(Course {
                    id,
                    full_name: html::plain(&jv::string(course.get("fullname")).unwrap_or_default()),
                    short_name: html::plain(&jv::string(course.get("shortname")).unwrap_or_default()),
                    category: html::plain(&jv::string(course.get("coursecategory")).unwrap_or_default()),
                    progress: has_progress.then(|| jv::double(course.get("progress")).unwrap_or(0.0) / 100.0),
                    view_url: jv::url(course.get("viewurl")).unwrap_or_else(|| moodle_url(&format!("/course/view.php?id={id}")).to_string()),
                })
            })
            .collect())
    }

    pub async fn course_contents(&self, course_id: i64, force: bool) -> AppResult<Vec<Section>> {
        let key = format!("state:{course_id}");
        if force {
            self.forget(&key);
        }
        let data = match self.cached(&key) {
            Some(data) => data,
            None => {
                let data = self.ajax("core_courseformat_get_state", json!({ "courseid": course_id })).await?;
                self.remember(&key, &data);
                data
            }
        };
        let state: Value = data
            .as_str()
            .and_then(|raw| serde_json::from_str(raw).ok())
            .ok_or_else(|| AppError::unexpected("Plan du cours illisible."))?;
        Ok(sections_from(&state))
    }

    pub async fn deadlines(&self, days: i64, past_days: i64) -> AppResult<Vec<Deadline>> {
        let now = chrono::Utc::now().timestamp();
        let data = self
            .ajax(
                "core_calendar_get_action_events_by_timesort",
                json!({ "timesortfrom": now - past_days * 86_400, "timesortto": now + days * 86_400, "limitnum": 50 }),
            )
            .await?;
        let mut list: Vec<Deadline> = jv::objects(data.get("events"))
            .into_iter()
            .filter_map(|event| {
                let id = jv::int(event.get("id"))?;
                let due = jv::double(event.get("timesort"))?;
                let course = event.get("course");
                let action = event.get("action");
                let name = jv::string(event.get("activityname")).or_else(|| jv::string(event.get("name"))).unwrap_or_else(|| "Échéance".into());
                Some(Deadline {
                    id,
                    name: html::plain(&name),
                    due,
                    module: jv::string(event.get("modulename")).unwrap_or_default(),
                    course_id: jv::int(course.and_then(|c| c.get("id"))).or_else(|| jv::int(event.get("courseid"))),
                    course_name: html::plain(&jv::string(course.and_then(|c| c.get("fullname"))).unwrap_or_default()),
                    url: jv::url(event.get("url")).or_else(|| jv::url(action.and_then(|a| a.get("url")))),
                    action_name: jv::string(action.and_then(|a| a.get("name"))).map(|n| html::plain(&n)),
                })
            })
            .collect();
        list.sort_by(|a, b| a.due.total_cmp(&b.due));
        Ok(list)
    }

    /// Devoirs sans date limite encore à rendre (lecture de chaque page de devoir, en parallèle limité).
    pub async fn undated_assignments(self: &Arc<Self>, force: bool) -> AppResult<Vec<UndatedAssignment>> {
        if force {
            self.forget("undated");
        }
        if let Some(cached) = self.cached("undated") {
            return Ok(serde_json::from_value(cached).unwrap_or_default());
        }
        let courses = self.courses(false).await?;
        let per_course = map_limit(courses, 4, {
            let client = self.clone();
            move |course: Course| {
                let client = client.clone();
                async move {
                    let sections = client.course_contents(course.id, false).await.unwrap_or_default();
                    sections
                        .into_iter()
                        .flat_map(|s| s.modules)
                        .filter(|m| m.module == "assign" && m.is_visible && m.url.is_some())
                        .map(|m| (course.clone(), m))
                        .collect::<Vec<_>>()
                }
            }
        })
        .await;
        let candidates: Vec<(Course, Module)> = per_course.into_iter().flatten().collect();
        let checked = map_limit(candidates, 6, {
            let client = self.clone();
            move |(course, module): (Course, Module)| {
                let client = client.clone();
                async move {
                    let url = module.url.clone()?;
                    let state = client.undated_state(&url).await;
                    if state == UndatedState::DatedOrDone {
                        return None;
                    }
                    Some(UndatedAssignment {
                        name: module.name,
                        course_id: course.id,
                        course_name: course.full_name,
                        url,
                        needs_check: state == UndatedState::Unreadable,
                    })
                }
            }
        })
        .await;
        let result: Vec<UndatedAssignment> = checked.into_iter().flatten().collect();
        self.remember("undated", &serde_json::to_value(&result)?);
        Ok(result)
    }

    async fn undated_state(&self, url: &str) -> UndatedState {
        static PENDING: LazyLock<Regex> =
            LazyLock::new(|| Regex::new(r"(?i)Aucun devoir n.a encore été remis|Brouillon|No submissions have been made").unwrap());
        let Ok(url) = Url::parse(url) else { return UndatedState::Unreadable };
        match self.page(url).await {
            Ok(raw) => {
                let page = raw.parse();
                let dates = html::text(page.first(".activity-dates"));
                let status = html::text(page.first(".submissionstatustable"));
                let dated = dates.contains("À rendre") || dates.contains("Due");
                if !dated && PENDING.is_match(&status) { UndatedState::UndatedPending } else { UndatedState::DatedOrDone }
            }
            Err(_) => UndatedState::Unreadable,
        }
    }

    pub async fn notifications(&self, limit: i64) -> AppResult<Vec<Notification>> {
        let data = self.ajax("message_popup_get_popup_notifications", json!({ "useridto": 0, "limit": limit, "offset": 0 })).await?;
        Ok(jv::objects(data.get("notifications"))
            .into_iter()
            .filter_map(|item| {
                let id = jv::int(item.get("id"))?;
                let body = html::collapse(&jv::string(item.get("fullmessage")).unwrap_or_default());
                let body = if body.chars().count() > 600 { format!("{}…", body.chars().take(600).collect::<String>()) } else { body };
                Some(Notification {
                    id,
                    subject: html::plain(&jv::string(item.get("subject")).unwrap_or_default()),
                    body,
                    date: jv::double(item.get("timecreated")).unwrap_or(0.0),
                    is_read: jv::boolean(item.get("read")).unwrap_or(true),
                    url: jv::url(item.get("contexturl")),
                })
            })
            .collect())
    }

    pub async fn grade_overview(&self) -> AppResult<HashMap<i64, String>> {
        let raw = self.page_path("/grade/report/overview/index.php").await?;
        Ok(parse_grade_overview(&raw.parse()))
    }

    pub async fn course_grades(&self, course_id: i64) -> AppResult<Vec<GradeLine>> {
        let raw = self.page_path(&format!("/grade/report/user/index.php?id={course_id}")).await?;
        Ok(parse_course_grades(&raw.parse()))
    }

    // MARK: Téléchargement

    pub async fn download(&self, link: &str) -> AppResult<DownloadedFile> {
        let mut file = self.raw_download(readable(link)?).await?;
        if file.content_type.contains("html") && !file.url.path().contains("/pluginfile.php") {
            let body = tokio::fs::read(&file.path).await?;
            let _ = tokio::fs::remove_file(&file.path).await;
            static CONTAINER: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"/mod/(folder|assign|forum)/").unwrap());
            let target = {
                let page = Page::new(file.url.clone(), &body);
                let scope = page.main().unwrap_or_else(|| page.root());
                let sel = html::selector("a[href*='/pluginfile.php'], iframe[src*='/pluginfile.php'], object[data*='/pluginfile.php']");
                scope.select(&sel).next().and_then(|e| {
                    let v = e.value();
                    v.attr("href").or_else(|| v.attr("src")).or_else(|| v.attr("data")).map(str::to_string)
                })
            };
            let is_container = CONTAINER.is_match(file.url.path());
            let next = target.filter(|_| !is_container).and_then(|t| file.url.join(&t).ok()).ok_or_else(|| {
                AppError::refused("Cette page n'est pas un fichier : ouvre-la dans Moodle pour choisir le document.")
            })?;
            file = self.raw_download(readable(next.as_str())?).await?;
        }
        let last = file.url.path_segments().and_then(|mut s| s.next_back()).unwrap_or("fichier").to_string();
        let decoded = urlencoding_decode(&last);
        let name = safe_file_name(&decoded);
        let folder = self.temp_dir.join(format!("moodle-{}", uuid::Uuid::new_v4()));
        tokio::fs::create_dir_all(&folder).await?;
        let named = folder.join(&name);
        tokio::fs::rename(&file.path, &named).await?;
        Ok(DownloadedFile { path: named.to_string_lossy().into_owned(), name, byte_size: file.size })
    }

    async fn raw_download(&self, url: Url) -> AppResult<super::http::Download> {
        let http = self.http();
        let dir = self.temp_dir.clone();
        self.with_session(|_| {
            let http = http.clone();
            let url = url.clone();
            let dir = dir.clone();
            async move {
                let file = http.download(url, &dir, MAX_DOWNLOAD_BYTES).await?;
                if file.url.path().starts_with("/login/") || file.url.host_str() == Some(CAS_HOST) {
                    if file.path.as_os_str().len() > 0 {
                        let _ = tokio::fs::remove_file(&file.path).await;
                    }
                    return Ok(Attempt::Expired);
                }
                if !(200..300).contains(&file.status) {
                    let _ = tokio::fs::remove_file(&file.path).await;
                    return Err(AppError::http(file.status, None));
                }
                Ok(Attempt::Done(file))
            }
        })
        .await
    }
}

#[derive(PartialEq, Eq)]
enum UndatedState {
    DatedOrDone,
    UndatedPending,
    Unreadable,
}

fn json_reply(response: &Response) -> AppResult<serde_json::Map<String, Value>> {
    match serde_json::from_slice::<Value>(&response.body) {
        Ok(Value::Object(object)) => Ok(object),
        _ => Err(AppError::unexpected(format!(
            "Réponse inattendue de Moodle (HTTP {}). Le rendu en ligne n'a pas été modifié.",
            response.status
        ))),
    }
}

pub fn sections_from(state: &Value) -> Vec<Section> {
    let mut modules: HashMap<String, Module> = HashMap::new();
    for cm in jv::objects(state.get("cm")) {
        let Some(id) = jv::string(cm.get("id")) else { continue };
        modules.insert(
            id.clone(),
            Module {
                id,
                name: html::plain(&jv::string(cm.get("name")).unwrap_or_default()),
                module: jv::string(cm.get("module")).unwrap_or_default(),
                url: jv::url(cm.get("url")),
                is_visible: jv::boolean(cm.get("uservisible")).unwrap_or(true),
                is_completed: jv::boolean(cm.get("isoverallcomplete")).unwrap_or(false),
            },
        );
    }
    let built: Vec<(Option<String>, Section)> = jv::objects(state.get("section"))
        .into_iter()
        .filter_map(|section| {
            let id = jv::string(section.get("id"))?;
            let parent = jv::string(section.get("parentsectionid")).filter(|p| !p.is_empty());
            let list = section
                .get("cmlist")
                .and_then(Value::as_array)
                .map(|items| {
                    items
                        .iter()
                        .filter_map(|v| jv::string(Some(v)))
                        .filter_map(|id| modules.get(&id).cloned())
                        .filter(|m| m.module != "subsection")
                        .collect()
                })
                .unwrap_or_default();
            Some((
                parent.clone(),
                Section {
                    id,
                    title: html::plain(&jv::string(section.get("title")).unwrap_or_default()),
                    is_visible: jv::boolean(section.get("visible")).unwrap_or(true),
                    is_subsection: parent.is_some(),
                    url: jv::url(section.get("sectionurl")),
                    modules: list,
                },
            ))
        })
        .collect();
    let mut ordered: Vec<Section> = Vec::new();
    for (parent, section) in &built {
        if parent.is_some() {
            continue;
        }
        ordered.push(section.clone());
        for (child_parent, child) in &built {
            if child_parent.as_deref() == Some(section.id.as_str()) {
                ordered.push(child.clone());
            }
        }
    }
    let placed: std::collections::HashSet<String> = ordered.iter().map(|s| s.id.clone()).collect();
    ordered.extend(built.into_iter().map(|(_, s)| s).filter(|s| !placed.contains(&s.id)));
    ordered
}

pub fn parse_grade_overview(page: &Page) -> HashMap<i64, String> {
    let mut grades = HashMap::new();
    for row in page.all("table#overview-grade tbody tr") {
        let Some(name_cell) = row.select(&html::selector(".c0")).next() else { continue };
        let Some(href) = name_cell.select(&html::selector("a[href]")).next().and_then(|a| a.value().attr("href")) else { continue };
        let Some(id) = Url::parse(ORIGIN)
            .ok()
            .and_then(|base| base.join(href).ok())
            .and_then(|u| u.query_pairs().find(|(k, _)| k == "id").and_then(|(_, v)| v.parse::<i64>().ok()))
        else {
            continue;
        };
        let grade = html::text(row.select(&html::selector(".c1")).next());
        grades.insert(id, if grade.is_empty() { "-".into() } else { grade });
    }
    grades
}

pub fn parse_course_grades(page: &Page) -> Vec<GradeLine> {
    fn cell<'a>(row: scraper::ElementRef<'a>, class: &str) -> Option<scraper::ElementRef<'a>> {
        html::children_elements(row).find(|c| c.value().name() == "td" && html::has_class(c, class))
    }
    page.all("table.user-grade tbody tr")
        .into_iter()
        .filter(|row| cell(*row, "column-grade").is_some())
        .enumerate()
        .filter_map(|(index, row)| {
            let header = html::text(row.select(&html::selector(".column-itemname .gradeitemheader")).next());
            let name = if header.is_empty() { html::text(row.select(&html::selector(".column-itemname")).next()) } else { header };
            if name.is_empty() {
                return None;
            }
            let grade = html::text(cell(row, "column-grade"));
            let range = html::text(cell(row, "column-range"));
            let feedback = html::text(cell(row, "column-feedback"));
            Some(GradeLine {
                index,
                name,
                grade: if grade.is_empty() { "-".into() } else { grade },
                range: (!range.is_empty()).then_some(range),
                feedback: (!feedback.is_empty()).then_some(feedback),
            })
        })
        .collect()
}

/// Garde-fou : seules les pages de lecture du Moodle URCA sont suivies.
pub fn readable(link: &str) -> AppResult<Url> {
    static QUIZ: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^/mod/quiz/(startattempt|attempt|processattempt|summary)\.php").unwrap());
    static SLASHES: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"/{2,}").unwrap());
    let url = Url::parse(link).map_err(|_| AppError::refused("Adresse invalide."))?;
    if url.scheme() != "https" || url.host_str() != Some(MOODLE_HOST) {
        return Err(AppError::refused(format!("Seules les adresses https://{MOODLE_HOST} sont acceptées.")));
    }
    let path = SLASHES.replace_all(&urlencoding_decode(url.path()), "/").into_owned();
    if url.query_pairs().any(|(k, _)| k == "sesskey") {
        return Err(AppError::refused("Lien refusé : il déclenche une action."));
    }
    if path.starts_with("/login/") {
        return Err(AppError::refused("Lien refusé : page de connexion."));
    }
    if QUIZ.is_match(&path) {
        return Err(AppError::refused("Lien refusé : les tentatives de test se font dans le navigateur."));
    }
    Ok(url)
}

pub fn urlencoding_decode(text: &str) -> String {
    url::form_urlencoded::parse(format!("x={}", text.replace('+', "%2B")).as_bytes())
        .next()
        .map(|(_, v)| v.into_owned())
        .unwrap_or_else(|| text.to_string())
}

pub fn safe_file_name(name: &str) -> String {
    let mut clean: String = name.chars().map(|c| if "<>:\"/\\|?*".contains(c) || c.is_control() { '_' } else { c }).collect();
    while clean.starts_with('.') {
        clean.remove(0);
    }
    while clean.ends_with('.') || clean.ends_with(' ') {
        clean.pop();
    }
    let count = clean.chars().count();
    if count > 150 {
        clean = clean.chars().skip(count - 150).collect();
    }
    let clean = clean.trim().to_string();
    if clean.is_empty() { "fichier".into() } else { clean }
}

/// Exécute `run` sur chaque élément avec au plus `limit` tâches en parallèle, en conservant l'ordre.
pub async fn map_limit<T, R, F, Fut>(items: Vec<T>, limit: usize, run: F) -> Vec<R>
where
    T: Send + 'static,
    R: Send + 'static,
    F: Fn(T) -> Fut + Send + Sync + 'static,
    Fut: Future<Output = R> + Send + 'static,
{
    use futures_util::stream::{self, StreamExt};
    stream::iter(items.into_iter().map(run)).buffered(limit.max(1)).collect().await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_grade_tables() {
        let overview = r#"<html><body><table id="overview-grade"><tbody>
            <tr><td class="cell c0"><a href="https://cours.univ-reims.fr/grade/report/user/index.php?id=42">Prog</a></td><td class="cell c1">15,50</td></tr>
            <tr><td class="cell c0"><a href="/course/user.php?id=7&amp;user=1">Algo</a></td><td class="cell c1"></td></tr>
        </tbody></table></body></html>"#;
        let page = Page::new(Url::parse(ORIGIN).unwrap(), overview.as_bytes());
        let grades = parse_grade_overview(&page);
        assert_eq!(grades.get(&42).map(String::as_str), Some("15,50"));
        assert_eq!(grades.get(&7).map(String::as_str), Some("-"));

        let user = r#"<html><body><table class="generaltable user-grade"><tbody>
            <tr><th class="column-itemname"><a class="gradeitemheader">TP1 <span class="sr-only">lien</span></a></th>
                <td class="column-grade">14,00</td><td class="column-range">0–20</td><td class="column-feedback">Bien</td></tr>
            <tr><td class="column-itemname">Total</td></tr>
        </tbody></table></body></html>"#;
        let page = Page::new(Url::parse(ORIGIN).unwrap(), user.as_bytes());
        let lines = parse_course_grades(&page);
        assert_eq!(lines.len(), 1);
        assert_eq!(lines[0].name, "TP1");
        assert_eq!(lines[0].range.as_deref(), Some("0–20"));
        assert_eq!(lines[0].feedback.as_deref(), Some("Bien"));
    }

    #[test]
    fn orders_subsections_after_parent() {
        let state = json!({
            "cm": [{ "id": "1", "name": "Cours &amp; TD", "module": "resource", "url": "/mod/resource/view.php?id=1" },
                   { "id": "2", "name": "Sous", "module": "subsection" }],
            "section": [{ "id": "10", "title": "Général", "cmlist": ["1", "2"] },
                        { "id": "11", "title": "Autre", "cmlist": [] },
                        { "id": "12", "title": "Enfant", "parentsectionid": "10", "cmlist": [] }]
        });
        let sections = sections_from(&state);
        let ids: Vec<_> = sections.iter().map(|s| s.id.as_str()).collect();
        assert_eq!(ids, ["10", "12", "11"]);
        assert_eq!(sections[0].modules.len(), 1);
        assert_eq!(sections[0].modules[0].name, "Cours & TD");
        assert!(sections[1].is_subsection);
    }

    #[test]
    fn guards_links() {
        assert!(readable("https://cours.univ-reims.fr/mod/resource/view.php?id=3").is_ok());
        assert!(readable("https://example.com/x").is_err());
        assert!(readable("https://cours.univ-reims.fr/login/logout.php").is_err());
        assert!(readable("https://cours.univ-reims.fr/course/view.php?id=1&sesskey=abc").is_err());
        assert!(readable("https://cours.univ-reims.fr//mod/quiz/attempt.php?id=1").is_err());
        assert_eq!(safe_file_name("..a/b:c.pdf. "), "a_b_c.pdf");
    }

    #[test]
    fn extracts_json_after_marker() {
        let html = r#"<script>M.form_filemanager.init(Y, {"itemid":5,"name":"a}b\"c","list":[]});</script>"#;
        let value = html::json_object_after("form_filemanager.init(Y, {", html).unwrap();
        assert_eq!(value["itemid"], 5);
        assert_eq!(value["name"], "a}b\"c");
    }
}
