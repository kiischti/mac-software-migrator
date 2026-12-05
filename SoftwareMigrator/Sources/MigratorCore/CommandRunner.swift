import Foundation

public protocol CommandRunning: AnyObject {
    /// Runs `executable` with `args`, streaming merged stdout/stderr line by line. Returns the exit status
    /// (127 if the process could not be started).
    func run(_ executable: String, _ args: [String], environment: [String: String]?,
             onOutput: @escaping @Sendable (String) -> Void) async -> Int32
    /// Terminates the process that is currently running (if any).
    func cancel()
}

public final class ProcessRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Process?

    public init() {}

    public func run(_ executable: String, _ args: [String], environment: [String: String]? = nil,
                    onOutput: @escaping @Sendable (String) -> Void) async -> Int32 {
        await withCheckedContinuation { (cont: CheckedContinuation<Int32, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            if let env = environment { process.environment = env }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice

            let splitter = LineSplitter(onOutput)
            let handle = pipe.fileHandleForReading
            handle.readabilityHandler = { h in
                let data = h.availableData
                if data.isEmpty { h.readabilityHandler = nil; return }
                splitter.feed(data)
            }
            process.terminationHandler = { [weak self] p in
                handle.readabilityHandler = nil
                let rest = handle.readDataToEndOfFile()
                if !rest.isEmpty { splitter.feed(rest) }
                splitter.flush()
                self?.clear(p)
                cont.resume(returning: p.terminationStatus)
            }
            lock.lock(); current = process; lock.unlock()
            do {
                try process.run()
            } catch {
                handle.readabilityHandler = nil
                process.terminationHandler = nil
                clear(process)
                onOutput("Could not start \(executable): \(error.localizedDescription)")
                cont.resume(returning: 127)
            }
        }
    }

    public func cancel() {
        lock.lock(); let p = current; lock.unlock()
        if let p = p, p.isRunning { p.terminate() }
    }

    private func clear(_ p: Process) {
        lock.lock(); if current === p { current = nil }; lock.unlock()
    }

    /// Environment for install commands (PATH extended, Homebrew quiet flags, askpass for sudo).
    public static func installEnvironment(askpassPath: String?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/opt/local/bin", "/opt/local/sbin"]
        let existing = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var path = existing
        for e in extra where !path.contains(e) { path.append(e) }
        env["PATH"] = path.joined(separator: ":")
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        env["NONINTERACTIVE"] = "1"
        if let a = askpassPath { env["SUDO_ASKPASS"] = a }
        return env
    }
}

/// Turns arbitrary data chunks into complete lines. Carriage-return progress updates keep only the last segment.
final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let emit: @Sendable (String) -> Void

    init(_ emit: @escaping @Sendable (String) -> Void) { self.emit = emit }

    func feed(_ data: Data) {
        var lines: [String] = []
        lock.lock()
        buffer.append(data)
        while let idx = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<idx)
            buffer.removeSubrange(buffer.startIndex...idx)
            lines.append(LineSplitter.clean(lineData))
        }
        lock.unlock()
        for l in lines { emit(l) }
    }

    func flush() {
        lock.lock()
        let rest = buffer
        buffer = Data()
        lock.unlock()
        if !rest.isEmpty {
            let s = LineSplitter.clean(rest)
            if !s.isEmpty { emit(s) }
        }
    }

    private static func clean(_ d: Data) -> String {
        let s = String(decoding: d, as: UTF8.self)
        if s.contains("\r") {
            return s.split(separator: "\r", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        }
        return s
    }
}
