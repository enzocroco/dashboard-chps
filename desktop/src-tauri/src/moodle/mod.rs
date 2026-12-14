//! Moodle URCA (cours.univ-reims.fr) via le CAS : portage Rust de la version macOS,
//! elle-même issue du serveur MCP https://github.com/Lappom/urca-moodle-mcp.

pub mod client;
pub mod html;
pub mod http;
pub mod submission;

use serde::{Deserialize, Serialize};

pub const MOODLE_HOST: &str = "cours.univ-reims.fr";
pub const CAS_HOST: &str = "cas.univ-reims.fr";
pub const ORIGIN: &str = "https://cours.univ-reims.fr";
pub const LOGIN_URL: &str = "https://cours.univ-reims.fr/login/index.php?authCAS=CAS";
pub const ALLOWED_HOSTS: [&str; 2] = [MOODLE_HOST, CAS_HOST];

#[derive(Clone, Serialize, Deserialize)]
pub struct Credentials {
    pub username: String,
    pub password: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Course {
    pub id: i64,
    pub full_name: String,
    pub short_name: String,
    pub category: String,
    pub progress: Option<f64>,
    pub view_url: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Deadline {
    pub id: i64,
    pub name: String,
    /// Secondes depuis 1970.
    pub due: f64,
    pub module: String,
    pub course_id: Option<i64>,
    pub course_name: String,
    pub url: Option<String>,
    pub action_name: Option<String>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UndatedAssignment {
    pub name: String,
    pub course_id: i64,
    pub course_name: String,
    pub url: String,
    pub needs_check: bool,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Module {
    pub id: String,
    pub name: String,
    pub module: String,
    pub url: Option<String>,
    pub is_visible: bool,
    pub is_completed: bool,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Section {
    pub id: String,
    pub title: String,
    pub is_visible: bool,
    pub is_subsection: bool,
    pub url: Option<String>,
    pub modules: Vec<Module>,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Notification {
    pub id: i64,
    pub subject: String,
    pub body: String,
    pub date: f64,
    pub is_read: bool,
    pub url: Option<String>,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GradeLine {
    pub index: usize,
    pub name: String,
    pub grade: String,
    pub range: Option<String>,
    pub feedback: Option<String>,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadedFile {
    pub path: String,
    pub name: String,
    pub byte_size: u64,
}
