import Foundation

/// A small number of errors is normal in most systems; a sudden change in
/// the *fraction* of failed events is not. Sparse buckets are ignored.
struct ErrorRateDetector: AnomalyDetector {
    let name = "Error rate"

    func detect(in context: DetectionContext) -> [Anomaly] {
        let minimum = max(2, context.configuration.minBucketEvents)
        let eligible = context.buckets.filter { $0.count >= minimum }
        guard eligible.count >= 5 else { return [] }

        let stats = eligible.map(\.errorRate).statistics
        let threshold = min(
            1.0,
            max(0.25, stats.median + context.configuration.sensitivity * RobustScale.baseline(stats))
        )

        let findings = eligible.compactMap { bucket -> Anomaly? in
            guard bucket.errorCount >= 2, bucket.errorRate >= threshold else { return nil }
            let z = RobustScale.zScore(bucket.errorRate, stats) ?? 0
            return Anomaly(
                detector: name,
                severity: bucket.errorRate >= 0.5 ? .critical : .warning,
                title: "Error rate spike",
                detail: "\(bucket.errorCount)/\(bucket.count) failed (\(percent(bucket.errorRate))) "
                    + "vs baseline \(percent(stats.median)) (robust z \(fmt(z))).",
                timestamp: bucket.start
            )
        }
        return Array(findings.prefix(10))
    }
}
