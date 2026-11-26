use anyhow::{bail, Context, Result};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use colored::Colorize;
use std::{
    fs,
    path::Path,
};

// ==================== DATA MODELS ====================

#[derive(Debug, Deserialize)]
struct RawEntry {
    timestamp: String,
    level: String,
    service: Option<String>,
    message: Option<String>,

    #[serde(rename = "durationMs")]
    duration_ms: Option<f64>,
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum LogInput {
    Array(Vec<RawEntry>),
    Wrapped(LogWrapper),
}

#[derive(Debug, Deserialize)]
struct LogWrapper {
    logs: Vec<RawEntry>,
}

#[derive(Debug, Deserialize)]
struct XmlWrapper {
    log: Vec<RawEntry>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum LogLevel {
    Trace,
    Debug,
    Info,
    Warn,
    Error,
    Fatal,
    Unknown(String),
}

impl LogLevel {
    pub fn parse(value: &str) -> Self {
        match value.to_uppercase().as_str() {
            "TRACE" => Self::Trace,
            "DEBUG" => Self::Debug,
            "INFO" => Self::Info,
            "WARN" | "WARNING" => Self::Warn,
            "ERROR" => Self::Error,
            "FATAL" => Self::Fatal,
            other => Self::Unknown(other.to_string()),
        }
    }

    pub fn as_str(&self) -> &str {
        match self {
            Self::Trace => "TRACE",
            Self::Debug => "DEBUG",
            Self::Info => "INFO",
            Self::Warn => "WARN",
            Self::Error => "ERROR",
            Self::Fatal => "FATAL",
            Self::Unknown(value) => value,
        }
    }

    pub fn is_error(&self) -> bool {
        matches!(self, Self::Error | Self::Fatal)
    }
}

#[derive(Debug, Clone)]
pub struct LogEntry {
    pub timestamp: DateTime<Utc>,
    pub level: LogLevel,
    pub service: String,
    pub message: String,
    pub duration_ms: Option<f64>,
}

// ==================== TIMESTAMP ====================

fn parse_timestamp(value: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(value)
        .ok()
        .map(|date| date.with_timezone(&Utc))
}

// ==================== RAW TO LOG ENTRY ====================

fn convert_entry(raw: RawEntry) -> Option<LogEntry> {
    let timestamp = parse_timestamp(&raw.timestamp)?;

    Some(LogEntry {
        timestamp,
        level: LogLevel::parse(&raw.level),

        service: raw.service
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "(unknown)".into()),

        message: raw.message
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "(no message)".into()),

        duration_ms: raw.duration_ms
            .filter(|v| v.is_finite() && *v >= 0.0),
    })
}

// ==================== JSON PARSER ====================

fn parse_json_logs(data: &str) -> Result<(Vec<LogEntry>, usize)> {
    let input: LogInput = serde_json::from_str(data)
        .context("Invalid JSON structure")?;

    let raws = match input {
        LogInput::Array(entries) => entries,
        LogInput::Wrapped(wrapper) => wrapper.logs,
    };

    let mut entries = Vec::new();
    let mut skipped = 0;

    for raw in raws {
        match convert_entry(raw) {
            Some(entry) => entries.push(entry),
            None => skipped += 1,
        }
    }

    Ok((entries, skipped))
}

// ==================== XML PARSER ====================

fn parse_xml_logs(data: &str) -> Result<(Vec<LogEntry>, usize)> {
    let wrapper: XmlWrapper = quick_xml::de::from_str(data)
        .context("Invalid XML structure")?;

    let mut entries = Vec::new();
    let mut skipped = 0;

    for raw in wrapper.log {
        match convert_entry(raw) {
            Some(entry) => entries.push(entry),
            None => skipped += 1,
        }
    }

    Ok((entries, skipped))
}

// ==================== TEXT LOG PARSER ====================

fn parse_text_logs(data: &str) -> (Vec<LogEntry>, usize) {
    let mut entries = Vec::new();
    let mut skipped = 0;

    for line in data.lines() {
        let line = line.trim();

        if line.is_empty() {
            continue;
        }

        let parts: Vec<&str> = line.splitn(4, ' ').collect();

        if parts.len() < 4 {
            skipped += 1;
            continue;
        }

        let Some(timestamp) = parse_timestamp(parts[0]) else {
            skipped += 1;
            continue;
        };

        let level = LogLevel::parse(parts[1]);

        let service = if parts[2].trim().is_empty() {
            "(unknown)".to_string()
        } else {
            parts[2].to_string()
        };

        let message = if parts[3].trim().is_empty() {
            "(no message)".to_string()
        } else {
            parts[3].to_string()
        };

        entries.push(LogEntry {
            timestamp,
            level,
            service,
            message,
            duration_ms: None,
        });
    }

    (entries, skipped)
}

// ==================== DIRECTORY SCANNER ====================

pub fn load_logs(
    directory: &Path,
) -> Result<(Vec<LogEntry>, usize, usize)> {

    if !directory.exists() {
        bail!("Logs directory not found: {}", directory.display());
    }

    if !directory.is_dir() {
        bail!("Provided path is not a directory.");
    }

    let mut all_entries = Vec::new();
    let mut total_skipped = 0;
    let mut scanned_files = 0;

    for item in fs::read_dir(directory)
        .with_context(|| format!("Cannot read directory: {}", directory.display()))?
    {
        let item = item?;
        let path = item.path();

        if !path.is_file() {
            continue;
        }

        let extension = path
            .extension()
            .and_then(|ext| ext.to_str())
            .unwrap_or("")
            .to_lowercase();

        if !["log", "json", "xml"].contains(&extension.as_str()) {
            continue;
        }

        scanned_files += 1;

        println!(
            "\n  {} {}",
            "Scanning:".bright_cyan(),
            path.file_name().unwrap_or_default().to_string_lossy()
        );

        let data = match fs::read_to_string(&path) {
            Ok(data) => data,
            Err(error) => {
                eprintln!("  {} {}", "Read error:".red(), error);
                total_skipped += 1;
                continue;
            }
        };

        let result: Result<(Vec<LogEntry>, usize)> = match extension.as_str() {
            "json" => parse_json_logs(&data),
            "xml" => parse_xml_logs(&data),
            "log" => Ok(parse_text_logs(&data)),
            _ => continue,
        };

        match result {
            Ok((entries, skipped)) => {
                println!(
                    "  {} {} logs | {} skipped",
                    "Loaded:".green(),
                    entries.len(),
                    skipped
                );

                all_entries.extend(entries);
                total_skipped += skipped;
            }

            Err(error) => {
                eprintln!(
                    "  {} {}: {:#}",
                    "Parse error:".red(),
                    path.display(),
                    error
                );

                total_skipped += 1;
            }
        }
    }

    if scanned_files == 0 {
        bail!("No .log, .json or .xml files found in logs directory.");
    }

    Ok((all_entries, total_skipped, scanned_files))
}