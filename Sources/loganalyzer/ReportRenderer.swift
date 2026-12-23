import Foundation

// MARK: - Shared presentation helpers

enum ANSI {
    static let bold = "\u{1b}[1m"
    static let dim = "\u{1b}[2m"
    static let red = "\u{1b}[31m"
    static let yellow = "\u{1b}[33m"
    static let green = "\u{1b}[32m"
    static let blue = "\u{1b}[34m"
    static let reset = "\u{1b}[0m"
}

struct Colorizer {
    let enabled: Bool

    func wrap(_ text: String, in code: String) -> String {
        enabled ? code + text + ANSI.reset : text
    }
}

// MARK: - Human-readable report

/// Section-based text report. Every section is built from plain strings so
/// it is trivial to add, remove or reorder information.
struct TextReportRenderer {
    let colorEnabled: Bool

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter
    }()

    func render(_ report: AnalysisReport) -> String {
        let color = Colorizer(enabled: colorEnabled)
        var lines: [String] = [""]
        lines.append(color.wrap(" LOG ANALYZER REPORT", in: ANSI.bold))
        lines.append(String(repeating: "=", count: 62))
        lines.append("")

        lines.append(section("SUMMARY", color: color))
        lines.append(row("Input files", "\(report.files.count)"))
        for file in report.files {
            lines.append(color.wrap("  - \(file)", in: ANSI.blue))
        }
        lines.append(row("Records processed", "\(report.totalRecords)"))
        lines.append(row("Parsed records", "\(report.parsedEntries)"))
        lines.append(row("Skipped records", "\(report.skippedRecords)"))
        if let range = report.timeRange {
            lines.append(row("Time range", color.wrap("\(dateString(range.lowerBound)) -> \(dateString(range.upperBound))", in: ANSI.blue)))
            lines.append(row("Duration", durationString(range.upperBound.timeIntervalSince(range.lowerBound))))
        }
        lines.append("")

        lines.append(section("LEVEL BREAKDOWN", color: color))
        let levelRows = LogLevel.allCases
            .filter { report.levelCounts[$0] != nil }
            .sorted { $0.severity > $1.severity }
            .map { level -> [String] in
                let count = report.levelCounts[level] ?? 0
                let share = report.parsedEntries == 0 ? 0 : Double(count) / Double(report.parsedEntries)
                let levelColor: String
                switch level {
                case .fatal, .error: levelColor = ANSI.red
                case .warn: levelColor = ANSI.yellow
                case .info: levelColor = ANSI.green
                case .debug, .trace: levelColor = ANSI.dim
                default: levelColor = ANSI.blue
                }
                return [color.wrap(level.label, in: levelColor), "\(count)", percent(share)]
            }
        lines.append(contentsOf: table(headers: ["LEVEL", "COUNT", "SHARE"], rows: levelRows))
        lines.append("")

        lines.append(section("STATISTICS", color: color))
        lines.append(row("Time bucket", "\(Int(report.configuration.bucketSize))s"))
        lines.append(row("Anomaly threshold", "robust z >= \(fmt(report.configuration.sensitivity))"))
        lines.append(row("Events per bucket", color.wrap("\(report.bucketStats.count)", in: ANSI.blue)))
        lines.append("Inter-arrival (seconds)")
        lines.append(contentsOf: statRows(report.interArrivalStats))
        if !report.busiestBuckets.isEmpty {
            lines.append("Busiest windows")
            let rows = report.busiestBuckets.map { [
                dateString($0.start),
                "\($0.count)",
                "\($0.errorCount)"
            ] }
            lines.append(contentsOf: table(headers: ["START", "EVENTS", "ERRORS"], rows: rows))
        }
        lines.append("")

        lines.append(section("TOP MESSAGE TEMPLATES", color: color))
        let templateRows = report.templates.map { [
            shortened($0.template, limit: 48),
            "\($0.count)",
            $0.highestLevel.label
        ] }
        if templateRows.isEmpty {
            lines.append("  (none)")
        } else {
            let maxLevelColor: String
            switch templateRows[0][2] {
            case "ERROR": maxLevelColor = ANSI.red
            case "WARN": maxLevelColor = ANSI.yellow
            case "INFO": maxLevelColor = ANSI.green
            case "FATAL": maxLevelColor = ANSI.red
            case "TRACE", "DEBUG": maxLevelColor = ANSI.dim
            default: maxLevelColor = ANSI.blue
            }
            let templateRowsWithColor = templateRows.map { row in
                [row[0], row[1], color.wrap(row[2], in: maxLevelColor)]
            }
            lines.append(contentsOf: table(headers: ["TEMPLATE", "COUNT", "MAX LEVEL"], rows: templateRowsWithColor))
        }
        lines.append("")

        lines.append(section("TOP SOURCES", color: color))
        let sourceRows = report.sources.map { source in
            [color.wrap(source.name, in: ANSI.blue), "\(source.count)"]
        }
        if sourceRows.isEmpty {
            lines.append("  (none)")
        } else {
            lines.append(contentsOf: table(headers: ["SOURCE", "EVENTS"], rows: sourceRows))
        }
        lines.append("")

        lines.append(section("ANOMALIES (\(report.anomalies.count))", color: color))
        if report.anomalies.isEmpty {
            lines.append(color.wrap("  No anomalies detected with the current thresholds.", in: ANSI.green))
        } else {
            for anomaly in report.anomalies {
                let marker = anomaly.severity == .critical ? "[CRITICAL]" : "[WARNING]"
                let code = anomaly.severity == .critical ? ANSI.red : ANSI.yellow
                lines.append(color.wrap("  \(marker) \(anomaly.title)", in: code))
                lines.append(color.wrap("    detector: \(anomaly.detector)", in: ANSI.dim))
                lines.append("    \(anomaly.detail)")
                var location: [String] = []
                if let timestamp = anomaly.timestamp { location.append(dateString(timestamp)) }
                if let source = anomaly.source { location.append(source) }
                if let line = anomaly.lineNumber { location.append("line \(line)") }
                if !location.isEmpty {
                    lines.append(color.wrap("    where: \(location.joined(separator: " | "))", in: ANSI.dim))
                }
            }
        }
        lines.append("")

        if !report.notes.isEmpty {
            lines.append(section("NOTES", color: color))
            for note in report.notes { lines.append("  - \(note)") }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: Small formatting helpers

    private func section(_ title: String, color: Colorizer) -> String {
        color.wrap(title, in: ANSI.bold)
    }

    private func row(_ label: String, _ value: String, width: Int = 20) -> String {
        "  \(label.padding(toLength: width, withPad: " ", startingAt: 0))\(value)"
    }

    private func dateString(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    private func statRows(_ stats: DescriptiveStats) -> [String] {
        [
            row("count", "\(stats.count)"),
            row("mean", fmt(stats.mean)),
            row("median", fmt(stats.median)),
            row("p95", fmt(stats.percentile(0.95))),
            row("std dev", fmt(stats.standardDeviation)),
            row("MAD", fmt(stats.medianAbsoluteDeviation)),
            row("min / max", "\(fmt(stats.min)) / \(fmt(stats.max))")
        ]
    }

    private func table(headers: [String], rows: [[String]]) -> [String] {
        let widths = headers.indices.map { index in
            let longest = rows.compactMap { $0.indices.contains(index) ? $0[index].count : nil }
            return min(60, max(headers[index].count, longest.max() ?? 0))
        }
        func render(_ cells: [String]) -> String {
            cells.enumerated().map { index, cell in
                cell.padding(toLength: widths[index], withPad: " ", startingAt: 0)
            }.joined(separator: "  ")
        }
        let divider = widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ")
        return ["  " + render(headers), "  " + divider] + rows.map { "  " + render($0) }
    }
}

// MARK: - Machine-readable report

/// Encodes the same report as stable JSON for dashboards and CI scripts.
struct JSONReportRenderer {
    func render(_ report: AnalysisReport) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let document = Document(
            summary: Summary(
                inputFiles: report.files,
                recordsProcessed: report.totalRecords,
                parsedRecords: report.parsedEntries,
                skippedRecords: report.skippedRecords
            ),
            timeRange: report.timeRange.map {
                TimeRange(start: $0.lowerBound, end: $0.upperBound, durationSeconds: $0.upperBound.timeIntervalSince($0.lowerBound))
            },
            statistics: Statistics(
                bucketSizeSeconds: report.configuration.bucketSize,
                sensitivity: report.configuration.sensitivity,
                eventsPerBucket: Numbers(stats: report.bucketStats),
                interArrivalSeconds: Numbers(stats: report.interArrivalStats),
                busiestBuckets: report.busiestBuckets.map {
                    Bucket(start: $0.start, events: $0.count, errors: $0.errorCount)
                }
            ),
            levels: Dictionary(uniqueKeysWithValues: report.levelCounts.map { ($0.key.label, $0.value) }),
            topTemplates: report.templates.map {
                Template(template: $0.template, count: $0.count, maxLevel: $0.highestLevel.label)
            },
            topSources: report.sources.map { Source(name: $0.name, count: $0.count) },
            anomalies: report.anomalies.map {
                Finding(
                    severity: $0.severity.rawValue,
                    detector: $0.detector,
                    title: $0.title,
                    detail: $0.detail,
                    timestamp: $0.timestamp,
                    source: $0.source,
                    lineNumber: $0.lineNumber
                )
            },
            notes: report.notes
        )

        guard let data = try? encoder.encode(document) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private struct Document: Encodable {
        let summary: Summary
        let timeRange: TimeRange?
        let statistics: Statistics
        let levels: [String: Int]
        let topTemplates: [Template]
        let topSources: [Source]
        let anomalies: [Finding]
        let notes: [String]
    }

    private struct Summary: Encodable {
        let inputFiles: [String]
        let recordsProcessed: Int
        let parsedRecords: Int
        let skippedRecords: Int
    }

    private struct TimeRange: Encodable {
        let start: Date
        let end: Date
        let durationSeconds: TimeInterval
    }

    private struct Statistics: Encodable {
        let bucketSizeSeconds: TimeInterval
        let sensitivity: Double
        let eventsPerBucket: Numbers
        let interArrivalSeconds: Numbers
        let busiestBuckets: [Bucket]
    }

    private struct Numbers: Encodable {
        let count: Int
        let min: Double
        let max: Double
        let mean: Double
        let median: Double
        let p95: Double
        let standardDeviation: Double
        let medianAbsoluteDeviation: Double

        init(stats: DescriptiveStats) {
            count = stats.count
            min = stats.min
            max = stats.max
            mean = stats.mean
            median = stats.median
            p95 = stats.percentile(0.95)
            standardDeviation = stats.standardDeviation
            medianAbsoluteDeviation = stats.medianAbsoluteDeviation
        }
    }

    private struct Bucket: Encodable {
        let start: Date
        let events: Int
        let errors: Int
    }

    private struct Template: Encodable {
        let template: String
        let count: Int
        let maxLevel: String
    }

    private struct Source: Encodable {
        let name: String
        let count: Int
    }

    private struct Finding: Encodable {
        let severity: String
        let detector: String
        let title: String
        let detail: String
        let timestamp: Date?
        let source: String?
        let lineNumber: Int?
    }
}
