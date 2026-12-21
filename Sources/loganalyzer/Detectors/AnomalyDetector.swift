import Foundation

/// Everything a detector is allowed to look at. Keeping this narrow means
/// each detector stays small and can be tested in isolation.
struct DetectionContext: Sendable {
    let entries: [LogEntry]
    let buckets: [TimeBucket]
    let templates: [TemplateSummary]
    let configuration: AnalysisConfiguration
}

protocol AnomalyDetector: Sendable {
    var name: String { get }
    func detect(in context: DetectionContext) -> [Anomaly]
}

/// Add a new detector here and it is automatically included in reports.
enum DetectorRegistry {
    static let all: [any AnomalyDetector] = [
        VolumeDetector(),
        ErrorRateDetector(),
        RareErrorDetector(),
        GapDetector()
    ]
}

/// Shared numeric helpers used by more than one detector.
enum RobustScale {
    /// Prefer MAD; fall back to standard deviation for very regular data.
    static func baseline(_ stats: DescriptiveStats) -> Double {
        stats.scaledMAD > 0 ? stats.scaledMAD : stats.standardDeviation
    }

    static func zScore(_ value: Double, _ stats: DescriptiveStats) -> Double? {
        let scale = baseline(stats)
        guard scale > 0 else { return nil }
        return (value - stats.median) / scale
    }
}

func fmt(_ value: Double) -> String {
    if abs(value) >= 100 { return String(format: "%.0f", value) }
    if abs(value) >= 10 { return String(format: "%.1f", value) }
    return String(format: "%.2f", value)
}

func percent(_ fraction: Double) -> String {
    String(format: "%.0f%%", fraction * 100)
}

func durationString(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total)s" }
    if total < 3_600 { return "\(total / 60)m \(total % 60)s" }
    return "\(total / 3_600)h \((total % 3_600) / 60)m"
}

func shortened(_ text: String, limit: Int = 120) -> String {
    text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
}
