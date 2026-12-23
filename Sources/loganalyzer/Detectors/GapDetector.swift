import Foundation

/// Finds unusually long periods with no log activity at all. This is useful
/// for detecting a crashed collector or a stalled service.
struct GapDetector: AnomalyDetector {
    let name = "Silence gap"

    func detect(in context: DetectionContext) -> [Anomaly] {
        let times = context.entries.compactMap(\.timestamp).sorted()
        guard times.count >= 10 else { return [] }

        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
        let median = gaps.sorted()[gaps.count / 2]
        let scale = robustScale(gaps)
        let threshold = max(
            context.configuration.bucketSize * context.configuration.minGapBuckets,
            median + context.configuration.sensitivity * scale
        )

        let findings = zip(times, times.dropFirst()).compactMap { start, end -> Anomaly? in
            let gap = end.timeIntervalSince(start)
            guard gap > 0, gap >= threshold else { return nil }
            return Anomaly(
                detector: name,
                severity: gap >= threshold * 3 ? .critical : .warning,
                title: "Log silence",
                detail: "No entries for \(durationString(gap)) "
                    + "(typical gap \(durationString(median))).",
                timestamp: start
            )
        }
        return Array(findings.prefix(10))
    }
}
