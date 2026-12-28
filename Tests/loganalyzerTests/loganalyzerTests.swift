import Foundation
import Testing
@testable import loganalyzer

private func entry(
    at seconds: Int,
    level: LogLevel = .info,
    message: String = "heartbeat"
) -> LogEntry {
    LogEntry(
        source: "test.log",
        lineNumber: seconds,
        timestamp: Date(timeIntervalSince1970: TimeInterval(seconds)),
        level: level,
        message: message,
        template: message,
        fields: [:]
    )
}

@Test func textParserExtractsTimeLevelFieldsAndTemplate() {
    let line = "2026-01-02T03:04:05Z ERROR Database timeout user=42 ip=10.0.0.1"
    let parsed = TextLogParser().parse(text: line, source: "app.log")

    #expect(parsed.entries.count == 1)
    #expect(parsed.totalRecords == 1)
    let record = parsed.entries[0]
    #expect(record.timestamp != nil)
    #expect(record.level == .error)
    #expect(record.fields["user"] == "42")
    #expect(record.fields["ip"] == "10.0.0.1")
    #expect(record.message.contains("Database timeout"))
    #expect(!record.message.contains("ERROR"))
    #expect(record.template.contains("<n>"))
    #expect(record.template.contains("<ip>"))
}

@Test func jsonParserReadsJsonLines() {
    let text = """
    {"timestamp":"2026-01-02T03:04:05Z","level":"warn","message":"Slow query","duration_ms":900}
    {"time":1767327845,"severity":"error","msg":"Broke","service":"api"}
    """
    let parsed = JSONLogParser().parse(text: text, source: "events.json")

    #expect(parsed.entries.count == 2)
    #expect(parsed.entries[0].level == .warn)
    #expect(parsed.entries[0].fields["duration_ms"] == "900")
    #expect(parsed.entries[1].level == .error)
    #expect(parsed.entries[1].timestamp != nil)
    #expect(parsed.entries[1].fields["service"] == "api")
}

@Test func analyzerFiltersByMinimumLevel() {
    let text = """
    2026-01-02T03:04:05Z INFO all good
    2026-01-02T03:04:06Z WARN getting warm
    2026-01-02T03:04:07Z ERROR boom
    """
    let parsed = TextLogParser().parse(text: text, source: "app.log")
    let report = Analyzer(configuration: AnalysisConfiguration(minLevel: .warn))
        .analyze(parseResult: parsed, files: ["app.log"])

    #expect(report.parsedEntries == 2)
    #expect(report.levelCounts[.info] == nil)
    #expect(report.levelCounts[.warn] == 1)
    #expect(report.levelCounts[.error] == 1)
    #expect(report.notes.contains { $0.contains("Filtered to records with level >= WARN") })
}

@Test func analyzerFiltersByMessageSubstring() {
    let text = """
    2026-01-02T03:04:05Z INFO Database timeout on primary
    2026-01-02T03:04:06Z WARN database connection reset
    2026-01-02T03:04:07Z ERROR Request failed
    """
    let parsed = TextLogParser().parse(text: text, source: "app.log")
    let config = AnalysisConfiguration(minLevel: .warn, contains: "DATABASE")
    let report = Analyzer(configuration: config)
        .analyze(parseResult: parsed, files: ["app.log"])

    #expect(report.parsedEntries == 1)
    #expect(report.levelCounts[.warn] == 1)
    #expect(report.levelCounts[.info] == nil)
    #expect(report.levelCounts[.error] == nil)
    #expect(report.configuration.contains == "DATABASE")
    #expect(report.notes.contains { $0.contains("Filtered to records with level >= WARN (1 record(s) excluded)") })
    #expect(report.notes.contains { $0.contains("contains \"DATABASE\"") && $0.contains("1 record(s) excluded") })
}

@Test func cliParsesContainsFilter() throws {
    let options = try CLI.parse(["--contains", "timeout", "--level=error", "app.log"])
    #expect(options.contains == "timeout")
    #expect(options.analysisConfiguration.contains == "timeout")
    #expect(options.minLevel == .error)
    #expect(options.paths == ["app.log"])

    let inline = try CLI.parse(["--contains=oom", "-"])
    #expect(inline.contains == "oom")

    #expect(throws: CLIError.self) { try CLI.parse(["--contains", "", "app.log"]) }
    #expect(throws: CLIError.self) { try CLI.parse(["--contains"]) }
}

@Test func analyzerExcludesMessageSubstring() {
    let text = """
    2026-01-02T03:04:05Z INFO Database timeout on primary
    2026-01-02T03:04:06Z WARN database connection reset
    2026-01-02T03:04:07Z ERROR Request failed
    """
    let parsed = TextLogParser().parse(text: text, source: "app.log")
    let config = AnalysisConfiguration(contains: "database", exclude: "reset")
    let report = Analyzer(configuration: config)
        .analyze(parseResult: parsed, files: ["app.log"])

    #expect(report.parsedEntries == 1)
    #expect(report.levelCounts[.info] == 1)
    #expect(report.levelCounts[.warn] == nil)
    #expect(report.configuration.exclude == "reset")
    #expect(report.notes.contains { $0.contains("contains \"database\"") && $0.contains("1 record(s) excluded") })
    #expect(report.notes.contains { $0.contains("Excluded records whose message contains \"reset\"") && $0.contains("1 record(s) excluded") })
}

@Test func cliParsesExcludeFilter() throws {
    let options = try CLI.parse(["--exclude", "healthcheck", "--level=info", "app.log"])
    #expect(options.exclude == "healthcheck")
    #expect(options.analysisConfiguration.exclude == "healthcheck")
    #expect(options.minLevel == .info)
    #expect(options.paths == ["app.log"])

    let inline = try CLI.parse(["--exclude=DEBUG", "-"])
    #expect(inline.exclude == "DEBUG")

    #expect(throws: CLIError.self) { try CLI.parse(["--exclude", "", "app.log"]) }
    #expect(throws: CLIError.self) { try CLI.parse(["--exclude"]) }
}

@Test func analyzerFlagsAVolumeSpike() {
    var entries: [LogEntry] = []
    for bucket in 0..<20 {
        for offset in 0..<5 {
            entries.append(entry(at: bucket * 60 + offset))
        }
    }
    for offset in 0..<60 {
        entries.append(entry(at: 20 * 60 + offset))
    }

    let report = Analyzer(configuration: AnalysisConfiguration())
        .analyze(parseResult: ParseResult(entries: entries), files: ["test.log"])

    #expect(report.anomalies.contains { $0.title == "Volume spike" })
}

@Test func analyzerFlagsAnErrorRateSpike() {
    var entries: [LogEntry] = []
    for bucket in 0..<10 {
        for offset in 0..<5 {
            entries.append(entry(at: bucket * 60 + offset))
        }
    }
    for bucket in 10..<12 {
        for offset in 0..<10 {
            entries.append(entry(at: bucket * 60 + offset, level: .error, message: "Request failed"))
        }
    }

    let report = Analyzer(configuration: AnalysisConfiguration())
        .analyze(parseResult: ParseResult(entries: entries), files: ["test.log"])

    #expect(report.anomalies.contains { $0.title == "Error rate spike" })
}

@Test func cliParsesBucketSize() throws {
    let options = try CLI.parse(["--bucket", "30", "--min-events=3", "app.log"])
    #expect(options.bucketSize == 30)
    #expect(options.analysisConfiguration.bucketSize == 30)
    #expect(options.minBucketEvents == 3)
    #expect(options.paths == ["app.log"])

    let inline = try CLI.parse(["--bucket=12.5", "-"])
    #expect(inline.bucketSize == 12.5)

    #expect(throws: CLIError.self) { try CLI.parse(["--bucket", "0", "app.log"]) }
    #expect(throws: CLIError.self) { try CLI.parse(["--bucket", "abc", "app.log"]) }
}

@Test func bucketSizeChangesTimeWindowDetection() {
    var entries: [LogEntry] = []
    for bucket in 0..<19 {
        entries.append(entry(at: bucket * 10, message: "heartbeat"))
    }
    for offset in 0..<20 {
        entries.append(entry(at: 190 + offset, message: "heartbeat"))
    }
    let parsed = ParseResult(entries: entries)

    let wide = Analyzer(configuration: AnalysisConfiguration(bucketSize: 60))
        .analyze(parseResult: parsed, files: ["test.log"])
    let narrow = Analyzer(configuration: AnalysisConfiguration(bucketSize: 10))
        .analyze(parseResult: parsed, files: ["test.log"])

    #expect(!wide.anomalies.contains { $0.title == "Volume spike" })
    #expect(narrow.anomalies.contains { $0.title == "Volume spike" })
    #expect(narrow.configuration.bucketSize == 10)
}
