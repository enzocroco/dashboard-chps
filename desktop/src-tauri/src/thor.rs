//! THoR (thor.univ-reims.fr) : notes provisoires de l'UFR SEN, accessibles uniquement depuis le réseau URCA (eduVPN).
//! Portage de `Services/Thor/*.swift`. Lecture seule ; les notes sont gardées sur le disque (consultables sans VPN).

use std::path::{Path, PathBuf};
use std::sync::LazyLock;
use std::time::Duration;

use regex::Regex;
use reqwest::Method;
use serde::{Deserialize, Serialize};
use url::Url;

use crate::error::{AppError, AppResult};
use crate::mail::{first_match, matches, plain};
use crate::moodle::http::MoodleHttp;
use crate::moodle::{Credentials, CAS_HOST};

pub const HOST: &str = "thor.univ-reims.fr";
const BASE: &str = "https://thor.univ-reims.fr/";
const LOGIN: &str = "https://thor.univ-reims.fr/login.php";
const GRADES: &str = "https://thor.univ-reims.fr/mesinfos/notes.php";
static ALLOWED_HOSTS: [&str; 2] = [HOST, CAS_HOST];
static PROBE_HOSTS: [&str; 1] = [HOST];

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    /// Secondes depuis 1970.
    pub fetched_at: f64,
    pub semesters: Vec<Semester>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Semester {
    /// « Semestre 7 (CHPS S7) ».
    pub name: String,
    pub units: Vec<Unit>,
    /// « Total semestre » (points et moyenne sur 20).
    pub total: Option<Total>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Unit {
    /// Code THoR (ex. « CHPS0701 »).
    pub code: String,
    pub title: String,
    pub ects: Option<i64>,
    pub points: Option<i64>,
    /// Intitulés des colonnes (« Session 1 », « Session 2 »).
    pub sessions: Vec<String>,
    pub exams: Vec<Exam>,
    /// Total par session (fourchette tant que toutes les notes ne sont pas saisies).
    pub totals: Vec<Total>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Exam {
    pub name: String,
    /// Un résultat par session ; `None` si l'épreuve n'existe pas dans cette session.
    pub results: Vec<Option<ExamResult>>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct ExamResult {
    /// Note sur 20, `None` tant qu'elle n'est pas saisie (« - »).
    pub grade: Option<f64>,
    pub text: String,
    /// Pondération en pourcentage.
    pub weight: Option<f64>,
}

/// Total d'une UE (« 12/30 - 8/20 ») ou du semestre (« 120/300 (8/20) »).
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Total {
    pub text: String,
    pub points: Option<f64>,
    pub max_points: Option<f64>,
    /// Moyenne sur 20.
    pub grade: Option<f64>,
    /// Remarque (« Pas toutes les notes ») : moyenne encore partielle.
    pub note: Option<String>,
}

// MARK: Client

/// THoR répond-il ? Sans VPN ni réseau URCA, le nom ne se résout même pas : l'échec est immédiat.
pub async fn is_reachable() -> bool {
    // Session neuve à chaque essai : pas de connexion ni de résolution DNS gardées d'avant le VPN.
    let probe = MoodleHttp::with_hosts(&PROBE_HOSTS);
    match probe.request(Url::parse(BASE).unwrap(), Method::GET, None, None, Duration::from_secs(5)).await {
        Ok(response) => response.url.host_str() == Some(HOST) && response.status < 500,
        Err(_) => false,
    }
}

pub async fn fetch(credentials: &Credentials) -> AppResult<Snapshot> {
    let http = MoodleHttp::with_hosts(&ALLOWED_HOSTS);
    let response = http.request(Url::parse(LOGIN).unwrap(), Method::GET, None, None, Duration::from_secs(30)).await?;
    let response = crate::cas::complete(response, &http, credentials).await?;
    if response.url.host_str() != Some(HOST) {
        return Err(AppError::unexpected("THoR n'a pas ouvert de session après la connexion CAS."));
    }
    let page = http.request(Url::parse(GRADES).unwrap(), Method::GET, None, None, Duration::from_secs(30)).await?;
    if page.url.host_str() != Some(HOST) || !page.url.path().ends_with("notes.php") || page.status != 200 {
        return Err(AppError::unexpected(format!("La page « Mes notes » de THoR est inaccessible (HTTP {}).", page.status)));
    }
    let semesters = semesters(&page.text());
    http.clear_cookies();
    if semesters.is_empty() {
        return Err(AppError::unexpected("Aucune note lisible sur THoR : la page a peut-être changé."));
    }
    Ok(Snapshot { fetched_at: chrono::Utc::now().timestamp_millis() as f64 / 1000.0, semesters })
}

// MARK: Cache

pub fn cache_path(dir: &Path) -> PathBuf {
    dir.join("thor-notes.json")
}

pub fn load(dir: &Path) -> Option<Snapshot> {
    serde_json::from_slice(&std::fs::read(cache_path(dir)).ok()?).ok()
}

pub fn save(dir: &Path, snapshot: &Snapshot) -> AppResult<()> {
    crate::store::write_atomic(&cache_path(dir), &serde_json::to_vec(snapshot)?)?;
    Ok(())
}

// MARK: eduVPN

/// Emplacement du client eduVPN, s'il est installé.
pub fn eduvpn_path() -> Option<PathBuf> {
    #[cfg(target_os = "windows")]
    {
        let mut candidates = Vec::new();
        for var in ["ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"] {
            if let Ok(base) = std::env::var(var) {
                let base = PathBuf::from(base);
                for dir in [base.join("eduVPN").join("Core"), base.join("eduVPN"), base.join("Programs").join("eduVPN")] {
                    candidates.push(dir.join("eduVPN.Client.exe"));
                    candidates.push(dir.join("eduVPN.exe"));
                }
            }
        }
        candidates.into_iter().find(|p| p.exists())
    }
    #[cfg(target_os = "linux")]
    {
        let path = std::env::var_os("PATH")?;
        std::env::split_paths(&path).map(|dir| dir.join("eduvpn-gui")).find(|p| p.exists())
    }
    #[cfg(target_os = "macos")]
    {
        let app = PathBuf::from("/Applications/eduVPN.app");
        app.exists().then_some(app)
    }
}

/// Ouvre eduVPN au premier plan (l'utilisateur y clique sur « Connecter »).
pub fn open_eduvpn() -> AppResult<()> {
    let path = eduvpn_path().ok_or_else(|| AppError::other("eduVPN n'est pas installé."))?;
    #[cfg(target_os = "macos")]
    let result = std::process::Command::new("open").arg(&path).spawn();
    #[cfg(not(target_os = "macos"))]
    let result = std::process::Command::new(&path).spawn();
    result.map(|_| ()).map_err(|e| AppError::other(format!("Impossible d'ouvrir eduVPN : {e}")))
}

// MARK: Lecture de `mesinfos/notes.php` (THoR, Bootstrap 5)
//
// Structure : un onglet par semestre (`#tab_N` → `#contenu_N`), puis une table où chaque UE commence par
// un `<thead>` contenant le lien `fiche.php?EC=CODE`, la ligne des sessions, une ligne par épreuve
// (note et pourcentage pour chaque session) et une ligne « Total ».

pub fn semesters(html: &str) -> Vec<Semester> {
    let names: Vec<(String, String)> =
        matches(r#"id="tab_(\d+)"[^>]*>([\s\S]*?)</a>"#, html).into_iter().map(|g| (g[0].clone(), plain(&g[1]))).collect();
    if names.is_empty() {
        let units = units(html);
        return if units.is_empty() { Vec::new() } else { vec![Semester { name: "Notes".into(), units, total: None }] };
    }
    names
        .into_iter()
        .filter_map(|(index, name)| {
            let marker = format!("id=\"contenu_{index}\"");
            let start = html.find(&marker)? + marker.len();
            let rest = &html[start..];
            let pane = &rest[..rest.find("id=\"contenu_").unwrap_or(rest.len())];
            let total = first_match(r#"<th[^>]*>\s*Total semestre[\s\S]*?</th>\s*(<td[\s\S]*?</td>)"#, pane).map(|c| total(&c));
            Some(Semester { name, units: units(pane), total })
        })
        .collect()
}

struct Header {
    code: String,
    title: String,
    ects: Option<i64>,
    points: Option<i64>,
}

pub fn units(pane: &str) -> Vec<Unit> {
    let mut units = Vec::new();
    let mut header: Option<Header> = None;
    let mut rows: Vec<String> = Vec::new();
    for block in pane.split("<thead>").skip(1) {
        if let Some(link) = first_match(r#"(<a[^>]*fiche\.php\?EC=[\s\S]*?</a>)"#, block) {
            if let Some(previous) = header.take() {
                units.push(unit(previous, &rows));
            }
            let label = plain(&link);
            let parts: Vec<&str> = label.split(" - ").collect();
            let code = first_match(r#"EC=([A-Za-z0-9_-]+)"#, &link).unwrap_or_else(|| parts.first().unwrap_or(&label.as_str()).to_string());
            let title = if parts.len() > 1 { parts[1..].join(" - ") } else { label.clone() };
            let cells: Vec<String> = matches(r#"<td[^>]*>([\s\S]*?)</td>"#, block).into_iter().map(|g| plain(&g[0])).collect();
            header = Some(Header {
                code,
                title,
                ects: cells.iter().find(|c| c.contains("ECTS")).and_then(|c| integer(c)),
                points: cells.iter().find(|c| c.contains("pts")).and_then(|c| integer(c)),
            });
            rows.clear();
        }
        rows.extend(matches(r#"(<tr[^>]*>[\s\S]*?</tr>)"#, block).into_iter().map(|g| g[0].clone()));
    }
    if let Some(last) = header {
        units.push(unit(last, &rows));
    }
    units
}

fn unit(header: Header, rows: &[String]) -> Unit {
    let mut sessions: Vec<String> = Vec::new();
    let mut exams = Vec::new();
    let mut totals = Vec::new();
    for row in rows {
        let Some(label) = first_match(r#"<th[^>]*>([\s\S]*?)</th>"#, row).map(|l| plain(&l)) else { continue };
        if row.contains("fiche.php?EC=") {
            continue;
        }
        let lower = label.to_lowercase();
        if lower.starts_with("epreuve") || lower.starts_with("épreuve") {
            sessions = matches(r#"<th[^>]*>([\s\S]*?)</th>"#, row).into_iter().skip(1).map(|g| plain(&g[0])).collect();
            continue;
        }
        let cells: Vec<String> = matches(r#"<td[^>]*>([\s\S]*?)</td>"#, row).into_iter().map(|g| g[0].clone()).collect();
        if lower == "total" {
            totals = cells.iter().map(|c| total(c)).collect();
            continue;
        }
        if lower.starts_with("total") {
            continue;
        }
        let results = cells
            .chunks(2)
            .map(|pair| {
                let grade_text = plain(&pair[0]);
                let weight_text = pair.get(1).map(|w| plain(w)).unwrap_or_default();
                if grade_text.is_empty() && weight_text.is_empty() {
                    None
                } else {
                    Some(ExamResult { grade: grade(&grade_text), text: grade_text, weight: number(&weight_text.replace('%', "")) })
                }
            })
            .collect();
        exams.push(Exam { name: label, results });
    }
    Unit {
        code: header.code,
        title: header.title,
        ects: header.ects,
        points: header.points,
        sessions: if sessions.is_empty() { vec!["Session 1".into(), "Session 2".into()] } else { sessions },
        exams,
        totals,
    }
}

fn total(cell: &str) -> Total {
    static BR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<br\s*/?>").unwrap());
    let lines: Vec<String> = BR.replace_all(cell, "\n").split('\n').map(plain).filter(|l| !l.is_empty()).collect();
    let main = lines.first().cloned().unwrap_or_default();
    let pairs: Vec<(f64, f64)> = matches(r#"(\d+(?:[.,]\d+)?)\s*/\s*(\d+)"#, &main)
        .into_iter()
        .filter_map(|p| Some((number(&p[0])?, number(&p[1])?)))
        .collect();
    let on_twenty = pairs.iter().rev().find(|(_, max)| *max == 20.0).copied();
    let points = pairs.iter().find(|(_, max)| *max != 20.0).copied().or(if pairs.len() > 1 { pairs.first().copied() } else { None });
    Total {
        text: main,
        points: points.map(|p| p.0),
        max_points: points.map(|p| p.1),
        grade: on_twenty.map(|p| p.0),
        note: if lines.len() > 1 { Some(lines[1..].join(" ")) } else { None },
    }
}

/// « 14,5 », « 14.50 », « 14,5/20 » → 14.5 ; « - », « ABI », vide → None.
pub fn grade(text: &str) -> Option<f64> {
    let head = text.split('/').next().unwrap_or(text);
    number(head).filter(|v| (0.0..=20.0).contains(v))
}

pub fn number(text: &str) -> Option<f64> {
    text.trim().replace(',', ".").parse().ok()
}

fn integer(text: &str) -> Option<i64> {
    first_match(r"(\d+)", text).and_then(|d| d.parse().ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAGE: &str = r##"
    <ul><li><a id="tab_1" href="#">Semestre 7 (CHPS S7)</a></li></ul>
    <div id="contenu_1"><table>
      <thead><tr><th colspan="2"><a href="fiche.php?EC=CHPS0701">CHPS0701 - Programmation parallèle</a></th><td>6 ECTS</td><td>60 pts</td></tr></thead>
      <thead><tr><th>Epreuve</th><th>Session 1</th><th>Session 2</th></tr></thead>
      <tbody>
        <tr><th>CC</th><td>14,5</td><td>40%</td><td></td><td></td></tr>
        <tr><th>Examen</th><td>-</td><td>60%</td><td>-</td><td>100%</td></tr>
        <tr><th>Total</th><td>29/60 - 14,5/20<br>Pas toutes les notes</td><td>0/60</td></tr>
      </tbody>
      <tr><th>Total semestre</th><td>29/300 (14,5/20)</td></tr>
    </table></div>"##;

    #[test]
    fn parses_grades_page() {
        let semesters = semesters(PAGE);
        assert_eq!(semesters.len(), 1);
        let semester = &semesters[0];
        assert_eq!(semester.name, "Semestre 7 (CHPS S7)");
        let total = semester.total.as_ref().unwrap();
        assert_eq!((total.points, total.max_points, total.grade), (Some(29.0), Some(300.0), Some(14.5)));
        let unit = &semester.units[0];
        assert_eq!(unit.code, "CHPS0701");
        assert_eq!(unit.title, "Programmation parallèle");
        assert_eq!((unit.ects, unit.points), (Some(6), Some(60)));
        assert_eq!(unit.sessions, vec!["Session 1", "Session 2"]);
        assert_eq!(unit.exams.len(), 2);
        let cc = unit.exams[0].results[0].as_ref().unwrap();
        assert_eq!((cc.grade, cc.weight), (Some(14.5), Some(40.0)));
        assert!(unit.exams[0].results[1].is_none());
        assert_eq!(unit.exams[1].results[0].as_ref().unwrap().grade, None);
        assert_eq!(unit.totals[0].grade, Some(14.5));
        assert_eq!(unit.totals[0].note.as_deref(), Some("Pas toutes les notes"));
    }

    #[test]
    fn grade_text() {
        assert_eq!(grade("14,5/20"), Some(14.5));
        assert_eq!(grade("ABI"), None);
        assert_eq!(grade("25"), None);
    }
}
