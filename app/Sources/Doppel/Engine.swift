import Foundation

/// Runs the bundled `doppel` command-line engine. The app never touches
/// Claude's files itself: every change goes through the same tested script
/// the CLI uses.
struct CommandResult {
    let status: Int32
    let stdout: String
    let stderr: String

    var succeeded: Bool { status == 0 }

    /// The most useful line to show when a command fails.
    var errorMessage: String {
        let lines = (stderr + "\n" + stdout)
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        if let e = lines.last(where: { $0.lowercased().hasPrefix("error:") }) {
            return String(e.dropFirst("error:".count)).trimmingCharacters(in: .whitespaces)
        }
        return lines.last(where: { !$0.isEmpty }) ?? "Something went wrong (exit code \(status))."
    }
}

final class Engine {
    static let shared = Engine()

    let cliURL: URL?

    private init() {
        let env = ProcessInfo.processInfo.environment
        if let path = env["DOPPEL_CLI"], FileManager.default.fileExists(atPath: path) {
            cliURL = URL(fileURLWithPath: path)
        } else if let bundled = Bundle.main.url(forResource: "doppel", withExtension: nil) {
            cliURL = bundled
        } else {
            cliURL = nil
        }
    }

    private func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        env["NO_COLOR"] = "1"
        env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        return env
    }

    /// Runs `doppel <args>` and calls `onLine` for every line of output, in order,
    /// on a background thread.
    func run(_ args: [String], onLine: ((String) -> Void)? = nil) async -> CommandResult {
        guard let cli = cliURL else {
            return CommandResult(status: 127, stdout: "",
                                 stderr: "error: The doppel engine is missing from the app bundle.")
        }
        let env = environment()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [cli.path] + args
                process.environment = env
                process.standardInput = FileHandle.nullDevice
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: CommandResult(status: 126, stdout: "",
                                                                 stderr: "error: \(error.localizedDescription)"))
                    return
                }
                // One serial queue keeps lines from both streams in arrival order.
                let lineQueue = DispatchQueue(label: "doppel.lines")
                let emit: (String) -> Void = { line in lineQueue.async { onLine?(line) } }
                let group = DispatchGroup()
                var outData = Data(), errData = Data()
                group.enter()
                DispatchQueue.global().async { outData = Engine.drain(out.fileHandleForReading, emit); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = Engine.drain(err.fileHandleForReading, emit); group.leave() }
                group.wait()
                process.waitUntilExit()
                lineQueue.sync {}
                continuation.resume(returning: CommandResult(
                    status: process.terminationStatus,
                    stdout: String(decoding: outData, as: UTF8.self),
                    stderr: String(decoding: errData, as: UTF8.self)))
            }
        }
    }

    private static func drain(_ handle: FileHandle, _ emit: (String) -> Void) -> Data {
        var all = Data(), pending = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            all.append(chunk)
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0A) {
                emit(String(decoding: pending[pending.startIndex..<nl], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...nl)
            }
        }
        if !pending.isEmpty { emit(String(decoding: pending, as: UTF8.self)) }
        return all
    }
}
