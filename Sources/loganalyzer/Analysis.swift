import Foundation

/// A simple time bucket for counting events per window.
struct TimeBucket: Sendable, Equatable {
    let start: Date
    var count: Int
    var levelCounts: [LogLevel: Int]

    var errorCount: Int {
        (levelCounts[.error] ?? 0) + (levelCounts[.fatal] ?? 0)
    }
}

/// Everything the renderer needs. The report is a plain value, which makes
/// it easy to render as text, JSON, or in a future UI.
struct AnalysisReport: Sendable {
    let files: [String]
    let totalRecords: Int
    let parsedEntries: Int
    let skippedRecords: Int
    let timeRange: ClosedRange<Date>?
    let levelCounts: [LogLevel: Int]
    let templates: [TemplateSummary]
    let sources: [(name: String, count: Int)]
    let busiestBuckets: [TimeBucket]
    let anomalies: [Anomaly]
    /// Kept in the report so readers can see the thresholds that were used.
    let configuration: AnalysisConfiguration
    let notes: [String]
}

private func makeBuckets(entries: [LogEntry], size: TimeInterval) -> [TimeBucket] {
    guard size > 0 else { return [] }
    var buckets: [TimeInterval: TimeBucket] = [:]

    for entry in entries {
        guard let timestamp = entry.timestamp else { continue }
        let start = floor(timestamp.timeIntervalSince1970 / size) * size
        var bucket = buckets[start] ?? TimeBucket(
            start: Date(timeIntervalSince1970: start),
            count: 0,
            levelCounts: [:]
        )
        bucket.count += 1
        bucket.levelCounts[entry.level, default: 0] += 1
        buckets[start] = bucket
    }

    return buckets.values.sorted { $0.start < $1.start }
}

/// Runs parsing and detectors in that order.
struct Analyzer {
    var configuration: AnalysisConfiguration

    func analyze(sources: [InputSource]) -> AnalysisReport {
        var parsed = ParseResult()
        for source in sources {
            let parser = ParserFactory.parser(for: source.displayName)
            parsed.merge(
                parser.parse(
                    text: source.text,
                    source: source.url?.lastPathComponent ?? source.displayName
                )
            )
        }
        return analyze(
            parseResult: parsed,
            files: sources.map(\.displayName)
        )
    }

    func analyze(parseResult: ParseResult, files: [String]) -> AnalysisReport {
        let levelMatched: [LogEntry]
        let levelFilteredOut: Int
        if let minLevel = configuration.minLevel {
            levelMatched = parseResult.entries.filter { $0.level.severity >= minLevel.severity }
            levelFilteredOut = parseResult.entries.count - levelMatched.count
        } else {
            levelMatched = parseResult.entries
            levelFilteredOut = 0
        }

        let containsMatched: [LogEntry]
        let containsFilteredOut: Int
        if let needle = configuration.contains {
            containsMatched = levelMatched.filter { $0.message.range(of: needle, options: .caseInsensitive) != nil }
            containsFilteredOut = levelMatched.count - containsMatched.count
        } else {
            containsMatched = levelMatched
            containsFilteredOut = 0
        }

        let entries: [LogEntry]
        let excludeFilteredOut: Int
        if let needle = configuration.exclude {
            entries = containsMatched.filter { $0.message.range(of: needle, options: .caseInsensitive) == nil }
            excludeFilteredOut = containsMatched.count - entries.count
        } else {
            entries = containsMatched
            excludeFilteredOut = 0
        }
        let buckets = makeBuckets(entries: entries, size: configuration.bucketSize)

        let levelCounts = entries.reduce(into: [LogLevel: Int]()) { counts, entry in
            counts[entry.level, default: 0] += 1
        }

        let groupedTemplates = Dictionary(grouping: entries, by: \.template)
        var rankedTemplates = groupedTemplates.map { template, group -> TemplateSummary in
            TemplateSummary(
                template: template,
                count: group.count,
                highestLevel: group.map(\.level).max { $0.severity < $1.severity } ?? .unknown,
                sample: group[0]
            )
        }
        rankedTemplates.sort {
            $0.count == $1.count ? $0.template < $1.template : $0.count > $1.count
        }
        let templates = rankedTemplates

        let groupedSources = Dictionary(grouping: entries, by: \.source)
        var rankedSources = groupedSources.map { (name: $0.key, count: $0.value.count) }
        rankedSources.sort {
            $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count
        }
        let sources = rankedSources

        let times = entries.compactMap(\.timestamp)
        let timeRange = times.isEmpty ? nil : (times.min()!...times.max()!)

        let context = DetectionContext(
            entries: entries,
            buckets: buckets,
            templates: templates,
            configuration: configuration
        )
        let anomalies = DetectorRegistry.all
            .flatMap { $0.detect(in: context) }
            .sorted { lhs, rhs in
                if lhs.severity != rhs.severity { return lhs.severity.rank > rhs.severity.rank }
                let left = lhs.timestamp ?? .distantPast
                let right = rhs.timestamp ?? .distantPast
                if left != right { return left < right }
                return lhs.title < rhs.title
            }

        return AnalysisReport(
            files: files,
            totalRecords: parseResult.totalRecords,
            parsedEntries: entries.count,
            skippedRecords: parseResult.skippedRecords,
            timeRange: timeRange,
            levelCounts: levelCounts,
            templates: Array(templates.prefix(configuration.topCount)),
            sources: Array(sources.prefix(configuration.topCount)),
            busiestBuckets: Array(buckets.sorted { $0.count > $1.count }.prefix(3)),
            anomalies: anomalies,
            configuration: configuration,
            notes: makeNotes(
                entries: entries,
                skipped: parseResult.skippedRecords,
                levelFilteredOut: levelFilteredOut,
                containsFilteredOut: containsFilteredOut,
                excludeFilteredOut: excludeFilteredOut,
                minLevel: configuration.minLevel,
                contains: configuration.contains,
                exclude: configuration.exclude
            )
        )
    }

    private func makeNotes(
        entries: [LogEntry],
        skipped: Int,
        levelFilteredOut: Int,
        containsFilteredOut: Int,
        excludeFilteredOut: Int,
        minLevel: LogLevel?,
        contains: String?,
        exclude: String?
    ) -> [String] {
        var notes: [String] = []
        if let minLevel {
            notes.append("Filtered to records with level >= \(minLevel.label) (\(levelFilteredOut) record(s) excluded).")
        }
        if let contains {
            notes.append("Filtered to records whose message contains \"\(contains)\" (case-insensitive; \(containsFilteredOut) record(s) excluded).")
        }
        if let exclude {
            notes.append("Excluded records whose message contains \"\(exclude)\" (case-insensitive; \(excludeFilteredOut) record(s) excluded).")
        }
        if entries.isEmpty {
            notes.append("No log records were found in the input.")
        } else if !entries.contains(where: { $0.timestamp != nil }) {
            notes.append("No timestamps found: time-based detectors were skipped.")
        }
        if skipped > 0 {
            notes.append("Skipped \(skipped) empty or malformed record(s).")
        }
        return notes
    }
}
