# File Reference Guide — loganalyzer

This guide explains every file in the `loganalyzer` project, what it does, and
how the pieces fit together. It reflects the current source (including the
`--contains` and `--exclude` message filters) and is intended as the map to read
before changing anything.

## High-Level Architecture

`loganalyzer` is a dependency-free Swift 6 command-line tool. It reads `.json`,
`.txt` and `.log` files (or stdin), normalises every record into a single
`LogEntry`, applies optional filters, and produces a text or JSON report with
explainable anomaly findings.

```
CLI arguments (CLI.parse -> Options -> AnalysisConfiguration)
    │
    ▼
loganalyzer.swift  (@main: help/version, run, render, write, exit code)
    │
    ├─> InputCollector.collect(paths:) ──> [InputSource]
    │
    ├─> Analyzer.analyze(sources:)
    │     │
    │     ├─> ParserFactory.parser(for:)          (LogParser.swift)
    │     │     ├─> TextLogParser.swift  ──┐
    │     │     └─> JSONLogParser.swift  ──┴─> ParseResult ([LogEntry] + counts)
    │     │           ├─> TimestampParser.swift
    │     │           └─> MessageNormalizer.swift
    │     │
    │     ├─> filter: minLevel -> contains -> exclude
    │     ├─> makeBuckets()  (time windows of configuration.bucketSize)
    │     ├─> aggregate: levelCounts, templates, sources, timeRange
    │     └─> DetectorRegistry.all             (Detectors/*.swift)
    │           └─> [Anomaly] (sorted by severity, timestamp, title)
    │
    └─> ReportRenderer
          ├─> TextReportRenderer   (--format text, default)
          └─> JSONReportRenderer   (--format json)
```

Two boundaries keep changes local:

- **Parsers never leak their input format.** Everything downstream sees only
  `LogEntry`, chosen by `ParserFactory` from the file extension.
- **Detectors receive only `DetectionContext`.** They cannot read raw input
  text, call parsers, or change report layout.

## Pipeline, Step by Step

1. **Parse arguments** (`CLI.parse`). `--help` and `--version` short-circuit
   before any input is read.
2. **Collect inputs** (`InputCollector.collect`): expand directories, read
   files or `-` (stdin), deduplicate by standardised path, decode UTF-8 with a
   lossy fallback.
3. **Parse records** (`Analyzer.analyze(sources:)`): one parser per input,
   merged into a single `ParseResult` that tracks `totalRecords` and
   `skippedRecords` separately from successfully parsed `entries`.
4. **Filter** (`Analyzer.analyze(parseResult:files:)`), in this exact order:
   - `minLevel`: keep `entry.level.severity >= minLevel.severity`
   - `contains`: keep messages containing the needle (case-insensitive)
   - `exclude`: drop messages containing the needle (case-insensitive)
   Each active filter adds a note recording how many records it removed.
5. **Aggregate**: time buckets (timestamped entries only), level counts, ranked
   templates (top `topCount`), ranked sources (top `topCount`), busiest 3
   buckets, and the inclusive `timeRange`.
6. **Detect** (`DetectorRegistry.all`): every detector sees the *filtered*
   entries and buckets; findings are sorted critical-first, then by timestamp,
   then by title.
7. **Render**: text or JSON to stdout, or atomically to `--output <path>`.
   With `--fail-on-anomaly`, any `.critical` finding sets exit status `2`.
   Errors go to stderr with status `1` (`CLIError` also prints `CLI.usage`).

## CLI Options

Defined in `CLI.swift` (`CLI.usage` and `CLI.parse`). Both `--flag value` and
`--flag=value` syntax are supported for value options; `-` means stdin.

| Option | Default | Effect / validation |
| --- | --- | --- |
| `-f`, `--format <text\|json>` | `text` | Report renderer; unknown values are rejected. |
| `--level <level>` | all | Minimum severity (`trace`, `debug`, `info`, `notice`, `warn`, `error`, `fatal`); unknown level is rejected. |
| `--contains <text>` | none | Keep only records whose message contains this text (case-insensitive); must be non-empty. |
| `--exclude <text>` | none | Drop records whose message contains this text (case-insensitive); must be non-empty. Applied after `--contains`. |
| `--bucket <seconds>` | `60` | Positive, finite time-window width (accepts decimals, e.g. `12.5`). |
| `--min-events <n>` | `5` | Positive minimum events per bucket for volume/error-rate checks. |
| `--top <n>` | `10` | Positive row limit for the top templates and top sources tables. |
| `-o`, `--output <path>` | stdout | Write the report to a file instead of printing it. |
| `--color` / `--no-color` | auto (on) | Force or disable ANSI escape codes in text output. |
| `--fail-on-anomaly` | off | Exit `2` if any finding has severity `critical`. |
| `-h`, `--help` | — | Print usage and exit `0`. |
| `-V`, `--version` | — | Print `loganalyzer 1.0` and exit `0`. |

## Core Data Types (`Models.swift`)

| Type | What it holds |
| --- | --- |
| `LogEntry` | `source`, `lineNumber`, `timestamp: Date?`, `level`, `message`, `template`, `fields: [String: String]`. `Sendable`, `Equatable`. |
| `LogLevel` | Ordered cases `trace`(0), `debug`(1), `info`(2), `notice`(3), `warn`(4), `error`(5), `fatal`(6), `unknown`(-1). `label` uppercases the raw value; `parse(_:)` maps aliases (`WARNING`, `ERR`, `critical`, `panic`, `emerg`, ...). `unknown` sits below everything so it never trips severity checks. |
| `TemplateSummary` | A repeated `template`, its `count`, `highestLevel`, and a representative `sample` entry. |
| `Anomaly` | One finding: `detector`, `severity` (`warning`/`critical`, with `rank` 1/2), `title`, `detail`, optional `timestamp`, `source`, `lineNumber`. |
| `AnalysisConfiguration` | All tunables (see below). `Options.analysisConfiguration` builds it from CLI flags. |

Configuration defaults: `bucketSize = 60`, `sensitivity = 3.5`,
`minBucketEvents = 5`, `topCount = 10`, `minGapBuckets = 5`,
`rareErrorMinimum = 5`, `minLevel = nil`, `contains = nil`, `exclude = nil`.

---

## Program Files (`Sources/loganalyzer/`)

### `loganalyzer.swift`
**Purpose**: Executable entry point (`@main struct LogAnalyzerApp`).

- Calls `CLI.parse(Array(CommandLine.arguments.dropFirst()))`.
- Handles `--help` (`CLI.usage`) and `--version` (`loganalyzer 1.0`).
- Runs `InputCollector.collect` -> `Analyzer.analyze` -> the renderer chosen by
  `--format`.
- Writes to `--output` atomically, or prints to stdout.
- Exits `2` when `--fail-on-anomaly` is set and a `critical` anomaly exists.
- `fail(_:)` prints `loganalyzer: <message>` to stderr and exits `1`;
  `CLIError` also prints usage text.
- Contains an unused private `isTerminal()` helper (color is currently enabled
  unless `--no-color` is passed).

### `CLI.swift`
**Purpose**: Hand-written argument parser, option model, and help screen; no
external argument-parsing dependency.

- `OutputFormat` — `text`, `json`.
- `Options` — `paths`, `format`, `bucketSize`, `minBucketEvents`, `topCount`,
  `outputPath`, `color: Bool?`, `failOnAnomaly`, `showHelp`, `showVersion`,
  `minLevel`, `contains`, `exclude`. Its `analysisConfiguration` property
  converts these into an `AnalysisConfiguration`.
- `CLIError.message(String)` — user-facing error (`CustomStringConvertible`).
- `CLI.usage` — help text with options, input shapes, and examples.
- `CLI.parse(_:)` — single pass over arguments with local helpers
  `nextValue()`, `next()`, `positiveDouble()`, `positiveInt()`. Flags with an
  `=` sign split into flag and inline value; `-` is kept as a positional path
  for stdin.
- `--contains` and `--exclude` both require non-empty needles. They target
  `LogEntry.message` (not `fields`) and are case-insensitive.

### `Models.swift`
**Purpose**: Core value types shared by parsers, analyzer, detectors and
renderers (table above).

### `InputCollector.swift`
**Purpose**: Turns CLI paths into in-memory `InputSource` values.

- `InputSource` — `url: URL?`, `displayName`, `text` (`<stdin>` has `url == nil`).
- `supportedExtensions` — `json`, `txt`, `log` (case-insensitive).
- `collect(paths:)` — `-` reads `FileHandle.standardInput` to end of file;
  directories are expanded recursively via `subpathsOfDirectory` and sorted by
  path for stable output; files are deduplicated by `url.path`; UTF-8 decoding
  falls back to lossy `String(decoding:as:)`.
- Throws `CLIError.message` for a missing path, unsupported extension, or when
  no supported files are found.

### `LogParser.swift`
**Purpose**: Parser protocol, result type, and format selection.

- `ParseResult` — `entries`, `totalRecords`, `skippedRecords`, with
  `merge(_:)` for combining inputs.
- `LogParser` — `parse(text:source:) -> ParseResult`; `Sendable`.
- `ParserFactory.parser(for:)` — uses `JSONLogParser` when the path ends in
  `.json` (case-insensitive), otherwise `TextLogParser` (including `<stdin>`).

### `TextLogParser.swift`
**Purpose**: Forgiving line-based parser for `.txt` and `.log` files.

- Three compiled `Regex` patterns find ISO-8601/SQL-style, syslog, and Unix
  epoch (10- or 13-digit) timestamps; `TimestampParser.parse` converts them.
- A case-insensitive level regex extracts the first level token (`INFO`,
  `[WARN]`, `error`, `critical`, ...).
- Matched timestamp and level ranges are removed from the line to form
  `message`; if nothing remains, the full line is used.
- `key=value` pairs are extracted into lowercased `fields` with
  `NSRegularExpression` (quoted or bare values). They remain in `message`;
  only the matched timestamp and level ranges are removed.
- `template` comes from `MessageNormalizer.template(for:)`. `lineNumber` is the
  1-based split-line index; blank lines count in `totalRecords` but produce no
  `LogEntry` and no `skippedRecords`.

### `JSONLogParser.swift`
**Purpose**: Parser for structured logs.

- Accepts a JSON array, a single object, a wrapped array under
  `logs`/`entries`/`records`/`events`/`items`/`data`, a plain JSON string, or
  JSON Lines (fallback when top-level `JSONSerialization` fails).
- Case-insensitive key lookup for time (`timestamp`, `@timestamp`, `time`,
  `ts`, `date`, `datetime`, `created_at`), level (`level`, `severity`,
  `loglevel`, `log_level`, `lvl`, `priority`), and message (`message`, `msg`,
  `text`, `event`, `description`).
- Numeric timestamps (seconds or milliseconds) are converted directly; string
  timestamps go through `TimestampParser`.
- Scalar fields (including flattened `fields`/`attributes`/`context`/`meta`
  objects) become lowercased keys in `LogEntry.fields`; nested arrays and
  objects are skipped. When no message key exists, up to three non-reserved
  keys are formatted as `key=value` fallback text, or `"JSON record"`.
- Malformed/non-object items increment `skippedRecords`. `lineNumber` is the
  1-based index of the JSON Lines line or array element.

### `TimestampParser.swift`
**Purpose**: Converts timestamp strings to `Date`.

- ISO-8601 with optional fractional seconds, SQL-style
  `yyyy-MM-dd HH:mm:ss[.SSS]`, syslog `MMM d HH:mm:ss`, and Unix seconds
  (10 digits, optional fraction) or milliseconds (13 digits).
- Normalises comma decimal separators (`,` -> `.`) in strings containing `:`.
- All `DateFormatter`s use `en_US_POSIX` and UTC. Returns `nil` for anything
  unrecognised; parsing is never fatal.

### `MessageNormalizer.swift`
**Purpose**: Turns concrete messages into reusable templates for grouping.

- Replaces UUIDs and `0x...` hex IDs with `<id>`, IPv4 addresses with `<ip>`,
  quoted strings with `<value>`, and numbers with `<n>`, then collapses
  whitespace.
- Lets detectors see a flood of distinct IDs/values as one repeated event
  shape, which is also how `RareErrorDetector` identifies "one-off" signatures.

### `Regex.swift`
**Purpose**: Small `NSRegularExpression` wrapper (named `Regex`, shadowing the
Swift standard library type within this module).

- `ranges(in:)`, `firstRange(in:)`, and `replacing(in:with:)` return
  `Range<String.Index>` values so callers avoid `NSRange` index arithmetic.
- `replacing` works from the end so earlier ranges stay valid.
- `@unchecked Sendable` because the wrapped expression is immutable.

### `Analysis.swift`
**Purpose**: Core analysis pipeline and report assembly.

- `TimeBucket` — `start: Date`, `count`, `levelCounts: [LogLevel: Int]`;
  `errorCount` sums `.error` and `.fatal`.
- `makeBuckets(entries:size:)` — floors each timestamp to a multiple of
  `configuration.bucketSize` (Unix epoch seconds) and counts events per window;
  entries without timestamps are ignored.
- `AnalysisReport` — plain `Sendable` value carrying `files`, `totalRecords`,
  `parsedEntries`, `skippedRecords`, `timeRange`, `levelCounts`, `templates`
  (top `topCount`), `sources` (top `topCount`), `busiestBuckets` (top 3 by
  count), `anomalies`, `configuration`, and `notes`.
- `Analyzer`:
  - `analyze(sources:)` parses each `InputSource` with the matching parser and
    passes `files: sources.map(\.displayName)` to `analyze(parseResult:files:)`.
  - `analyze(parseResult:files:)` applies the three filters in order
    (`minLevel`, `contains`, `exclude`), builds buckets, level counts, ranked
    templates/sources (ties broken alphabetically), time range, and
    `DetectionContext`, then runs `DetectorRegistry.all`.
  - Findings are sorted by severity rank (critical first), then timestamp
    (nil = `.distantPast`), then title.
  - `makeNotes(...)` records active filters with exclusion counts, empty input,
    missing timestamps (time-based detectors skipped), and skipped records.

### `Statistics.swift`
**Purpose**: Empty placeholder file (descriptive statistics code removed).

- Only comments remain describing the removal of mean/median/std dev/percentile
  and time-bucket helpers. Robust statistics now live in
  `Detectors/AnomalyDetector.swift`, and bucket construction lives in
  `Analysis.swift`.

### `ReportRenderer.swift`
**Purpose**: Presentation of `AnalysisReport` in two formats.

- `ANSI` and `Colorizer` — ANSI escape codes and conditional wrapping for
  `--color` / `--no-color`.
- `TextReportRenderer` — section-based report: **SUMMARY** (file list, record
  counts, time range, duration, active level/message/exclude filters),
  **LEVEL BREAKDOWN** table (level, count, share), **TOP MESSAGE TEMPLATES**
  (template, count, max level), **TOP SOURCES** (source, events), **ANOMALIES**
  with detector/evidence/location, and **NOTES**. Helpers: `section`, `row`,
  `dateString` (UTC `yyyy-MM-dd HH:mm:ss 'UTC'`), `table`, `percent`,
  `durationString`, `shortened` (truncates with `…`).
- `JSONReportRenderer` — stable pretty-printed, sorted-key JSON using
  `.iso8601` dates. Top-level keys: `summary`, `timeRange`, `levels`,
  `topTemplates`, `topSources`, `anomalies`, `notes`. `summary` contains
  `inputFiles`, `recordsProcessed`, `parsedRecords`, `skippedRecords`,
  `minLevel`, `contains`, `exclude`. `timeRange` is `null` when no timestamps
  exist; otherwise `start`, `end`, `durationSeconds`.
- Contains an unused private `Bucket` encoding struct (leftover from an older
  report format).

---

## Anomaly Detectors (`Sources/loganalyzer/Detectors/`)

### `AnomalyDetector.swift`
**Purpose**: Shared detector infrastructure and helper functions.

- `DetectionContext` — the only data detectors receive: `entries`, `buckets`,
  `templates`, `configuration`.
- `robustScale(_:)` — median of absolute deviations from the median, scaled by
  `1.4826` (MAD); falls back to mean absolute deviation `* 1.2533` when MAD is
  zero (e.g. a mostly constant series).
- `zScore(_:median:scale:)` — `(value - median) / scale`, `nil` when scale is 0.
- `AnomalyDetector` protocol — `name: String` and `detect(in:) -> [Anomaly]`.
- `DetectorRegistry.all` — `[VolumeDetector(), ErrorRateDetector(),
  RareErrorDetector(), GapDetector()]`; registering a new detector here
  automatically includes it in reports.
- Shared formatting helpers: `fmt`, `percent`, `durationString`, `shortened`.

### `VolumeDetector.swift`
**Purpose**: Flags unusual floods or drops in events per time bucket.

- Needs at least 5 buckets. Compares each bucket count to the median using
  `robustScale` and requires `|delta| >= max(2, minBucketEvents)` plus
  `|z| >= sensitivity`.
- `"Volume spike"` / `"Volume drop"`; `critical` when
  `|z| >= 2 * sensitivity`, otherwise `warning`. Limited to 10 findings.

### `ErrorRateDetector.swift`
**Purpose**: Flags buckets where the share of `.error`/`.fatal` events jumps.

- Ignores sparse buckets (`count < max(2, minBucketEvents)`) and requires at
  least 5 eligible buckets.
- Baseline is median error rate; threshold is
  `clamp(median + sensitivity * robustScale, 0.25, 1.0)` and a bucket must also
  have `errorCount >= 2`.
- `"Error rate spike"`; `critical` when the error rate is at least 50%.
  Limited to 10 findings.

### `RareErrorDetector.swift`
**Purpose**: Surfaces one-off error/fatal message signatures.

- Runs only when there are at least `max(3, rareErrorMinimum)` `.error`/`.fatal`
  entries.
- Groups errors by `template` (so repeated IDs collapse into one signature) and
  reports templates seen exactly once, sorted by timestamp, with the message,
  source, line number and timestamp attached. `.fatal` is `critical`, `.error`
  is `warning`. Limited to 5 findings.

### `GapDetector.swift`
**Purpose**: Detects unexpectedly long periods with no log activity.

- Requires at least 10 timestamped entries; computes gaps between consecutive
  sorted timestamps and their robust baseline.
- Threshold is `max(bucketSize * minGapBuckets, median + sensitivity * scale)`,
  so changing `--bucket` also affects gap detection.
- `"Log silence"` finding with the gap and typical gap in human-readable
  durations; `critical` when the gap is at least 3x threshold. Limited to 10
  findings.

---

## Project & Support Files

| File | Purpose |
| --- | --- |
| `Package.swift` | SwiftPM manifest (tools version 6.3, Swift 6 language mode); declares the `loganalyzer` executable target and `loganalyzerTests` test target with no external dependencies. |
| `Tests/loganalyzerTests/loganalyzerTests.swift` | Swift Testing suite (11 tests): text parsing, JSON Lines parsing, `--level`, `--contains` and `--exclude` filtering, CLI parsing/validation for `--contains`, `--exclude` and `--bucket`, volume and error-rate spikes, and bucket-size effect on detection. |
| `README.md` | User documentation: quick start, reported sections, detector table, supported input shapes, code layout, and test command. |
| `readfiles.md` | This file reference guide. |
| `logs.log` | 33-line sample Minecraft server log used for manual smoke tests. |
| `LICENSE.txt` | Apache License 2.0. |
| `.swift-version` | Pinned Swift toolchain version (`6.4.4`). |
| `.gitignore` | Ignores `.build/`, `Packages/`, `DerivedData/`, `xcuserdata/`, and `.DS_Store`. |
| `.vscode/launch.json` | VS Code debug launch configurations for Debug and Release builds. |

---

## Extending the Tool

- **Add a CLI option**: add the field to `Options` in `CLI.swift`, handle it in
  `CLI.parse` and `CLI.usage`, pass it into `AnalysisConfiguration` in
  `Models.swift`, and consume it in `Analyzer` or a detector. If the report
  should show it, add a row in `TextReportRenderer` and a key in
  `JSONReportRenderer.Document`/`Summary`.
- **Add a filter**: apply it in `Analyzer.analyze(parseResult:files:)` after the
  existing filters, track the excluded count, and add a note in `makeNotes`.
- **Add a detector**: create a file in `Sources/loganalyzer/Detectors/`
  implementing `AnomalyDetector` (`name` and `detect(in:)`), add it to
  `DetectorRegistry.all`, and add a test in `Tests/loganalyzerTests/`. No other
  files need to change.
- **Add an input format**: implement `LogParser`, extend
  `InputCollector.supportedExtensions` if a new extension is needed, and teach
  `ParserFactory.parser(for:)` when to select it.

## Building, Running, and Testing

```bash
swift build                                                     # build the executable
swift run loganalyzer app.log                                   # readable text report
swift run loganalyzer --bucket 30 /var/log/myapp                # 30-second windows
swift run loganalyzer --level error --format json app.log       # only errors, as JSON
swift run loganalyzer --contains timeout --exclude healthcheck app.log
cat events.json | swift run loganalyzer - --format json         # pipe stdin
swift run loganalyzer --output report.txt --fail-on-anomaly logs/
swift test                                                      # run the 11 tests
```
