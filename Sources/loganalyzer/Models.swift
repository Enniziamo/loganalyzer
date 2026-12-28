import Foundation

// MARK: - Log records

/// The single, normalised record that every parser produces and every
/// detector consumes. Parsers never leak their file format into the rest
/// of the program.
struct LogEntry: Sendable, Equatable {
    let source: String
    let lineNumber: Int
    let timestamp: Date?
    let level: LogLevel
    let message: String
    /// Message with volatile values (numbers, IDs, IPs...) replaced by
    /// placeholders. Used to group repeated events.
    let template: String
    /// Extra key/value data found in the line or JSON object.
    let fields: [String: String]
}

/// Severity order matters: `unknown` sorts below everything else so that
/// unparsable levels never trigger severity-based detections.
enum LogLevel: String, Sendable, CaseIterable {
    case trace
    case debug
    case info
    case notice
    case warn
    case error
    case fatal
    case unknown

    var severity: Int {
        switch self {
        case .unknown: return -1
        case .trace: return 0
        case .debug: return 1
        case .info: return 2
        case .notice: return 3
        case .warn: return 4
        case .error: return 5
        case .fatal: return 6
        }
    }

    var label: String { rawValue.uppercased() }

    /// Accepts the common spellings used by different logging systems.
    static func parse(_ token: String) -> LogLevel {
        switch token.lowercased() {
        case "trace": return .trace
        case "debug": return .debug
        case "info", "information", "informational": return .info
        case "notice": return .notice
        case "warn", "warning": return .warn
        case "error", "err", "e": return .error
        case "fatal", "critical", "crit", "panic", "emerg", "emergency", "severe":
            return .fatal
        default: return .unknown
        }
    }
}

/// A repeated message shape, with the most severe example kept for context.
struct TemplateSummary: Sendable {
    let template: String
    var count: Int
    var highestLevel: LogLevel
    var sample: LogEntry
}

// MARK: - Findings

/// One explainable anomaly. Detectors always include the evidence needed
/// for a human to decide whether it is real.
struct Anomaly: Sendable, Equatable {
    enum Severity: String, Sendable, CaseIterable {
        case warning
        case critical

        var rank: Int { self == .critical ? 2 : 1 }
    }

    let detector: String
    let severity: Severity
    let title: String
    let detail: String
    let timestamp: Date?
    let source: String?
    let lineNumber: Int?

    init(
        detector: String,
        severity: Severity,
        title: String,
        detail: String,
        timestamp: Date? = nil,
        source: String? = nil,
        lineNumber: Int? = nil
    ) {
        self.detector = detector
        self.severity = severity
        self.title = title
        self.detail = detail
        self.timestamp = timestamp
        self.source = source
        self.lineNumber = lineNumber
    }
}

// MARK: - Tunables

/// Every threshold lives here. Adjust a default or expose a new CLI flag
/// without touching detector logic.
struct AnalysisConfiguration: Sendable {
    /// Width of a time window used for rate statistics.
    var bucketSize: TimeInterval = 60
    /// Robust z-score (median + MAD based) needed to call something unusual.
    var sensitivity: Double = 3.5
    /// Ignore sparse windows: too few events for a meaningful rate.
    var minBucketEvents: Int = 5
    /// Number of rows in the "top templates" and "top sources" tables.
    var topCount: Int = 10
    /// A gap must be at least this many buckets long to be suspicious.
    var minGapBuckets: Double = 5
    /// Minimum error/fatal events before rare signatures are reported.
    var rareErrorMinimum: Int = 5
    /// Only include records at or above this level. `nil` keeps all records.
    var minLevel: LogLevel? = nil
    /// Only include records whose message contains this text (case-insensitive).
    /// `nil` keeps all records.
    var contains: String? = nil
    /// Exclude records whose message contains this text (case-insensitive).
    /// `nil` excludes nothing.
    var exclude: String? = nil
}
