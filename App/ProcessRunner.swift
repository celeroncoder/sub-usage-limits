import Foundation

struct ProcessOutput {
    var status: Int32
    var stdout: Data
    var stderr: Data
}

struct FetchError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum ProcessRunner {
    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data()
        private var err = Data()

        func appendOut(_ data: Data) -> Data {
            lock.lock(); defer { lock.unlock() }
            out.append(data)
            return out
        }

        func setErr(_ data: Data) {
            lock.lock(); defer { lock.unlock() }
            err = data
        }

        func read() -> (Data, Data) {
            lock.lock(); defer { lock.unlock() }
            return (out, err)
        }
    }

    /// Runs a command to completion, or until `until` accepts the output so far, or the timeout.
    static func run(
        _ executable: URL,
        arguments: [String],
        stdin: Data? = nil,
        timeout: TimeInterval,
        until: (@Sendable (Data) -> Bool)? = nil
    ) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                var environment = ProcessInfo.processInfo.environment
                // Apps launched from Finder get a bare PATH; CLIs often shell out to node or git.
                environment["PATH"] = (ExecutableFinder.searchDirectories
                    + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
                process.environment = environment

                let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = inPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: FetchError(
                        message: "Could not run \(executable.lastPathComponent): \(error.localizedDescription)"))
                    return
                }
                if let stdin { try? inPipe.fileHandleForWriting.write(contentsOf: stdin) }
                // A command that waits on stdin keeps it open until its answer arrives.
                if until == nil { try? inPipe.fileHandleForWriting.close() }

                let buffer = Buffer()
                let readers = DispatchGroup()
                DispatchQueue.global(qos: .utility).async(group: readers) {
                    let handle = outPipe.fileHandleForReading
                    while true {
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        let all = buffer.appendOut(chunk)
                        if let until, until(all) {
                            process.terminate()
                            break
                        }
                    }
                }
                DispatchQueue.global(qos: .utility).async(group: readers) {
                    buffer.setErr(errPipe.fileHandleForReading.readDataToEndOfFile())
                }
                let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)

                process.waitUntilExit()
                deadline.cancel()
                try? inPipe.fileHandleForWriting.close()
                // A grandchild can hold the pipes open after the command exits; don't wait on it.
                _ = readers.wait(timeout: .now() + 1)
                let (out, err) = buffer.read()
                continuation.resume(returning: ProcessOutput(
                    status: process.terminationStatus, stdout: out, stderr: err))
            }
        }
    }
}

enum ExecutableFinder {
    static let searchDirectories: [String] = {
        let home = NSHomeDirectory()
        return [
            "\(home)/.local/bin", "\(home)/bin", "\(home)/.claude/local", "\(home)/.bun/bin",
            "/opt/homebrew/bin", "/usr/local/bin",
        ]
    }()

    /// A path the user set wins; otherwise the usual install locations, then the login shell's PATH.
    static func find(_ name: String, override: String?) async -> URL? {
        let manager = FileManager.default
        if let override = override?.trimmingCharacters(in: .whitespaces), !override.isEmpty {
            let path = (override as NSString).expandingTildeInPath
            return manager.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        for directory in searchDirectories {
            let path = "\(directory)/\(name)"
            if manager.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        let shell = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        guard let output = try? await ProcessRunner.run(
            shell, arguments: ["-lc", "command -v \(name)"], timeout: 10),
            let path = String(data: output.stdout, encoding: .utf8)?
                .split(separator: "\n").last.map(String.init),
            manager.isExecutableFile(atPath: path)
        else { return nil }
        return URL(fileURLWithPath: path)
    }
}
