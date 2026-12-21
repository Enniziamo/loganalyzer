import Foundation

/// A tiny wrapper around NSRegularExpression so the rest of the code can
/// work with Swift `Range<String.Index>` values instead of NSRange math.
/// The wrapped expression is immutable, hence the unchecked Sendable.
struct Regex: @unchecked Sendable {
    private let expression: NSRegularExpression

    init(_ pattern: String, options: NSRegularExpression.Options = []) throws {
        expression = try NSRegularExpression(pattern: pattern, options: options)
    }

    func ranges(in text: String) -> [Range<String.Index>] {
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: fullRange).compactMap { match in
            Range(match.range, in: text)
        }
    }

    func firstRange(in text: String) -> Range<String.Index>? {
        ranges(in: text).first
    }

    func replacing(in text: String, with replacement: String) -> String {
        var result = text
        // Replace from the end so earlier ranges stay valid.
        for range in ranges(in: text).reversed() {
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }
}
