import Foundation

/// Outcome of a finished child process.
public struct ShellResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public init(stdout: String, stderr: String, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }
}

public enum ShellError: Error, LocalizedError {
    case launchFailed(executable: String, underlying: String)
    case nonZero(command: String, exitCode: Int32, output: String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let exe, let underlying):
            return "Could not run \(exe): \(underlying)"
        case .nonZero(let command, let exitCode, let output):
            let tail = output
                .split(separator: "\n")
                .suffix(8)
                .joined(separator: "\n")
            return "\(command) failed (exit \(exitCode)):\n\(tail)"
        }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T

    init(_ value: T) {
        _value = value
    }

    var value: T {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _value = newValue
        }
    }
}

private struct SendableFileHandle: @unchecked Sendable {
    let handle: FileHandle
}

private func runSync(_ executable: String, _ args: [String], input: String?) throws -> ShellResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    if input != nil {
        process.standardInput = Pipe()
    }
    do {
        try process.run()
    } catch {
        throw ShellError.launchFailed(executable: executable, underlying: error.localizedDescription)
    }

    let outBox = LockedBox(Data())
    let errBox = LockedBox(Data())
    let outHandle = SendableFileHandle(handle: outPipe.fileHandleForReading)
    let errHandle = SendableFileHandle(handle: errPipe.fileHandleForReading)
    let group = DispatchGroup()

    if let stdinText = input, let stdinPipe = process.standardInput as? Pipe {
        let inHandle = SendableFileHandle(handle: stdinPipe.fileHandleForWriting)
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            if let data = stdinText.data(using: .utf8) {
                try? inHandle.handle.write(contentsOf: data)
            }
            try? inHandle.handle.close()
        }
    }

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
        defer { group.leave() }
        let data = (try? outHandle.handle.readToEnd()) ?? Data()
        outBox.value = data
    }

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
        defer { group.leave() }
        let data = (try? errHandle.handle.readToEnd()) ?? Data()
        errBox.value = data
    }

    group.wait()
    process.waitUntilExit()
    return ShellResult(
        stdout: String(data: outBox.value, encoding: .utf8) ?? "",
        stderr: String(data: errBox.value, encoding: .utf8) ?? "",
        exitCode: process.terminationStatus
    )
}

/// Run a process, capturing stdout/stderr. Never throws for non-zero exit —
/// inspect `exitCode` yourself.
public func run(_ executable: String, _ args: [String] = [], input: String? = nil) async throws -> ShellResult {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let result = try runSync(executable, args, input: input)
                continuation.resume(returning: result)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Run a process, throwing `ShellError.nonZero` unless it exits 0.
/// Returns stdout.
@discardableResult
public func runChecked(_ executable: String, _ args: [String] = [], input: String? = nil) async throws -> String {
    let result = try await run(executable, args, input: input)
    if result.exitCode != 0 {
        let combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = ([executable] + args).joined(separator: " ")
        throw ShellError.nonZero(command: name, exitCode: result.exitCode, output: combined)
    }
    return result.stdout
}

/// Quote one shell word with single quotes (safe for paths and secrets).
public func shellEscape(_ word: String) -> String {
    "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Escape text for embedding in an AppleScript double-quoted string.
public func appleScriptEscape(_ text: String) -> String {
    text
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

/// Run a shell command as root via the native macOS administrator dialog.
/// Throws if the user cancels or authentication fails.
@discardableResult
public func runAsAdministrator(_ shellCommand: String) async throws -> String {
    let script = "do shell script \"\(appleScriptEscape(shellCommand))\" with administrator privileges"
    let result = try await run("/usr/bin/osascript", ["-e", script])
    if result.exitCode != 0 {
        let combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        throw ShellError.nonZero(command: "administrator prompt", exitCode: result.exitCode, output: combined)
    }
    return result.stdout
}
