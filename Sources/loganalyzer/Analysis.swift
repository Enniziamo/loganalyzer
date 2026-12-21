import Foundation

/// Everything the renderer needs. The report is a plain value, which makes
/// it easy to render as text, JSON, or in a future UI.
struct AnalysisReport: Sendable {
    let files: [String]
    let totalRecords: Int
    let parsedEntries: Int
    let skippedRecords: Int
    let timeRange: ClosedRange<Date>?
    let levelCounts: [LogLevel: Int]
    let bucketStats: DescriptiveStats
    let interArrivalStats: DescriptiveStats
    let templates: [TemplateSummary]
    let sources: [(name: String, count: Int)]
    let busiestBuckets: [TimeBucket]
    let anomalies: [Anomaly]
    /// Kept in the report so readers can see the thresholds that were used.
    let configuration: AnalysisConfiguration
    let notes: [String]
}

/// Runs parsing, statistics and detectors in that order. To add a new
/// statistic, compute it here and add a field to `AnalysisReport`.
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
        let entries = parseResult.entries
        let buckets = makeBuckets(entries: entries, size: configuration.bucketSize)
        let gaps = interArrivals(in: entries)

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
            bucketStats: buckets.map { Double($0.count) }.statistics,
            interArrivalStats: gaps.statistics,
            templates: Array(templates.prefix(configuration.topCount)),
            sources: Array(sources.prefix(configuration.topCount)),
            busiestBuckets: Array(buckets.sorted { $0.count > $1.count }.prefix(3)),
            anomalies: anomalies,
            configuration: configuration,
            notes: makeNotes(
                entries: entries,
                buckets: buckets,
                skipped: parseResult.skippedRecords
            )
        )
    }

    private func makeNotes(
        entries: [LogEntry],
        buckets: [TimeBucket],
        skipped: Int
    ) -> [String] {
        var notes: [String] = []
        if entries.isEmpty {
            notes.append("No log records were found in the input.")
        } else if !entries.contains(where: { $0.timestamp != nil }) {
            notes.append("No timestamps found: time-based detectors were skipped.")
        } else if buckets.count < 5 {
            notes.append(
                "Time-based detectors need at least 5 populated time buckets "
                    + "(found \(buckets.count))."
            )
        }
        if skipped > 0 {
            notes.append("Skipped \(skipped) empty or malformed record(s).")
        }
        return notes
    }
}
