mod parser;
mod analyzer;

use anyhow::{bail, Result};
use clap::Parser;
use colored::Colorize;
use std::path::PathBuf;

#[derive(Parser, Debug)]
#[command(
    name = "rust-log-analyzer",
    version,
    about = "Multi-format Rust Log Analyzer"
)]
struct Options {
    #[arg(short, long, default_value = "logs")]
    directory: PathBuf,

    #[arg(short, long, default_value_t = 60)]
    bucket_minutes: i64,

    #[arg(short, long, default_value_t = 5)]
    top: usize,
}

fn print_header() {
    println!("\n{}", "╔══════════════════════════════════════════╗".bright_cyan());
    println!("{}", "║          RUST LOG ANALYZER v2.0          ║".bright_cyan().bold());
    println!("{}", "║         MULTI FORMAT LOG ANALYSIS        ║".bright_cyan());
    println!("{}\n", "╚══════════════════════════════════════════╝".bright_cyan());
}

fn main() -> Result<()> {
    let options = Options::parse();

    if options.bucket_minutes <= 0 {
        bail!("Bucket süresi sıfırdan büyük olmalıdır.");
    }

    print_header();

    println!(
        "  Directory: {}",
        options.directory.display().to_string().bright_white()
    );

    println!("  Bucket: {} minutes", options.bucket_minutes);
    println!("  Top: {}", options.top);

    // Log dosyalarını yükle
    let (entries, skipped, files) = parser::load_logs(&options.directory)?;

    println!("\n  Scanned files: {}", files);
    println!("  Loaded logs: {}", entries.len());
    println!("  Skipped records: {}", skipped);

    if entries.is_empty() {
        bail!("Analiz edilecek geçerli log kaydı bulunamadı.");
    }

    // Analiz işlemlerini başlat
    analyzer::run_analysis(
        &entries,
        skipped,
        options.top,
        options.bucket_minutes,
    )?;

    println!(
        "\n{}",
        "  ✓ Analysis completed successfully.".bright_green().bold()
    );

    Ok(())
}