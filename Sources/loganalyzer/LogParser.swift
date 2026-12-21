import Foundation

/// Result of reading one input. Counts are kept separately from entries so
/// the report can show how much of the input was skipped.
struct ParseResult: Sendable {
    var entries: [LogEntry] = []
    var totalRecords: Int = 0
    var skippedRecords: Int = 0

    mutating func merge(_ other: ParseResult) {
        entries.append(contentsOf: other.entries)
        totalRecords += other.totalRecords
        skippedRecords += other.skippedRecords
    }
}

/// Add a new format by implementing this protocol and teaching the factory
/// about its file extension. Nothing else in the program needs to change.
protocol LogParser: Sendable {
    func parse(text: String, source: String) -> ParseResult
}

enum ParserFactory {
    static func parser(for path: String) -> any LogParser {
        path.lowercased().hasSuffix(".json") ? JSONLogParser() : TextLogParser()
    }
}
