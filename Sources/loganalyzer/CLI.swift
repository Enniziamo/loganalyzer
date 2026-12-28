import Foundation

enum OutputFormat: String {
    case text
    case json
}

/// All command-line settings in one place.
struct Options {
    var paths: [String] = []
    var format: OutputFormat = .text
    var bucketSize: Double = 60
    var minBucketEvents: Int = 5
    var topCount: Int = 10
    var outputPath: String?
    var color: Bool?
    var failOnAnomaly = false
    var showHelp = false
    var showVersion = false
    var minLevel: LogLevel?
    var contains: String?
    var exclude: String?

    var analysisConfiguration: AnalysisConfiguration {
        AnalysisConfiguration(
            bucketSize: bucketSize,
            minBucketEvents: minBucketEvents,
            topCount: topCount,
            minLevel: minLevel,
            contains: contains,
            exclude: exclude
        )
    }
}

enum CLIError: Error, CustomStringConvertible {
    case message(String)

    var description: String {
        switch self {
        case .message(let text): return text
        }
    }
}

/// A small hand-written argument parser: no dependencies, easy to extend.
enum CLI {
    static let usage = """
    loganalyzer 1.0 - log analyzer with anomaly detection

    USAGE:
      loganalyzer [options] <file-or-directory ...>
      loganalyzer [options] -                  # read standard input

    OPTIONS:
      -f, --format <text|json>  Output format (default: text)
          --level <level>       Only include records at or above this level
                                (trace, debug, info, notice, warn, error, fatal)
          --contains <text>     Only include records whose message contains this
                                text (case-insensitive)
          --exclude <text>      Exclude records whose message contains this text
                                (case-insensitive)
          --bucket <seconds>    Time window size in seconds (default: 60)
          --min-events <n>      Minimum events per window to test (default: 5)
          --top <n>             Rows in the top tables (default: 10)
      -o, --output <path>       Write the report to a file instead of stdout
          --color / --no-color  Force or disable ANSI colors
          --fail-on-anomaly     Exit with status 2 if a critical anomaly exists
      -h, --help                Show this help
      -V, --version             Show the version

    INPUT: .json, .txt and .log files. Directories are searched recursively.
           JSON may be an array, a single object, a wrapped array or JSON Lines.

    EXAMPLES:
      loganalyzer app.log
      loganalyzer --level error app.log
      loganalyzer -f json /var/log/myapp
      cat events.log | loganalyzer - --format json
    """

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]

            func nextValue() throws -> String {
                index += 1
                guard index < arguments.count else {
                    throw CLIError.message("Missing value for \(argument)")
                }
                return arguments[index]
            }

            switch argument {
            case "-h", "--help":
                options.showHelp = true
            case "-V", "--version":
                options.showVersion = true
            case "--no-color":
                options.color = false
            case "--color":
                options.color = true
            case "--fail-on-anomaly":
                options.failOnAnomaly = true
            case _ where argument.hasPrefix("-") && argument != "-":
                // Supports both `--bucket 30` and `--bucket=30`.
                let flag: String
                let inlineValue: String?
                if let equals = argument.firstIndex(of: "=") {
                    flag = String(argument[..<equals])
                    inlineValue = String(argument[argument.index(after: equals)...])
                } else {
                    flag = argument
                    inlineValue = nil
                }

                func next() throws -> String {
                    if let inlineValue { return inlineValue }
                    return try nextValue()
                }
                func positiveDouble() throws -> Double {
                    let raw = try next()
                    guard let number = Double(raw), number.isFinite, number > 0 else {
                        throw CLIError.message("Invalid positive number for \(flag): \(raw)")
                    }
                    return number
                }
                func positiveInt() throws -> Int {
                    let raw = try next()
                    guard let number = Int(raw), number > 0 else {
                        throw CLIError.message("Invalid positive integer for \(flag): \(raw)")
                    }
                    return number
                }

                switch flag {
                case "-f", "--format":
                    let raw = try next().lowercased()
                    guard let format = OutputFormat(rawValue: raw) else {
                        throw CLIError.message("Unknown format '\(raw)'. Use text or json.")
                    }
                    options.format = format
                case "--level":
                    let raw = try next().lowercased()
                    let level = LogLevel.parse(raw)
                    guard level != .unknown else {
                        throw CLIError.message(
                            "Unknown level '\(raw)'. Use trace, debug, info, notice, warn, error, or fatal."
                        )
                    }
                    options.minLevel = level
                case "--contains":
                    let text = try next()
                    guard !text.isEmpty else {
                        throw CLIError.message("--contains requires a non-empty text")
                    }
                    options.contains = text
                case "--exclude":
                    let text = try next()
                    guard !text.isEmpty else {
                        throw CLIError.message("--exclude requires a non-empty text")
                    }
                    options.exclude = text
                case "--bucket":
                    options.bucketSize = try positiveDouble()
                case "--min-events":
                    options.minBucketEvents = try positiveInt()
                case "--top":
                    options.topCount = try positiveInt()
                case "-o", "--output":
                    options.outputPath = try next()
                default:
                    throw CLIError.message("Unknown option: \(argument)")
                }
            default:
                options.paths.append(argument)
            }

            index += 1
        }
        return options
    }
}
