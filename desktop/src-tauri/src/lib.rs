//! Dashboard CHPS — version Windows / Linux (Tauri). Le back-end Rust gère le réseau (Moodle, Google, iCal),
//! le trousseau, le disque et la surveillance du Vault ; l'interface est en Svelte.

mod error;
mod files;
mod google;
mod ics;
mod moodle;
mod secrets;
mod store;
mod vault;

use std::path::PathBuf;
use std::sync::Arc;

use serde::Serialize;
use serde_json::Value;
use tauri::{AppHandle, Manager, State};
use tauri_plugin_opener::OpenerExt;

use error::{AppError, AppResult};
use moodle::client::MoodleClient;
use moodle::submission::{Mode, Plans};

const MOODLE_ACCOUNT: &str = "moodle.cas";

struct AppState {
    store: store::Store,
    moodle: Arc<MoodleClient>,
    plans: Plans,
    vault: vault::Vault,
    google: google::Google,
}

type S<'a> = State<'a, AppState>;

// MARK: Données

#[tauri::command]
fn data_load(state: S) -> AppResult<Option<String>> {
    state.store.load()
}

#[tauri::command]
fn log_write(state: S, level: String, message: String) -> AppResult<()> {
    state.store.log(&level, &message)
}

#[tauri::command]
fn data_save(state: S, json: String) -> AppResult<()> {
    state.store.save(&json)
}

// MARK: Fichiers

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ImportedEntry {
    name: String,
    relative_path: String,
    byte_size: u64,
    is_pdf: bool,
}

fn storage_root(state: &AppState, storage: &str) -> AppResult<PathBuf> {
    match storage {
        "vault" => state.vault.root().ok_or_else(|| AppError::other("Aucun Vault connecté.")),
        _ => Ok(state.store.files_root()),
    }
}

#[tauri::command]
fn files_import(state: S, sources: Vec<String>, storage: String, folder: String, keep_source: bool) -> AppResult<Vec<Result<ImportedEntry, String>>> {
    let root = storage_root(&state, &storage)?;
    let directory = vault::resolve(&root, &folder)?;
    Ok(sources
        .into_iter()
        .map(|source| {
            let path = PathBuf::from(&source);
            let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or(source.clone());
            if !files::is_accepted(&path) {
                return Err(format!("{name} : format non pris en charge (PDF et images uniquement)"));
            }
            files::copy_into(&path, &directory, keep_source)
                .map(|entry| ImportedEntry {
                    relative_path: format!("{}/{}", folder.trim_end_matches('/'), entry.name),
                    name: entry.name,
                    byte_size: entry.byte_size,
                    is_pdf: entry.is_pdf,
                })
                .map_err(|e| format!("{name} : {e}"))
        })
        .collect())
}

#[tauri::command]
fn files_list(state: S, storage: String, folder: String) -> AppResult<Vec<files::Entry>> {
    let root = storage_root(&state, &storage)?;
    Ok(files::list_accepted(&vault::resolve(&root, &folder)?))
}

#[tauri::command]
fn files_path(state: S, storage: String, relative: String) -> AppResult<String> {
    let root = storage_root(&state, &storage)?;
    Ok(vault::resolve(&root, &relative)?.to_string_lossy().into_owned())
}

#[tauri::command]
fn files_exists(state: S, storage: String, relative: String) -> bool {
    storage_root(&state, &storage).and_then(|root| vault::resolve(&root, &relative)).map(|p| p.exists()).unwrap_or(false)
}

#[tauri::command]
fn files_trash(state: S, storage: String, relative: String) -> AppResult<()> {
    let root = storage_root(&state, &storage)?;
    files::move_to_trash(&vault::resolve(&root, &relative)?)
}

#[tauri::command]
fn files_reveal(app: AppHandle, state: S, storage: String, relative: String) -> AppResult<()> {
    let root = storage_root(&state, &storage)?;
    let path = vault::resolve(&root, &relative)?;
    app.opener().reveal_item_in_dir(path).map_err(|e| AppError::other(e.to_string()))
}

#[tauri::command]
fn files_open(app: AppHandle, state: S, storage: String, relative: String) -> AppResult<()> {
    let root = storage_root(&state, &storage)?;
    let path = vault::resolve(&root, &relative)?;
    app.opener().open_path(path.to_string_lossy(), None::<&str>).map_err(|e| AppError::other(e.to_string()))
}

/// Fichier Moodle non importable (archive, code…) : rangé dans Téléchargements/URCA/<UE>.
#[tauri::command]
fn files_to_downloads(app: AppHandle, source: String, folder: String) -> AppResult<String> {
    let downloads = app.path().download_dir().map_err(|e| AppError::other(e.to_string()))?;
    let directory = vault::resolve(&downloads.join("URCA"), &folder)?;
    let entry = files::copy_into(&PathBuf::from(source), &directory, false)?;
    let path = directory.join(entry.name);
    let _ = app.opener().reveal_item_in_dir(&path);
    Ok(path.to_string_lossy().into_owned())
}

#[tauri::command]
fn open_path(app: AppHandle, path: String) -> AppResult<()> {
    app.opener().open_path(path, None::<&str>).map_err(|e| AppError::other(e.to_string()))
}

// MARK: Vault

fn allow_assets(app: &AppHandle, path: &std::path::Path) {
    let _ = app.asset_protocol_scope().allow_directory(path, true);
}

#[tauri::command]
fn vault_open(app: AppHandle, state: S, path: String) -> AppResult<vault::Snapshot> {
    let root = PathBuf::from(path);
    allow_assets(&app, &root);
    state.vault.open(&app, root)
}

#[tauri::command]
fn vault_close(state: S) {
    state.vault.close();
}

#[tauri::command]
fn vault_index(state: S) -> vault::Snapshot {
    state.vault.index()
}

#[tauri::command]
fn vault_read(state: S, relative: String) -> AppResult<String> {
    state.vault.read(&relative)
}

#[tauri::command]
fn vault_write(state: S, relative: String, text: String) -> AppResult<()> {
    state.vault.write(&relative, &text)
}

#[tauri::command]
fn vault_exists(state: S, relative: String) -> bool {
    state.vault.path(&relative).map(|p| p.exists()).unwrap_or(false)
}

// MARK: Emploi du temps & Google

#[tauri::command]
async fn ics_fetch(url: String) -> AppResult<Vec<ics::IcsEvent>> {
    ics::fetch(&url).await
}

#[tauri::command]
fn google_status(state: S) -> AppResult<google::Status> {
    state.google.status()
}

#[tauri::command]
async fn google_sign_in(app: AppHandle, state: S<'_>, client_id: String, client_secret: String) -> AppResult<()> {
    let open = |url: &str| app.opener().open_url(url, None::<&str>).map_err(|e| AppError::other(e.to_string()));
    state.google.sign_in(open, &client_id, &client_secret).await
}

#[tauri::command]
async fn google_sign_out(state: S<'_>) -> AppResult<()> {
    state.google.sign_out().await
}

#[tauri::command]
async fn google_api(state: S<'_>, method: String, path: String, query: Vec<(String, String)>, body: Option<Value>) -> AppResult<Value> {
    state.google.api(&method, &path, query, body).await
}

// MARK: Moodle

#[tauri::command]
fn moodle_restore(state: S) -> AppResult<Option<String>> {
    let saved: Option<moodle::Credentials> = secrets::get(MOODLE_ACCOUNT)?.and_then(|raw| serde_json::from_str(&raw).ok());
    let username = saved.as_ref().map(|c| c.username.clone());
    state.moodle.use_credentials(saved);
    Ok(username)
}

/// Vérifie les identifiants auprès du CAS, puis les enregistre dans le trousseau.
#[tauri::command]
async fn moodle_connect(state: S<'_>, username: String, password: String) -> AppResult<()> {
    let credentials = moodle::Credentials { username: username.trim().to_string(), password };
    state.moodle.use_credentials(Some(credentials.clone()));
    if let Err(error) = state.moodle.check().await {
        state.moodle.use_credentials(None);
        return Err(error);
    }
    secrets::set(MOODLE_ACCOUNT, &serde_json::to_string(&credentials)?)
}

#[tauri::command]
fn moodle_disconnect(state: S) -> AppResult<()> {
    state.moodle.use_credentials(None);
    secrets::delete(MOODLE_ACCOUNT)
}

#[tauri::command]
fn moodle_clear_cache(state: S) {
    state.moodle.clear_cache();
}

#[tauri::command]
async fn moodle_courses(state: S<'_>, force: bool) -> AppResult<Vec<moodle::Course>> {
    state.moodle.courses(force).await
}

#[tauri::command]
async fn moodle_contents(state: S<'_>, course_id: i64, force: bool) -> AppResult<Vec<moodle::Section>> {
    state.moodle.course_contents(course_id, force).await
}

#[tauri::command]
async fn moodle_deadlines(state: S<'_>) -> AppResult<Vec<moodle::Deadline>> {
    state.moodle.deadlines(60, 14).await
}

#[tauri::command]
async fn moodle_undated(state: S<'_>, force: bool) -> AppResult<Vec<moodle::UndatedAssignment>> {
    state.moodle.undated_assignments(force).await
}

#[tauri::command]
async fn moodle_notifications(state: S<'_>) -> AppResult<Vec<moodle::Notification>> {
    state.moodle.notifications(20).await
}

#[tauri::command]
async fn moodle_grade_overview(state: S<'_>) -> AppResult<std::collections::HashMap<i64, String>> {
    state.moodle.grade_overview().await
}

#[tauri::command]
async fn moodle_course_grades(state: S<'_>, course_id: i64) -> AppResult<Vec<moodle::GradeLine>> {
    state.moodle.course_grades(course_id).await
}

#[tauri::command]
async fn moodle_download(state: S<'_>, link: String) -> AppResult<moodle::DownloadedFile> {
    state.moodle.download(&link).await
}

#[tauri::command]
async fn moodle_prepare(state: S<'_>, link: String, paths: Vec<String>, mode: Mode) -> AppResult<moodle::submission::Plan> {
    state.moodle.prepare_submission(&state.plans, &link, paths, mode).await
}

#[tauri::command]
async fn moodle_submit(state: S<'_>, plan_id: String, accept_statement: bool) -> AppResult<moodle::submission::SubmissionResult> {
    state.moodle.submit(&state.plans, &plan_id, accept_statement).await
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            let data_dir = app.path().app_data_dir()?;
            let temp_dir = std::env::temp_dir().join("dashboard-chps");
            let state = AppState {
                store: store::Store::new(data_dir),
                moodle: Arc::new(MoodleClient::new(temp_dir)),
                plans: Plans::new(),
                vault: vault::Vault::default(),
                google: google::Google::new(),
            };
            let files_root = state.store.files_root();
            let _ = std::fs::create_dir_all(&files_root);
            allow_assets(app.handle(), &files_root);
            app.manage(state);
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            data_load,
            data_save,
            log_write,
            files_import,
            files_list,
            files_path,
            files_exists,
            files_trash,
            files_reveal,
            files_open,
            files_to_downloads,
            open_path,
            vault_open,
            vault_close,
            vault_index,
            vault_read,
            vault_write,
            vault_exists,
            ics_fetch,
            google_status,
            google_sign_in,
            google_sign_out,
            google_api,
            moodle_restore,
            moodle_connect,
            moodle_disconnect,
            moodle_clear_cache,
            moodle_courses,
            moodle_contents,
            moodle_deadlines,
            moodle_undated,
            moodle_notifications,
            moodle_grade_overview,
            moodle_course_grades,
            moodle_download,
            moodle_prepare,
            moodle_submit,
        ])
        .run(tauri::generate_context!())
        .expect("erreur au lancement de Dashboard CHPS");
}
