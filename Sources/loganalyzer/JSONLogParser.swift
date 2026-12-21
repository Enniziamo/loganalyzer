import Foundation

/// Parser for structured logs. Accepts a JSON array, a single JSON object,
/// an object wrapping an array (`{"logs": [...]}`), or JSON Lines.
struct JSONLogParser: LogParser {
    private enum Keys {
        static let time = ["timestamp", "@timestamp", "time", "ts", "date", "datetime", "created_at"]
        static let level = ["level", "severity", "loglevel", "log_level", "lvl", "priority"]
        static let message = ["message", "msg", "text", "event", "description"]
        static let containers = ["logs", "entries", "records", "events", "items", "data"]
        static let nestedFields = ["fields", "attributes", "context", "meta"]
        static let reserved = Set(time + level + message)
    }

    func parse(text: String, source: String) -> ParseResult {
        if let data = text.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return parse(json: json, source: source)
        }
        return parseJSONLines(text: text, source: source)
    }

    // MARK: - Top-level shapes

    private func parse(json: Any, source: String) -> ParseResult {
        var result = ParseResult()

        if let array = json as? [Any] {
            result.totalRecords = array.count
            for (index, item) in array.enumerated() {
                append(item, index: index, source: source, to: &result)
            }
        } else if let object = json as? [String: Any] {
            if let container = Keys.containers
                .compactMap({ value(in: object, keys: [$0]) as? [Any] })
                .first {
                result.totalRecords = container.count
                for (index, item) in container.enumerated() {
                    append(item, index: index, source: source, to: &result)
                }
            } else {
                result.totalRecords = 1
                append(object, index: 0, source: source, to: &result)
            }
        } else if let message = json as? String {
            result.totalRecords = 1
            result.entries.append(simpleEntry(message: message, index: 0, source: source))
        } else {
            result.totalRecords = 1
            result.skippedRecords = 1
        }
        return result
    }

    private func parseJSONLines(text: String, source: String) -> ParseResult {
        var result = ParseResult()
        let lines = text.split(whereSeparator: \.isNewline)
        result.totalRecords = lines.count

        for (index, lineSlice) in lines.enumerated() {
            let line = String(lineSlice).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data),
                  let object = json as? [String: Any] else {
                result.skippedRecords += 1
                continue
            }
            result.entries.append(entry(from: object, index: index, source: source))
        }
        return result
    }

    private func append(_ item: Any, index: Int, source: String, to result: inout ParseResult) {
        if let object = item as? [String: Any] {
            result.entries.append(entry(from: object, index: index, source: source))
        } else if let message = item as? String {
            result.entries.append(simpleEntry(message: message, index: index, source: source))
        } else {
            result.skippedRecords += 1
        }
    }

    // MARK: - Object conversion

    private func entry(from object: [String: Any], index: Int, source: String) -> LogEntry {
        let level = value(in: object, keys: Keys.level)
            .map { LogLevel.parse(String(describing: $0)) } ?? .unknown
        let message = value(in: object, keys: Keys.message)
            .map { String(describing: $0) } ?? fallbackMessage(from: object)

        var fields = scalarFields(in: object)
        for container in Keys.nestedFields {
            guard let nested = value(in: object, keys: [container]) as? [String: Any] else { continue }
            for (key, fieldValue) in scalarFields(in: nested) { fields[key] = fieldValue }
        }

        return LogEntry(
            source: source,
            lineNumber: index + 1,
            timestamp: timestamp(in: object),
            level: level,
            message: message,
            template: MessageNormalizer.template(for: message),
            fields: fields
        )
    }

    private func simpleEntry(message: String, index: Int, source: String) -> LogEntry {
        LogEntry(
            source: source,
            lineNumber: index + 1,
            timestamp: nil,
            level: .unknown,
            message: message,
            template: MessageNormalizer.template(for: message),
            fields: [:]
        )
    }

    private func fallbackMessage(from object: [String: Any]) -> String {
        let parts = object
            .filter { !Keys.reserved.contains($0.key.lowercased()) }
            .prefix(3)
            .map { "\($0.key)=\(describe($0.value))" }
        return parts.isEmpty ? "JSON record" : parts.joined(separator: " ")
    }

    // MARK: - Small lookup helpers

    private func value(in object: [String: Any], keys: [String]) -> Any? {
        var lowercased: [String: Any] = [:]
        for (key, item) in object { lowercased[key.lowercased()] = item }
        for key in keys {
            if let found = lowercased[key.lowercased()] { return found }
        }
        return nil
    }

    private func timestamp(in object: [String: Any]) -> Date? {
        guard let raw = value(in: object, keys: Keys.time) else { return nil }
        if let number = raw as? NSNumber {
            let seconds = number.doubleValue > 100_000_000_000
                ? number.doubleValue / 1_000
                : number.doubleValue
            return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
        }
        return TimestampParser.parse(String(describing: raw))
    }

    private func scalarFields(in object: [String: Any]) -> [String: String] {
        var fields: [String: String] = [:]
        for (key, raw) in object where !Keys.reserved.contains(key.lowercased()) {
            if raw is [Any] || raw is [String: Any] { continue }
            fields[key.lowercased()] = describe(raw)
        }
        return fields
    }

    private func describe(_ value: Any) -> String {
        if let bool = value as? Bool { return bool ? "true" : "false" }
        return String(describing: value)
    }
}
