import Foundation

/// Recognises the timestamp shapes normally found in text logs and JSON
/// fields. Unknown formats simply produce `nil`; parsing never fails a file.
enum TimestampParser {
    private struct Formats: @unchecked Sendable {
        let isoFraction: ISO8601DateFormatter
        let isoPlain: ISO8601DateFormatter
        let sql: [DateFormatter]
        let syslog: DateFormatter
    }

    private static let formats: Formats = {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        func fixedFormat(_ format: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            return formatter
        }

        return Formats(
            isoFraction: withFraction,
            isoPlain: plain,
            sql: [
                fixedFormat("yyyy-MM-dd HH:mm:ss.SSS"),
                fixedFormat("yyyy-MM-dd HH:mm:ss")
            ],
            syslog: fixedFormat("MMM d HH:mm:ss")
        )
    }()

    static func parse(_ candidate: String) -> Date? {
        let text = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Some loggers write 12:00:00,123 instead of 12:00:00.123.
        let normalised = text.contains(":")
            ? text.replacingOccurrences(of: ",", with: ".")
            : text

        if let date = formats.isoFraction.date(from: normalised)
            ?? formats.isoPlain.date(from: normalised) {
            return date
        }
        for formatter in formats.sql {
            if let date = formatter.date(from: normalised) { return date }
        }
        if let date = formats.syslog.date(from: normalised) { return date }

        // Unix seconds (10 digits) or milliseconds (13 digits).
        let epochPattern = #"^\d{10}(\.\d+)?$|^\d{13}$"#
        guard text.range(of: epochPattern, options: .regularExpression) != nil,
              let number = Double(text) else { return nil }
        let seconds = number > 100_000_000_000 ? number / 1_000 : number
        return Date(timeIntervalSince1970: seconds)
    }
}
