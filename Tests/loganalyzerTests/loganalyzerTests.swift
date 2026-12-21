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

@Test func descriptiveStatisticsUseInterpolatedPercentiles() {
    let stats = [2.0, 4.0, 4.0, 4.0, 5.0, 5.0, 7.0, 9.0].statistics

    #expect(stats.count == 8)
    #expect(stats.mean == 5.0)
    #expect(stats.median == 4.5)
    #expect(stats.percentile(0.5) == 4.5)
    #expect(stats.max == 9.0)
    #expect(stats.scaledMAD > 0)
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
    #expect(report.bucketStats.max == 60)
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
