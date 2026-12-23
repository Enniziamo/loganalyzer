import Foundation

/// Compares each time bucket with the typical volume. It flags both floods
/// and unusual silence, using median + MAD so the spike itself does not
/// raise the baseline.
struct VolumeDetector: AnomalyDetector {
    let name = "Volume"

    func detect(in context: DetectionContext) -> [Anomaly] {
        let counts = context.buckets.map { Double($0.count) }
        guard counts.count >= 5 else { return [] }

        let sorted = counts.sorted()
        let median = sorted[sorted.count / 2]
        let scale = robustScale(counts)
        let minimumDelta = Double(max(2, context.configuration.minBucketEvents))

        let findings = context.buckets.compactMap { bucket -> Anomaly? in
            let delta = Double(bucket.count) - median
            guard abs(delta) >= minimumDelta,
                  let z = zScore(Double(bucket.count), median: median, scale: scale),
                  abs(z) >= context.configuration.sensitivity else { return nil }

            return Anomaly(
                detector: name,
                severity: abs(z) >= context.configuration.sensitivity * 2 ? .critical : .warning,
                title: delta > 0 ? "Volume spike" : "Volume drop",
                detail: "\(bucket.count) events vs baseline \(fmt(median)) "
                    + "(robust z \(fmt(z))).",
                timestamp: bucket.start
            )
        }
        return Array(findings.prefix(10))
    }
}
