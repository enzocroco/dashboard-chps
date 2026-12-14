//! Analyse iCalendar (RFC 5545) suffisante pour l'export ADE : VEVENT, DTSTART/DTEND (UTC, TZID, VALUE=DATE),
//! lignes repliées et texte échappé.

use std::collections::HashMap;

use chrono::{Local, NaiveDate, NaiveDateTime, TimeZone, Utc};
use serde::Serialize;

use crate::error::{AppError, AppResult};

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct IcsEvent {
    pub uid: String,
    pub summary: String,
    pub location: String,
    pub description: String,
    /// Millisecondes depuis 1970.
    pub start: i64,
    pub end: i64,
    pub is_all_day: bool,
}

type Fields = HashMap<String, (HashMap<String, String>, String)>;

pub fn parse(text: &str) -> Vec<IcsEvent> {
    let mut events = Vec::new();
    let mut current: Option<Fields> = None;
    for line in unfold(text) {
        if line == "BEGIN:VEVENT" {
            current = Some(HashMap::new());
            continue;
        }
        if line == "END:VEVENT" {
            if let Some(event) = current.take().and_then(|f| make_event(&f)) {
                events.push(event);
            }
            continue;
        }
        let Some(fields) = current.as_mut() else { continue };
        let Some(colon) = first_unquoted_colon(&line) else { continue };
        let (head, value) = (&line[..colon], &line[colon + 1..]);
        let mut segments = head.split(';');
        let name = segments.next().unwrap_or_default().to_uppercase();
        let mut params = HashMap::new();
        for segment in segments {
            if let Some((k, v)) = segment.split_once('=') {
                params.insert(k.to_uppercase(), v.trim_matches('"').to_string());
            }
        }
        fields.insert(name, (params, value.to_string()));
    }
    events
}

fn make_event(fields: &Fields) -> Option<IcsEvent> {
    let (start_params, start_value) = fields.get("DTSTART")?;
    let (start, all_day) = date(start_value, start_params)?;
    let end = fields
        .get("DTEND")
        .and_then(|(p, v)| date(v, p))
        .map(|(d, _)| d)
        .unwrap_or(if all_day { start + 86_400_000 } else { start + 3_600_000 });
    let summary = unescape(fields.get("SUMMARY").map(|f| f.1.as_str()).unwrap_or("Sans titre"));
    let uid = fields.get("UID").map(|f| f.1.clone()).unwrap_or_else(|| format!("{summary}-{}", start / 1000));
    Some(IcsEvent {
        uid,
        summary,
        location: unescape(fields.get("LOCATION").map(|f| f.1.as_str()).unwrap_or("")),
        description: unescape(fields.get("DESCRIPTION").map(|f| f.1.as_str()).unwrap_or("")),
        start,
        end,
        is_all_day: all_day,
    })
}

/// Lignes dépliées : une ligne commençant par un espace ou une tabulation continue la précédente.
pub fn unfold(text: &str) -> Vec<String> {
    let mut lines: Vec<String> = Vec::new();
    for raw in text.replace("\r\n", "\n").split('\n') {
        if (raw.starts_with(' ') || raw.starts_with('\t')) && !lines.is_empty() {
            lines.last_mut().unwrap().push_str(&raw[1..]);
        } else {
            lines.push(raw.to_string());
        }
    }
    lines
}

pub fn unescape(value: &str) -> String {
    let mut result = String::new();
    let mut chars = value.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            result.push(c);
            continue;
        }
        match chars.next() {
            Some('n') | Some('N') => result.push('\n'),
            Some(next) => result.push(next),
            None => result.push(c),
        }
    }
    result.trim().to_string()
}

/// `20261208T081500Z`, `20261208T091500` (+ TZID) ou `20261208` (journée entière) → millisecondes.
pub fn date(value: &str, params: &HashMap<String, String>) -> Option<(i64, bool)> {
    let digits: String = value.chars().filter(char::is_ascii_digit).collect();
    let int = |from: usize, len: usize| digits.get(from..from + len).and_then(|s| s.parse::<u32>().ok());
    let (year, month, day) = (int(0, 4)? as i32, int(4, 2)?, int(6, 2)?);
    let day_date = NaiveDate::from_ymd_opt(year, month, day)?;
    let all_day = params.get("VALUE").map(String::as_str) == Some("DATE") || !value.contains('T');
    if all_day {
        let midnight = day_date.and_hms_opt(0, 0, 0)?;
        return Local.from_local_datetime(&midnight).earliest().map(|d| (d.timestamp_millis(), true));
    }
    let naive: NaiveDateTime = day_date.and_hms_opt(int(8, 2).unwrap_or(0), int(10, 2).unwrap_or(0), int(12, 2).unwrap_or(0))?;
    let millis = if value.ends_with('Z') {
        Utc.from_utc_datetime(&naive).timestamp_millis()
    } else if let Some(zone) = params.get("TZID").and_then(|z| z.parse::<chrono_tz::Tz>().ok()) {
        zone.from_local_datetime(&naive).earliest()?.timestamp_millis()
    } else {
        Local.from_local_datetime(&naive).earliest()?.timestamp_millis()
    };
    Some((millis, false))
}

fn first_unquoted_colon(line: &str) -> Option<usize> {
    let mut quoted = false;
    for (index, c) in line.char_indices() {
        match c {
            '"' => quoted = !quoted,
            ':' if !quoted => return Some(index),
            _ => {}
        }
    }
    None
}

pub async fn fetch(raw: &str) -> AppResult<Vec<IcsEvent>> {
    let mut address = raw.trim().to_string();
    if address.to_lowercase().starts_with("webcal://") {
        address = format!("https://{}", &address["webcal://".len()..]);
    }
    let url = url::Url::parse(&address).ok().filter(|u| matches!(u.scheme(), "http" | "https")).ok_or_else(|| AppError::other("Adresse iCal invalide."))?;
    let response = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(60))
        .build()?
        .get(url)
        .send()
        .await?;
    if !response.status().is_success() {
        return Err(AppError::other(format!("Emploi du temps inaccessible (HTTP {}).", response.status().as_u16())));
    }
    let text = response.text().await?;
    if !text.contains("BEGIN:VCALENDAR") {
        return Err(AppError::other("Le fichier reçu n'est pas un calendrier iCal."));
    }
    Ok(parse(&text))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ade_export() {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:ADE1\r\nDTSTART:20261208T081500Z\r\nDTEND:20261208T101500Z\r\nSUMMARY:CHPS0702 Prog\r\n  parallèle\r\nLOCATION:Salle\\, 12\r\nDESCRIPTION:Groupe A\\nM1\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261224\r\nSUMMARY:Vacances\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART;TZID=\"Europe/Paris\":20260701T090000\r\nSUMMARY:Été\r\nEND:VEVENT\r\nEND:VCALENDAR";
        let events = parse(text);
        assert_eq!(events.len(), 3);
        assert_eq!(events[0].summary, "CHPS0702 Prog parallèle");
        assert_eq!(events[0].location, "Salle, 12");
        assert_eq!(events[0].description, "Groupe A\nM1");
        assert_eq!(events[0].end - events[0].start, 2 * 3_600_000);
        assert!(events[1].is_all_day);
        assert_eq!(events[1].end - events[1].start, 86_400_000);
        // 09:00 à Paris en été = 07:00 UTC.
        assert_eq!(events[2].start, Utc.with_ymd_and_hms(2026, 7, 1, 7, 0, 0).unwrap().timestamp_millis());
    }
}
