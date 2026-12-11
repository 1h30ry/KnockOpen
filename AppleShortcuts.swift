import Foundation

/// A shortcut from Apple's Shortcuts app. The id stays the same if it is renamed.
struct AppleShortcut: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

/// Lists and runs shortcuts with the command line tool that comes with macOS.
enum ShortcutsTool {
    static func list(_ done: @escaping @Sendable ([AppleShortcut]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = launch(["list", "--show-identifiers"])
            guard result.succeeded else { return }
            let shortcuts = parse(result.output)
            DispatchQueue.main.async { done(shortcuts) }
        }
    }

    /// Passes on what went wrong, or nothing if the shortcut ran.
    static func run(_ shortcut: AppleShortcut, _ done: @escaping @Sendable (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = launch(["run", shortcut.id])
            let errors = result.errors.trimmingCharacters(in: .whitespacesAndNewlines)
            let problem = result.succeeded ? nil : errors.replacingOccurrences(of: "Error: ", with: "")
            DispatchQueue.main.async { done(problem) }
        }
    }

    /// Each line is a name followed by its identifier in parentheses.
    static func parse(_ output: String) -> [AppleShortcut] {
        var found: [AppleShortcut] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { continue }
            let id = String(line[open.upperBound...].dropLast())
            guard UUID(uuidString: id) != nil else { continue }
            found.append(AppleShortcut(id: id, name: String(line[..<open.lowerBound])))
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func launch(_ arguments: [String]) -> (succeeded: Bool, output: String, errors: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return (false, "", error.localizedDescription)
        }
        // Reading both at once keeps a chatty shortcut from filling one pipe and getting stuck.
        let group = DispatchGroup()
        let box = ErrorBox()
        DispatchQueue.global().async(group: group) {
            box.data = errors.fileHandleForReading.readDataToEndOfFile()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return (
            process.terminationStatus == 0,
            String(decoding: outputData, as: UTF8.self),
            String(decoding: box.data, as: UTF8.self)
        )
    }

    private final class ErrorBox: @unchecked Sendable {
        var data = Data()
    }
}
