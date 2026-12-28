# loganalyzer

A dependency-free Swift command-line tool that summarises logs, computes
statistics and flags anomalies. It reads `.json`, `.txt` and `.log` files.

## Quick start

```bash
swift build

# One file, readable report
swift run loganalyzer app.log

# A directory (searched recursively) with 30-second time windows
swift run loganalyzer --bucket 30 /var/log/myapp

# Machine-readable output, piped from another command
cat events.json | swift run loganalyzer - --format json

# Save a report and fail a CI job when something critical is found
swift run loganalyzer --output report.txt --fail-on-anomaly logs/

# Analyse only messages mentioning "timeout" (case-insensitive)
swift run loganalyzer --contains timeout app.log

# Ignore routine health-check noise (case-insensitive)
swift run loganalyzer --exclude healthcheck app.log
```

Run `swift run loganalyzer --help` for all options.

## What it reports

- Parsed/skipped record counts, input files, time range and duration
- Level breakdown (trace → fatal) with percentages
- Top message templates and top source files
- Ranked, explainable anomalies with detector name, evidence and location
- Notes describing filters applied, missing timestamps and skipped records

## Anomaly detectors

| Detector | What it catches |
| --- | --- |
| Volume | Unusual floods or drops in events per time window |
| Error rate | Windows where the share of error/fatal events jumps |
| Rare error | A one-off failure signature among otherwise repeated errors |
| Silence gap | Unexpectedly long periods with no log entries at all |

Detectors use median + MAD (a robust baseline), so a single spike does not
raise the baseline it is measured against. Thresholds are adjustable with
`--sensitivity`, `--bucket` and `--min-events`. Every finding includes the
numbers behind it; no black-box scoring.

## Supported input shapes

- **Text (`.txt`/`.log`):** ISO-8601, SQL-style, syslog and Unix timestamps;
  levels such as `INFO`, `[WARN]`, `ERROR`, `critical`; `key=value` fields.
  Anything unrecognised is still kept as the message.
- **JSON:** an array of objects, a single object, a wrapper object such as
  `{"logs": [...]}`, or JSON Lines. Common field names (`timestamp`, `time`,
  `level`, `severity`, `message`, `msg`, ...) are recognised case-insensitively.

## Code layout

Each file has one job, so changes stay local:

| File | Responsibility |
| --- | --- |
| `Models.swift` | Log records, levels, anomalies and tunables |
| `CLI.swift` | Argument parsing and help text |
| `InputCollector.swift` | Path/directory expansion and stdin |
| `LogParser.swift` | Parser protocol and format selection |
| `TextLogParser.swift` | Plain-text line parsing |
| `JSONLogParser.swift` | Structured and JSON Lines parsing |
| `MessageNormalizer.swift` | Message templates (normalises IDs/numbers) |
| `TimestampParser.swift` | Timestamp formats |
| `Analysis.swift` | Time buckets, filtering, report assembly and pipeline order |
| `Detectors/*.swift` | Shared detector helpers plus one anomaly detector per file |
| `ReportRenderer.swift` | Text and JSON output |
| `Regex.swift` | Small `NSRegularExpression` wrapper |
| `Statistics.swift` | Empty placeholder (code removed; see file comments) |

### Adding a detector

1. Create a file in `Sources/loganalyzer/Detectors/` implementing
   `AnomalyDetector` (`name` and `detect(in:)`).
2. Add it to `DetectorRegistry.all`.
3. Add a test in `Tests/loganalyzerTests/`.

No other files need to change.

## Tests

```bash
swift test
```
