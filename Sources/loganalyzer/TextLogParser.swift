import Foundation

/// Parser for plain `.txt` and `.log` files. It is deliberately forgiving:
/// a line contributes whatever it can recognise (time, level, key=value
/// pairs) and the rest becomes the message.
struct TextLogParser: LogParser {
    private struct Patterns: @unchecked Sendable {
        let timestamps: [Regex]
        let level: Regex
        let keyValue: NSRegularExpression
    }

    private static let patterns: Patterns = {
        Patterns(
            timestamps: [
                try! Regex(#"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d{1,9})?(?:Z|[+-]\d{2}:?\d{2})?"#),
                try! Regex(#"[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}"#),
                try! Regex(#"\b\d{10}(?:\.\d+)?\b|\b\d{13}\b"#)
            ],
            level: try! Regex(
                #"\b(trace|debug|info|notice|warn(?:ing)?|error|err|fatal|critical|crit|panic|emerg(?:ency)?)\b"#,
                options: .caseInsensitive
            ),
            keyValue: try! NSRegularExpression(
                pattern: #"([A-Za-z_][A-Za-z0-9_.\-]*)\s*=\s*("[^"]*"|[^\s]+)"#
            )
        )
    }()

    func parse(text: String, source: String) -> ParseResult {
        var result = ParseResult()
        // Blank lines (including a trailing newline) are not records.
        let lines = text.split(whereSeparator: \.isNewline)
        result.totalRecords = lines.count

        for (index, lineSlice) in lines.enumerated() {
            let line = String(lineSlice).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            var consumed: [Range<String.Index>] = []
            var timestamp: Date?
            for pattern in Self.patterns.timestamps {
                if let range = pattern.firstRange(in: line),
                   let date = TimestampParser.parse(String(line[range])) {
                    timestamp = date
                    consumed.append(range)
                    break
                }
            }

            var level = LogLevel.unknown
            if let range = Self.patterns.level.firstRange(in: line) {
                level = LogLevel.parse(String(line[range]))
                consumed.append(range)
            }

            let message = Self.cleanMessage(line, removing: consumed)
            result.entries.append(
                LogEntry(
                    source: source,
                    lineNumber: index + 1,
                    timestamp: timestamp,
                    level: level,
                    message: message,
                    template: MessageNormalizer.template(for: message),
                    fields: Self.extractFields(from: line)
                )
            )
        }
        return result
    }

    private static func cleanMessage(
        _ line: String,
        removing ranges: [Range<String.Index>]
    ) -> String {
        var cleaned = line
        for range in ranges.reversed() { cleaned.replaceSubrange(range, with: " ") }

        let separators = CharacterSet(charactersIn: " \t-|:[]()")
        let trimmed = cleaned.trimmingCharacters(in: separators)
        return trimmed.isEmpty ? line : trimmed
    }

    private static func extractFields(from line: String) -> [String: String] {
        let fullRange = NSRange(line.startIndex..<line.endIndex, in: line)
        var fields: [String: String] = [:]

        for match in patterns.keyValue.matches(in: line, range: fullRange) {
            guard let keyRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            let key = String(line[keyRange]).lowercased()
            let value = String(line[valueRange])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            fields[key] = value
        }
        return fields
    }
}
