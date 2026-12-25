import Foundation

/// Everything a detector is allowed to look at. Keeping this narrow means
/// each detector stays small and can be tested in isolation.
struct DetectionContext: Sendable {
    let entries: [LogEntry]
    let buckets: [TimeBucket]
    let templates: [TemplateSummary]
    let configuration: AnalysisConfiguration
}

/// Simple robust scale computation using median and MAD.
/// Falls back to mean absolute deviation when MAD is zero (e.g. mostly-constant series).
func robustScale(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let median = sorted[sorted.count / 2]
    let deviations = values.map { abs($0 - median) }
    let mad = deviations.sorted()[deviations.count / 2]
    if mad > 0 {
        return mad * 1.4826
    }
    let meanAbsDev = deviations.reduce(0, +) / Double(deviations.count)
    return meanAbsDev * 1.2533
}

/// Compute a robust z-score: (value - median) / scale
func zScore(_ value: Double, median: Double, scale: Double) -> Double? {
    guard scale > 0 else { return nil }
    return (value - median) / scale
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
