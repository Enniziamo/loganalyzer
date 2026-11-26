use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use colored::Colorize;
use comfy_table::{presets::UTF8_FULL, Cell, Color, Table};
use std::collections::{BTreeMap, HashMap};

use crate::parser::{LogEntry, LogLevel};

// ==================== DATA MODELS ====================

struct Bucket {
    start: DateTime<Utc>,
    total: usize,
    errors: usize,
}

struct Summary {
    count: usize,
    min: f64,
    max: f64,
    mean: f64,
    median: f64,
    stddev: f64,
    p90: f64,
    p95: f64,
    p99: f64,
}

// ==================== TABLE HELPERS ====================

fn print_section(title: &str) {
    println!("\n{}", format!("  ► {title}").bright_cyan().bold());
    println!("{}", "  ─────────────────────────────────────".dimmed());
}

fn new_table(headers: Vec<&str>) -> Table {
    let mut table = Table::new();
    table.load_preset(UTF8_FULL);
    table.set_header(headers);
    table
}

// ==================== STATISTICS ====================

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.len() == 1 {
        return sorted[0];
    }

    let rank = p / 100.0 * (sorted.len() - 1) as f64;

    let lo = rank.floor() as usize;
    let hi = rank.ceil() as usize;

    sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - lo as f64)
}

fn mean_and_stddev(values: &[f64]) -> (f64, f64) {
    if values.is_empty() {
        return (0.0, 0.0);
    }

    let n = values.len() as f64;
    let mean = values.iter().sum::<f64>() / n;

    if values.len() == 1 {
        return (mean, 0.0);
    }

    let variance = values
        .iter()
        .map(|v| (v - mean).powi(2))
        .sum::<f64>()
        / (n - 1.0);

    (mean, variance.sqrt())
}

fn summarize(values: &[f64]) -> Option<Summary> {
    if values.is_empty() {
        return None;
    }

    let mut sorted = values.to_vec();
    sorted.sort_by(|a, b| a.total_cmp(b));

    let (mean, stddev) = mean_and_stddev(&sorted);

    Some(Summary {
        count: sorted.len(),
        min: sorted[0],
        max: *sorted.last()?,
        mean,
        median: percentile(&sorted, 50.0),
        stddev,
        p90: percentile(&sorted, 90.0),
        p95: percentile(&sorted, 95.0),
        p99: percentile(&sorted, 99.0),
    })
}

// ==================== GENERAL OVERVIEW ====================

fn print_overview(entries: &[LogEntry], skipped: usize) {
    let total = entries.len();

    let errors = entries
        .iter()
        .filter(|e| e.level.is_error())
        .count();

    let warnings = entries
        .iter()
        .filter(|e| e.level == LogLevel::Warn)
        .count();

    let info = entries
        .iter()
        .filter(|e| e.level == LogLevel::Info)
        .count();

    let durations: Vec<f64> = entries
        .iter()
        .filter_map(|e| e.duration_ms)
        .collect();

    let average = if durations.is_empty() {
        0.0
    } else {
        durations.iter().sum::<f64>() / durations.len() as f64
    };

    print_section("GENERAL OVERVIEW");

    let mut table = new_table(vec!["METRIC", "VALUE"]);

    for (name, value) in [
        ("Total Logs", total.to_string()),
        ("Errors", errors.to_string()),
        ("Warnings", warnings.to_string()),
        ("Info", info.to_string()),
        ("Skipped", skipped.to_string()),
        ("Average Duration", format!("{average:.2} ms")),
    ] {
        table.add_row(vec![name, &value]);
    }

    println!("{table}");

    println!(
        "  Error rate: {:.2}%",
        errors as f64 / total as f64 * 100.0
    );
}

// ==================== LOG LEVELS ====================

fn print_levels(entries: &[LogEntry]) {
    let mut levels: HashMap<LogLevel, usize> = HashMap::new();

    for entry in entries {
        *levels.entry(entry.level.clone()).or_default() += 1;
    }

    let mut sorted: Vec<_> = levels.into_iter().collect();

    sorted.sort_by(|a, b| b.1.cmp(&a.1));

    print_section("LOG LEVEL DISTRIBUTION");

    let mut table = new_table(vec!["LEVEL", "COUNT", "PERCENT"]);

    for (level, count) in sorted {
        let color = match &level {
            LogLevel::Error | LogLevel::Fatal => Color::Red,
            LogLevel::Warn => Color::Yellow,
            LogLevel::Info => Color::Green,
            LogLevel::Debug | LogLevel::Trace => Color::Cyan,
            _ => Color::White,
        };

        table.add_row(vec![
            Cell::new(level.as_str()).fg(color),
            Cell::new(count),
            Cell::new(format!(
                "{:.2}%",
                count as f64 / entries.len() as f64 * 100.0
            )),
        ]);
    }

    println!("{table}");
}

// ==================== SERVICES ====================

fn print_services(entries: &[LogEntry], top: usize) {
    let mut services: HashMap<String, (usize, usize)> = HashMap::new();

    for entry in entries {
        let stats = services
            .entry(entry.service.clone())
            .or_default();

        stats.0 += 1;

        if entry.level.is_error() {
            stats.1 += 1;
        }
    }

    let mut sorted: Vec<_> = services.into_iter().collect();

    sorted.sort_by(|a, b| b.1.0.cmp(&a.1.0));

    print_section("TOP SERVICES");

    let mut table = new_table(vec![
        "SERVICE",
        "TOTAL",
        "ERRORS",
        "ERROR RATE",
    ]);

    for (service, (total, errors)) in sorted.into_iter().take(top) {
        table.add_row(vec![
            Cell::new(service),
            Cell::new(total),
            Cell::new(errors).fg(Color::Red),
            Cell::new(format!(
                "{:.2}%",
                errors as f64 / total as f64 * 100.0
            )),
        ]);
    }

    println!("{table}");
}

// ==================== PERFORMANCE ====================

fn print_performance(entries: &[LogEntry]) {
    let durations: Vec<f64> = entries
        .iter()
        .filter_map(|e| e.duration_ms)
        .collect();

    let Some(stats) = summarize(&durations) else {
        print_section("PERFORMANCE");
        println!("  Duration data not found.");
        return;
    };

    print_section("PERFORMANCE STATISTICS");

    let mut table = new_table(vec!["METRIC", "VALUE"]);

    for (name, value) in [
        ("Samples", stats.count.to_string()),
        ("Minimum", format!("{:.2} ms", stats.min)),
        ("Maximum", format!("{:.2} ms", stats.max)),
        ("Mean", format!("{:.2} ms", stats.mean)),
        ("Median", format!("{:.2} ms", stats.median)),
        ("Std Dev", format!("{:.2} ms", stats.stddev)),
        ("P90", format!("{:.2} ms", stats.p90)),
        ("P95", format!("{:.2} ms", stats.p95)),
        ("P99", format!("{:.2} ms", stats.p99)),
    ] {
        table.add_row(vec![name, &value]);
    }

    println!("{table}");
}

// ==================== TIME BUCKETS ====================

fn make_buckets(
    entries: &[LogEntry],
    minutes: i64,
) -> Result<Vec<Bucket>> {
    let size = minutes
        .checked_mul(60)
        .context("Bucket duration is too large.")?;

    let mut buckets: BTreeMap<i64, Bucket> = BTreeMap::new();

    for entry in entries {
        let key = entry.timestamp.timestamp().div_euclid(size);

        let seconds = key
            .checked_mul(size)
            .context("Bucket timestamp overflow.")?;

        let start = DateTime::from_timestamp(seconds, 0)
            .context("Invalid bucket timestamp.")?;

        let bucket = buckets.entry(key).or_insert(Bucket {
            start,
            total: 0,
            errors: 0,
        });

        bucket.total += 1;

        if entry.level.is_error() {
            bucket.errors += 1;
        }
    }

    let Some((&first, _)) = buckets.first_key_value() else {
        return Ok(Vec::new());
    };

    let Some((&last, _)) = buckets.last_key_value() else {
        return Ok(Vec::new());
    };

    let range = last.saturating_sub(first);

    if range > 10_000 {
        return Ok(buckets.into_values().collect());
    }

    let mut result = Vec::new();

    for key in first..=last {
        if let Some(bucket) = buckets.remove(&key) {
            result.push(bucket);
        } else {
            let seconds = key
                .checked_mul(size)
                .context("Bucket timestamp overflow.")?;

            let start = DateTime::from_timestamp(seconds, 0)
                .context("Invalid bucket timestamp.")?;

            result.push(Bucket {
                start,
                total: 0,
                errors: 0,
            });
        }
    }

    Ok(result)
}

fn print_buckets(
    entries: &[LogEntry],
    minutes: i64,
) -> Result<()> {
    let buckets = make_buckets(entries, minutes)?;

    print_section(&format!("TIME DISTRIBUTION ({minutes} MIN)"));

    let max_count = buckets
        .iter()
        .map(|b| b.total)
        .max()
        .unwrap_or(1)
        .max(1);

    let mut table = new_table(vec![
        "TIME (UTC)",
        "TOTAL",
        "ERRORS",
        "GRAPH",
    ]);

    for bucket in buckets {
        let bar = "█".repeat(bucket.total * 20 / max_count);

        table.add_row(vec![
            Cell::new(bucket.start.format("%Y-%m-%d %H:%M").to_string()),
            Cell::new(bucket.total),
            Cell::new(bucket.errors).fg(Color::Red),
            Cell::new(bar),
        ]);
    }

    println!("{table}");

    Ok(())
}

// ==================== RECENT LOGS ====================

fn print_recent(entries: &[LogEntry], top: usize) {
    let mut sorted = entries.to_vec();

    sorted.sort_by(|a, b| b.timestamp.cmp(&a.timestamp));

    print_section("RECENT LOG ENTRIES");

    let mut table = new_table(vec![
        "TIMESTAMP",
        "LEVEL",
        "SERVICE",
        "MESSAGE",
    ]);

    for entry in sorted.iter().take(top) {
        let color = match &entry.level {
            LogLevel::Error | LogLevel::Fatal => Some(Color::Red),
            LogLevel::Warn => Some(Color::Yellow),
            LogLevel::Info => Some(Color::Green),
            _ => None,
        };

        let level = Cell::new(entry.level.as_str());

        let level = match color {
            Some(c) => level.fg(c),
            None => level,
        };

        table.add_row(vec![
            Cell::new(
                entry.timestamp.format("%Y-%m-%d %H:%M:%S").to_string()
            ),
            level,
            Cell::new(&entry.service),
            Cell::new(&entry.message),
        ]);
    }

    println!("{table}");
}

// ==================== MAIN ANALYSIS FUNCTION ====================

pub fn run_analysis(
    entries: &[LogEntry],
    skipped: usize,
    top: usize,
    bucket_minutes: i64,
) -> Result<()> {
    print_overview(entries, skipped);

    print_levels(entries);

    print_services(entries, top);

    print_performance(entries);

    print_buckets(entries, bucket_minutes)?;

    print_recent(entries, top);

    Ok(())
}