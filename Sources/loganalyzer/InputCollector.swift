import Foundation

/// One input that is ready to parse: a file on disk or piped standard input.
struct InputSource: Sendable {
    let url: URL?
    let displayName: String
    let text: String
}

/// Expands paths and directories into inputs. Directories are searched
/// recursively for the three supported extensions.
enum InputCollector {
    static let supportedExtensions: Set<String> = ["json", "txt", "log"]

    static func collect(paths: [String]) throws -> [InputSource] {
        var sources: [InputSource] = []
        var seen: Set<String> = []
        let fileManager = FileManager.default

        for path in paths {
            if path == "-" {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8)
                    ?? String(decoding: data, as: UTF8.self)
                sources.append(InputSource(url: nil, displayName: "<stdin>", text: text))
                continue
            }

            let url = URL(fileURLWithPath: path)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw CLIError.message("Path not found: \(path)")
            }

            if isDirectory.boolValue {
                let subpaths = (try? fileManager.subpathsOfDirectory(atPath: url.path)) ?? []
                let files = subpaths
                    .map { url.appendingPathComponent($0) }
                    .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
                    .sorted { $0.path < $1.path }
                for file in files {
                    try append(file, to: &sources, seen: &seen)
                }
            } else {
                guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
                    throw CLIError.message(
                        "Unsupported file type '\(url.pathExtension)' for \(path). "
                            + "Use .json, .txt or .log."
                    )
                }
                try append(url, to: &sources, seen: &seen)
            }
        }

        guard !sources.isEmpty else {
            throw CLIError.message("No supported log files found (.json, .txt, .log).")
        }
        return sources
    }

    private static func append(
        _ url: URL,
        to sources: inout [InputSource],
        seen: inout Set<String>
    ) throws {
        guard seen.insert(url.path).inserted else { return }
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8)
            ?? String(decoding: data, as: UTF8.self)
        sources.append(InputSource(url: url, displayName: url.path, text: text))
    }
}
