import Foundation

/// Turns a concrete message into a reusable "shape". Grouping by shape is
/// what lets the analyzer find a flood of 500 different IDs as one event.
enum MessageNormalizer {
    private struct Patterns: @unchecked Sendable {
        let uuid: Regex
        let ip: Regex
        let hex: Regex
        let quoted: Regex
        let number: Regex
    }

    private static let patterns: Patterns = {
        // These are fixed literals; failure would be a programming error.
        Patterns(
            uuid: try! Regex(#"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"#),
            ip: try! Regex(#"\b\d{1,3}(?:\.\d{1,3}){3}\b"#),
            hex: try! Regex(#"\b0x[0-9a-fA-F]+\b"#),
            quoted: try! Regex(#""[^"]*"|'[^']*'"#),
            number: try! Regex(#"\b\d+(?:\.\d+)?\b"#)
        )
    }()

    static func template(for message: String) -> String {
        var result = patterns.uuid.replacing(in: message, with: "<id>")
        result = patterns.ip.replacing(in: result, with: "<ip>")
        result = patterns.hex.replacing(in: result, with: "<id>")
        result = patterns.quoted.replacing(in: result, with: "<value>")
        result = patterns.number.replacing(in: result, with: "<n>")
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
