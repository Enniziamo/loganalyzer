# File Reference Guide — loganalyzer

This document explains every file in the `loganalyzer` project, what it does,
and how the pieces fit together.

## High-Level Architecture

`loganalyzer` is a dependency-free Swift 6 command-line tool that reads log
files (or stdin), normalises every record into a single `LogEntry` type, and
produces a text or JSON report with explainable anomaly findings.

```
CLI arguments
   └─> CLI.swift            (Options -> AnalysisConfiguration)
        └─> loganalyzer.swift (@main entry point)
             ├─> InputCollector.swift   (paths / directories / stdin -> InputSource)
             ├─> Analysis.swift         (Analyzer)
             │    ├─> ParserFactory (LogParser.swift)
             │    │    ├─> TextLogParser.swift
             │    │    └─> JSONLogParser.swift
             │    │         ├─> TimestampParser.swift
             │    │         └─> MessageNormalizer.swift
             │    ├─> makeBuckets()      (time windows)
             │    └─> DetectorRegistry.all (Detectors/*.swift)
             └─> ReportRenderer.swift   (text / JSON output)
```

Parsers never leak their input format into the rest of the program, and
detectors receive only a narrow `DetectionContext`. Adding a new format or a
new detector therefore stays local to one file.

---

## Program Files (`Sources/loganalyzer/`)

### `loganalyzer.swift`
**Purpose**: Executable entry point (`@main` struct `LogAnalyzerApp`).

- Parses command-line arguments with `CLI.parse`.
- Handles `--help` and `--version` by printing `CLI.usage` / `loganalyzer 1.0`.
- Collects inputs via `InputCollector.collect(paths:)` and runs
  `Analyzer(configuration:).analyze(sources:)`.
- Selects `TextReportRenderer` or `JSONReportRenderer` based on `--format`.
- Writes the output to `--output <path>` or stdout.
- With `--fail-on-anomaly`, exits with status `2` if any critical anomaly was
  found (useful in CI).
- `fail(_:)` writes errors to stderr and exits with status `1`.

### `CLI.swift`
**Purpose**: Hand-written argument parser and help text; no external argument
parsing dependency.

- `OutputFormat` — `text` or `json`.
- `Options` — all CLI settings: `paths`, `format`, `bucketSize`,
  `minBucketEvents`, `topCount`, `outputPath`, `color`, `failOnAnomaly`,
  `showHelp`, `showVersion`, `minLevel`.
  `analysisConfiguration` converts these into an `AnalysisConfiguration`.
- `CLIError` — user-facing error message type.
- `CLI.usage` — help screen with usage, options, input shapes, and examples.
- `CLI.parse(_:)` — supports both `--flag value` and `--flag=value` syntax;
  validates positive numbers and known formats/levels. Options include:
  `-f/--format`, `--level`, `--bucket <seconds>`, `--min-events`, `--top`,
  `-o/--output`, `--color/--no-color`, `--fail-on-anomaly`, `-h/--help`,
  `-V/--version`. `-` is kept as a positional path meaning stdin.

The `--bucket` option is new: it lets callers change the time-window width
used for bucket statistics and the volume/error-rate/silence-gap detectors
(default 60 seconds), e.g. `loganalyzer --bucket 30 /var/log/myapp` or
`--bucket=30`.

### `Models.swift`
**Purpose**: Core value types shared across the whole program.

- `LogEntry` — the normalised record every parser produces: `source`,
  `lineNumber`, `timestamp`, `level`, `message`, `template`, and extra
  `fields: [String: String]`.
- `LogLevel` — ordered severity enum (`trace`, `debug`, `info`, `notice`,
  `warn`, `error`, `fatal`, `unknown`) with `severity`, `label`, and
  `parse(_:)` that accepts common spellings such as `WARNING`, `ERR`,
  `critical`, and `panic`. `unknown` has severity `-1` so it never triggers
  severity-based detections.
- `TemplateSummary` — a repeated message shape with its count, highest level,
  and a representative sample.
- `Anomaly` — one explainable finding: `detector`, `severity`
  (`warning`/`critical`), `title`, `detail`, and optional `timestamp`,
  `source`, and `lineNumber` for location context.
- `AnalysisConfiguration` — all tunables in one struct: `bucketSize` (60s),
  `sensitivity` (3.5 robust z-score), `minBucketEvents` (5), `topCount` (10),
  `minGapBuckets` (5), `rareErrorMinimum` (5), and optional `minLevel` filter.

### `InputCollector.swift`
**Purpose**: Turns CLI paths into in-memory `InputSource` values.

- `InputSource` — `url`, `displayName`, and `text`.
- `supportedExtensions` — `json`, `txt`, `log`.
- `collect(paths:)` — expands directories recursively (sorted for stable
  output), rejects unknown extensions, reads `-` from stdin, deduplicates
  files by standardised path, and decodes UTF-8 with a lossy fallback.
- Throws `CLIError.message` when a path is missing or no supported files are found.

### `LogParser.swift`
**Purpose**: Parser protocol, result type, and format selection.

- `ParseResult` — `entries`, `totalRecords`, and `skippedRecords`, with
  `merge(_:)` for combining multiple files.
- `LogParser` — `parse(text:source:) -> ParseResult`.
- `ParserFactory.parser(for:)` — chooses `JSONLogParser` for `.json` paths and
  `TextLogParser` otherwise (including `<stdin>`).

### `TextLogParser.swift`
**Purpose**: Forgiving line-based parser for `.txt` and `.log` files.

- Recognises ISO-8601, SQL-style, syslog, and Unix epoch timestamps using
  three compiled `Regex` patterns, then delegates date parsing to
  `TimestampParser`.
- Extracts a level token (`INFO`, `[WARN]`, `ERROR`, `critical`, ...).
- Removes the recognised timestamp and level from the line to form the
  message, falling back to the full line if nothing remains.
- Extracts `key=value` pairs into `fields` with `NSRegularExpression`.
- Builds `template` via `MessageNormalizer.template(for:)`.
- Blank lines are not counted as records.

### `JSONLogParser.swift`
**Purpose**: Parser for structured logs.

- Accepts a JSON array, a single object, a wrapped array
  (`{"logs": [...]}`), a plain string, or JSON Lines (fallback when top-level
  JSON parsing fails).
- Case-insensitive key lookup for time (`timestamp`, `@timestamp`, `time`,
  `ts`, `date`, ...), level (`level`, `severity`, `lvl`, ...), and message
  (`message`, `msg`, `text`, ...).
- Numeric timestamps (seconds or milliseconds) are handled directly; string
  timestamps go through `TimestampParser`.
- Flattens scalar fields (including nested `fields`/`attributes`/`context`/
  `meta` objects) into `LogEntry.fields`; skips nested arrays and objects.
- Unknown/malformed items increment `skippedRecords` rather than failing.

### `TimestampParser.swift`
**Purpose**: Converts timestamp strings to `Date`.

- Handles ISO-8601 with optional fractional seconds, SQL-style
  `yyyy-MM-dd HH:mm:ss[.SSS]`, syslog `MMM d HH:mm:ss`, and Unix seconds
  (10 digits) or milliseconds (13 digits).
- Normalises comma decimal separators (`,` -> `.`).
- Returns `nil` for anything unrecognised; parsing is never fatal.

### `MessageNormalizer.swift`
**Purpose**: Turns concrete messages into reusable templates for grouping.

- Replaces UUIDs, IPv4 addresses, hex IDs, quoted strings, and numbers with
  `<id>`, `<ip>`, `<value>`, and `<n>` placeholders, then collapses whitespace.
- Lets detectors see a flood of distinct IDs as one repeated event shape.

### `Regex.swift`
**Purpose**: Small `NSRegularExpression` wrapper.

- Provides `ranges(in:)`, `firstRange(in:)`, and `replacing(in:with:)` using
  Swift `Range<String.Index>` instead of `NSRange` arithmetic.
- Marked `@unchecked Sendable` because the wrapped expression is immutable.

### `Analysis.swift`
**Purpose**: Core analysis pipeline and report assembly.

- `TimeBucket` — a window with `start`, event `count`, and per-level
  `levelCounts`; `errorCount` sums `.error` and `.fatal`.
- `makeBuckets(entries:size:)` — floors timestamps to bucket boundaries using
  `configuration.bucketSize` and counts events per window.
- `AnalysisReport` — the plain value passed to renderers: files, counts, time
  range, level counts, top templates, top sources, busiest buckets, anomalies,
  configuration, and notes.
- `Analyzer`:
  - `analyze(sources:)` parses each `InputSource` with the matching parser.
  - `analyze(parseResult:files:)` applies the optional `--level` filter, builds
    buckets, level counts, ranked templates and sources, time range, and
    `DetectionContext`.
  - Runs every detector in `DetectorRegistry.all`, sorts findings by severity,
    timestamp, then title, and records notes (filter applied, missing
    timestamps, skipped records).

### `Statistics.swift`
**Purpose**: Placeholder file (statistics code removed).

- Contains only comments noting that descriptive statistics and time-bucket
  helpers were removed and that detectors no longer depend on them.
- Robust statistics now live in `Detectors/AnomalyDetector.swift`, and bucket
  construction lives in `Analysis.swift`.

### `ReportRenderer.swift`
**Purpose**: Presentation of `AnalysisReport` in two formats.

- `ANSI` and `Colorizer` — ANSI escape codes and conditional wrapping for
  `--color` / `--no-color`.
- `TextReportRenderer` — section-based human-readable report: summary (files,
  record counts, time range, duration, level filter), level breakdown table,
  top message templates, top sources, anomalies with detector names/evidence/
  locations, and notes. Includes `table()`, `row()`, `dateString()`,
  `section()`, `percent()`, `durationString()`, and `shortened()` helpers.
- `JSONReportRenderer` — stable pretty-printed, sorted-key JSON document with
  `summary`, `timeRange`, `levels`, `topTemplates`, `topSources`, `anomalies`,
  and `notes` (ISO-8601 dates).

---

## Anomaly Detectors (`Sources/loganalyzer/Detectors/`)

### `AnomalyDetector.swift`
**Purpose**: Shared detector infrastructure and helper functions.

- `DetectionContext` — the only data detectors receive: `entries`, `buckets`,
  `templates`, and `configuration`.
- `robustScale(_:)` — median + MAD (scaled by 1.4826), falling back to mean
  absolute deviation when MAD is zero.
- `zScore(_:median:scale:)` — robust z-score, `nil` when scale is zero.
- `AnomalyDetector` protocol — `name` and `detect(in:)`.
- `DetectorRegistry.all` — the list of active detectors; registering a new
  detector here automatically includes it in reports.
- Shared formatting helpers: `fmt`, `percent`, `durationString`, `shortened`.

### `VolumeDetector.swift`
**Purpose**: Flags unusual floods or drops in events per time bucket.

- Needs at least 5 buckets; compares each bucket count to the median with
  robust z-score and a minimum delta of `max(2, minBucketEvents)`.
- `"Volume spike"` / `"Volume drop"`; severity is `critical` when
  `|z| >= 2 * sensitivity`, otherwise `warning`. Limited to 10 findings.

### `ErrorRateDetector.swift`
**Purpose**: Flags buckets where the share of error/fatal events jumps.

- Ignores sparse buckets (`count < max(2, minBucketEvents)`) and requires at
  least 5 eligible buckets.
- Baseline is median error rate plus `sensitivity * robustScale`; threshold is
  clamped to `[0.25, 1.0]`.
- `"Error rate spike"`; `critical` when the rate is at least 50%.

### `RareErrorDetector.swift`
**Purpose**: Surfaces one-off error/fatal message signatures.

- Runs only when there are at least `max(3, rareErrorMinimum)` errors.
- Groups errors by `template` and reports templates seen exactly once, with
  message, source, line number, and timestamp. `fatal` is `critical`.

### `GapDetector.swift`
**Purpose**: Detects unexpectedly long periods with no log activity.

- Requires at least 10 timestamped entries; computes gaps between consecutive
  entries and their robust baseline.
- Threshold is `max(bucketSize * minGapBuckets, median + sensitivity * scale)`,
  so changing `--bucket` also affects gap detection.
- `"Log silence"` finding; `critical` when the gap is at least 3x threshold.

---

## Project & Support Files

| File | Purpose |
| --- | --- |
| `Package.swift` | SwiftPM manifest (tools version 6.3, Swift 6 language mode); declares the `loganalyzer` executable target and `loganalyzerTests` test target with no external dependencies. |
| `Tests/loganalyzerTests/loganalyzerTests.swift` | Swift Testing suite (7 tests): text parsing, JSON Lines parsing, `--level` filtering, volume and error-rate spikes, `--bucket` CLI parsing/validation, and bucket-size effect on detection. |
| `README.md` | User documentation: quick start, reported sections, detector table, supported input shapes, code layout, and test command. |
| `readfiles.md` | This file reference guide. |
| `logs.log` | Sample Minecraft server log used for manual smoke tests. |
| `LICENSE.txt` | Apache License 2.0. |
| `.swift-version` | Pinned Swift toolchain version (`6.4.4`). |
| `.gitignore` | Ignores `.build/`, `Packages/`, `DerivedData/`, `xcuserdata/`, and `.DS_Store`. |
| `.vscode/launch.json` | VS Code debug launch configurations for Debug and Release builds. |

---

## Building, Running, and Testing

```bash
swift build                                        # build the executable
swift run loganalyzer app.log                      # readable text report
swift run loganalyzer --bucket 30 /var/log/myapp   # 30-second windows
swift run loganalyzer --level error --format json app.log
cat events.json | swift run loganalyzer - --format json
swift run loganalyzer --output report.txt --fail-on-anomaly logs/
swift test                                         # run the test suite
```

Configuration defaults: 60-second buckets, sensitivity 3.5, minimum 5 events
per bucket, 10 rows per top table, and all log levels included.
