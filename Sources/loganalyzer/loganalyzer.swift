import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Entry point. All the actual work lives in small, independently readable
/// types: CLI, InputCollector, Analyzer, detectors and renderers.
@main
struct LogAnalyzerApp {
    static func main() {
        do {
            let options = try CLI.parse(Array(CommandLine.arguments.dropFirst()))

            if options.showHelp {
                print(CLI.usage)
                return
            }
            if options.showVersion {
                print("loganalyzer 1.0")
                return
            }

            let inputs = try InputCollector.collect(paths: options.paths)
            let report = Analyzer(configuration: options.analysisConfiguration)
                .analyze(sources: inputs)

            let output: String
            switch options.format {
            case .text:
                output = TextReportRenderer(colorEnabled: options.color ?? isTerminal()).render(report)
            case .json:
                output = JSONReportRenderer().render(report)
            }

            if let path = options.outputPath {
                try output.write(toFile: path, atomically: true, encoding: .utf8)
                print("Report written to \(path)")
            } else {
                print(output)
            }

            if options.failOnAnomaly,
               report.anomalies.contains(where: { $0.severity == .critical }) {
                exit(2)
            }
        } catch let error as CLIError {
            fail("\(error.description)\n\n\(CLI.usage)")
        } catch {
            fail("\(error)")
        }
    }

    private static func isTerminal() -> Bool {
        isatty(1) != 0
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("loganalyzer: \(message)\n".utf8))
        exit(1)
    }
}
