import Foundation

/// Errors that have never happened before often matter more than the ten
/// thousandth repeated timeout. Only runs when there is a meaningful number
/// of errors overall, so ordinary one-off failures stay quiet.
struct RareErrorDetector: AnomalyDetector {
    let name = "Rare error"

    func detect(in context: DetectionContext) -> [Anomaly] {
        let errors = context.entries.filter { $0.level == .error || $0.level == .fatal }
        guard errors.count >= max(3, context.configuration.rareErrorMinimum) else { return [] }

        let groups = Dictionary(grouping: errors, by: \.template)
        let oneOffs = groups
            .filter { $0.value.count == 1 }
            .sorted { lhs, rhs in
                let left = lhs.value[0].timestamp ?? .distantPast
                let right = rhs.value[0].timestamp ?? .distantPast
                return left < right
            }

        return oneOffs.prefix(5).map { _, entries in
            let entry = entries[0]
            return Anomaly(
                detector: name,
                severity: entry.level == .fatal ? .critical : .warning,
                title: "One-off \(entry.level.label.lowercased()) signature",
                detail: shortened(entry.message),
                timestamp: entry.timestamp,
                source: entry.source,
                lineNumber: entry.lineNumber
            )
        }
    }
}
