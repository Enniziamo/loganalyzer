import Foundation

/// A small number of errors is normal in most systems; a sudden change in
/// the *fraction* of failed events is not. Sparse buckets are ignored.
struct ErrorRateDetector: AnomalyDetector {
    let name = "Error rate"

    func detect(in context: DetectionContext) -> [Anomaly] {
        let minimum = max(2, context.configuration.minBucketEvents)
        let eligible = context.buckets.filter { $0.count >= minimum }
        guard eligible.count >= 5 else { return [] }

        let errorRates = eligible.map { Double($0.errorCount) / Double($0.count) }
        let sorted = errorRates.sorted()
        let median = sorted[sorted.count / 2]
        let scale = robustScale(errorRates)
        let threshold = min(
            1.0,
            max(0.25, median + context.configuration.sensitivity * scale)
        )

        let findings = eligible.compactMap { bucket -> Anomaly? in
            guard bucket.errorCount >= 2, Double(bucket.errorCount) / Double(bucket.count) >= threshold else { return nil }
            let errorRate = Double(bucket.errorCount) / Double(bucket.count)
            let z = zScore(errorRate, median: median, scale: scale) ?? 0
            return Anomaly(
                detector: name,
                severity: errorRate >= 0.5 ? .critical : .warning,
                title: "Error rate spike",
                detail: "\(bucket.errorCount)/\(bucket.count) failed (\(percent(errorRate))) "
                    + "vs baseline \(percent(median)) (robust z \(fmt(z))).",
                timestamp: bucket.start
            )
        }
        return Array(findings.prefix(10))
    }
}
