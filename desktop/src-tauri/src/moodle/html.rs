//! Lecture des pages Moodle : sélecteurs CSS (crate `scraper`) à la place des requêtes XPath de la version macOS.

use regex::Regex;
use scraper::{ElementRef, Html, Node, Selector};
use serde_json::Value;
use std::sync::LazyLock;
use url::Url;

use super::{CAS_HOST, ORIGIN};

pub struct Page {
    pub html: String,
    pub document: Html,
}

/// Éléments dont le texte n'est jamais affiché (accessibilité, menus, scripts).
const NOISE_TAGS: [&str; 5] = ["script", "style", "noscript", "button", "template"];
const NOISE_CLASSES: [&str; 4] = ["sr-only", "accesshide", "visually-hidden", "dropdown-menu"];

pub fn selector(css: &str) -> Selector {
    Selector::parse(css).unwrap_or_else(|_| panic!("sélecteur invalide : {css}"))
}

impl Page {
    pub fn new(_url: Url, body: &[u8]) -> Self {
        let html = String::from_utf8_lossy(body).into_owned();
        let document = Html::parse_document(&html);
        Self { html, document }
    }

    pub fn first(&self, css: &str) -> Option<ElementRef<'_>> {
        self.document.select(&selector(css)).next()
    }

    pub fn all(&self, css: &str) -> Vec<ElementRef<'_>> {
        self.document.select(&selector(css)).collect()
    }

    pub fn main(&self) -> Option<ElementRef<'_>> {
        self.first("[role=main]")
    }

    pub fn root(&self) -> ElementRef<'_> {
        self.document.root_element()
    }

    pub fn title(&self) -> String {
        self.first("title").map(|t| collapse(&t.text().collect::<String>())).unwrap_or_default()
    }

    /// Lignes « libellé / valeur » d'un tableau (statut du devoir).
    pub fn key_value_rows(table: Option<ElementRef<'_>>) -> Vec<(String, String)> {
        let Some(table) = table else { return vec![] };
        let rows = selector("tr");
        table
            .select(&rows)
            .filter_map(|row| {
                let cells: Vec<_> = children_elements(row).filter(|c| matches!(c.value().name(), "th" | "td")).collect();
                if cells.len() < 2 {
                    return None;
                }
                let label = text(Some(cells[0]));
                let value = text(Some(cells[1]));
                (!label.is_empty()).then_some((label, value))
            })
            .collect()
    }
}

pub fn children_elements<'a>(element: ElementRef<'a>) -> impl Iterator<Item = ElementRef<'a>> {
    element.children().filter_map(ElementRef::wrap)
}

pub fn has_class(element: &ElementRef<'_>, name: &str) -> bool {
    element.value().classes().any(|c| c == name)
}

pub fn attr(element: Option<ElementRef<'_>>, name: &str) -> Option<String> {
    element.and_then(|e| e.value().attr(name)).map(str::to_string)
}

/// Texte visible d'un élément, sans le bruit (scripts, libellés pour lecteurs d'écran…).
pub fn text(element: Option<ElementRef<'_>>) -> String {
    let Some(element) = element else { return String::new() };
    let mut out = String::new();
    collect_text(element, &mut out);
    collapse(&out)
}

fn collect_text(element: ElementRef<'_>, out: &mut String) {
    for child in element.children() {
        match child.value() {
            Node::Text(text) => out.push_str(text),
            Node::Element(value) => {
                if NOISE_TAGS.contains(&value.name()) || value.classes().any(|c| NOISE_CLASSES.contains(&c)) {
                    continue;
                }
                if let Some(child) = ElementRef::wrap(child) {
                    // Les blocs séparent les mots (comme le rendu HTML).
                    out.push(' ');
                    collect_text(child, out);
                    out.push(' ');
                }
            }
            _ => {}
        }
    }
}

pub fn collapse(text: &str) -> String {
    text.replace('\u{00A0}', " ").split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Texte brut d'un fragment HTML (noms de cours, sujets de notification…).
pub fn plain(html: &str) -> String {
    if html.contains('<') || html.contains('&') {
        let fragment = Html::parse_fragment(html);
        collapse(&fragment.root_element().text().collect::<String>())
    } else {
        collapse(html)
    }
}

pub fn sesskey(html: &str) -> Option<String> {
    static RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#""sesskey":"([^"]+)""#).unwrap());
    RE.captures(html).map(|c| c[1].to_string())
}

pub fn is_logged_out(url: &Url, html: &str) -> bool {
    static RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<body[^>]*\bnotloggedin\b").unwrap());
    url.host_str() == Some(CAS_HOST) || url.path().starts_with("/login/index.php") || RE.is_match(html)
}

/// Objet JSON qui suit `marker` dans un script de la page (accolades équilibrées, chaînes respectées).
pub fn json_object_after(marker: &str, html: &str) -> Option<Value> {
    let marker_at = html.find(marker)?;
    let start = marker_at + html[marker_at..].find('{')?;
    let bytes = html.as_bytes();
    let (mut depth, mut quoted, mut index) = (0i32, false, start);
    while index < bytes.len() {
        let c = bytes[index];
        if quoted {
            if c == b'\\' {
                index += 1;
            } else if c == b'"' {
                quoted = false;
            }
        } else if c == b'"' {
            quoted = true;
        } else if c == b'{' {
            depth += 1;
        } else if c == b'}' {
            depth -= 1;
            if depth == 0 {
                return serde_json::from_str(&html[start..=index]).ok();
            }
        }
        index += 1;
    }
    None
}

/// Accès tolérants aux valeurs JSON de Moodle (nombres parfois en chaîne, booléens en 0/1).
pub mod json {
    use super::*;

    pub fn string(value: Option<&Value>) -> Option<String> {
        match value? {
            Value::String(s) => Some(s.clone()),
            Value::Number(n) => Some(n.to_string()),
            Value::Bool(b) => Some(b.to_string()),
            _ => None,
        }
    }
    pub fn int(value: Option<&Value>) -> Option<i64> {
        match value? {
            Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
            Value::String(s) => s.trim().parse().ok(),
            Value::Bool(b) => Some(*b as i64),
            _ => None,
        }
    }
    pub fn double(value: Option<&Value>) -> Option<f64> {
        match value? {
            Value::Number(n) => n.as_f64(),
            Value::String(s) => s.trim().parse().ok(),
            _ => None,
        }
    }
    pub fn boolean(value: Option<&Value>) -> Option<bool> {
        match value? {
            Value::Bool(b) => Some(*b),
            Value::Number(n) => Some(n.as_f64().unwrap_or(0.0) != 0.0),
            Value::String(s) => Some(matches!(s.to_lowercase().as_str(), "1" | "true")),
            _ => None,
        }
    }
    pub fn objects(value: Option<&Value>) -> Vec<&serde_json::Map<String, Value>> {
        value.and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_object).collect()).unwrap_or_default()
    }
    pub fn url(value: Option<&Value>) -> Option<String> {
        let s = string(value)?;
        if s.is_empty() {
            return None;
        }
        Url::parse(ORIGIN).ok()?.join(&s).ok().map(|u| u.to_string())
    }
}
