import Foundation

struct Termination {
    let code: Int32
    let reason: Process.TerminationReason
    var success: Bool { reason == .exit && code == 0 }
    var description: String {
        reason == .exit ? "exit code \(code)" : "signal \(code)"
    }
}

final class ToolRunner {
    private let process = Process()
    private let pipe = Pipe()
    private(set) var cancelled = false

    func start(executable: URL, arguments: [String], output: @escaping ([String]) -> Void,
               completion: @escaping (Termination) -> Void) throws {
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("PYTHON") && !$0.key.hasPrefix("ESPTOOL_")
        }
        environment["NO_COLOR"] = "1"
        environment["COLUMNS"] = "160"
        process.environment = environment
        try process.run()

        // Drain the merged stream through EOF before reporting completion, including
        // failures that print their explanation immediately before exiting.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let reader = pipe.fileHandleForReading
            var pending = Data()
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                var lines = [String]()
                for byte in data {
                    if byte == 10 || byte == 13 || pending.count >= 65536 {
                        if !pending.isEmpty {
                            lines.append(String(decoding: pending, as: UTF8.self))
                            pending.removeAll(keepingCapacity: true)
                        }
                    }
                    if byte != 10 && byte != 13 { pending.append(byte) }
                }
                if !lines.isEmpty {
                    DispatchQueue.main.async { [lines] in output(lines) }
                }
            }
            process.waitUntilExit()
            let termination = Termination(code: process.terminationStatus, reason: process.terminationReason)
            DispatchQueue.main.async { [pending] in
                if !pending.isEmpty { output([String(decoding: pending, as: UTF8.self)]) }
                completion(termination)
            }
        }
    }

    func cancel() {
        guard process.isRunning && !cancelled else { return }
        cancelled = true
        process.terminate()
    }
}
