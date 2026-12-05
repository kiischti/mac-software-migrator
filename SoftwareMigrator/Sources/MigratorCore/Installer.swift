import Foundation
import CryptoKit

public enum DownloadError: Error, LocalizedError {
    case badStatus(Int)
    case checksumMismatch
    public var errorDescription: String? {
        switch self {
        case .badStatus(let c): return "Download failed (HTTP \(c))"
        case .checksumMismatch: return "Downloaded file failed the SHA-256 check and was deleted"
        }
    }
}

public protocol Downloading {
    /// Downloads `url`, verifies `sha256` (unless nil or "no_check"), returns the local file.
    func download(url: URL, sha256: String?, fallbackName: String) async throws -> URL
}

public struct URLSessionDownloader: Downloading {
    public var directory: URL
    public init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
    }

    public func download(url: URL, sha256: String?, fallbackName: String) async throws -> URL {
        let (tmp, resp) = try await URLSession.shared.download(from: url)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tmp)
            throw DownloadError.badStatus(http.statusCode)
        }
        var name = resp.suggestedFilename ?? url.lastPathComponent
        if name.isEmpty || name == "/" { name = fallbackName }
        let dest = Self.uniqueURL(in: directory, name: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: tmp, to: dest)
        if let expected = sha256, !expected.isEmpty, expected != "no_check" {
            let actual = try Self.sha256Hex(of: dest)
            if actual.lowercased() != expected.lowercased() {
                try? FileManager.default.removeItem(at: dest)
                throw DownloadError.checksumMismatch
            }
        }
        return dest
    }

    static func uniqueURL(in dir: URL, name: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(name)
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    public static func sha256Hex(of file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk = try h.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Collects output from a runner callback (any thread) and hands it to the main actor in order.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String] = []
    private var all: [String] = []
    func append(_ s: String) { lock.lock(); pending.append(s); all.append(s); lock.unlock() }
    func drain() -> [String] { lock.lock(); defer { lock.unlock() }; let l = pending; pending = []; return l }
    func allText() -> String { lock.lock(); defer { lock.unlock() }; return all.joined(separator: "\n") }
}

@MainActor
public final class Installer: ObservableObject {
    @Published public private(set) var statuses: [String: InstallStatus] = [:]
    @Published public private(set) var log: String = ""
    @Published public private(set) var isRunning = false

    private let runner: CommandRunning
    private let brewPath: String?
    private let portPath: String?
    private let askpassPath: String?
    private let opener: (URL) -> Void
    private let downloader: Downloading
    private let openPause: TimeInterval
    private var cancelled = false

    public init(runner: CommandRunning, brewPath: String?, portPath: String?, askpassPath: String?,
                opener: @escaping (URL) -> Void, downloader: Downloading, openPause: TimeInterval = 1.0) {
        self.runner = runner
        self.brewPath = brewPath
        self.portPath = portPath
        self.askpassPath = askpassPath
        self.opener = opener
        self.downloader = downloader
        self.openPause = openPause
    }

    public func cancel() {
        guard isRunning else { return }
        cancelled = true
        runner.cancel()
    }

    public func run(_ items: [ResolvedItem]) async {
        guard !isRunning else { return }
        isRunning = true
        cancelled = false
        defer { isRunning = false }

        typealias Job = (id: String, name: String, method: InstallMethod)
        var jobs: [Job] = []
        statuses = [:]
        for r in items {
            guard r.methods.indices.contains(r.selectedMethod) else { statuses[r.id] = .skipped; continue }
            let m = r.methods[r.selectedMethod]
            if case .none = m { statuses[r.id] = .skipped; continue }
            statuses[r.id] = .queued
            jobs.append((r.id, r.item.name, m))
        }

        func rank(_ m: InstallMethod) -> Int {
            switch m {
            case .brewTap: return 0
            case .brewFormula: return 1
            case .brewCask: return 2
            case .macPort: return 3
            case .shell: return 4
            case .directDownload: return 5
            case .appStore: return 6
            case .openURL: return 7
            case .none: return 8
            }
        }
        // Stable sort by rank.
        let ordered = jobs.enumerated().sorted { a, b in
            let ra = rank(a.element.method), rb = rank(b.element.method)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map { $0.element }

        let env = ProcessRunner.installEnvironment(askpassPath: askpassPath)
        let needsBrew = ordered.contains { j in
            switch j.method { case .brewTap, .brewFormula, .brewCask: return true; default: return false }
        }
        if needsBrew, let brew = brewPath {
            appendLog("$ brew update\n")
            let (exe, args) = brewInvocation(brew, ["update"])
            let code = await runCommand(exe, args, env).code
            if code != 0 { appendLog("brew update failed (exit \(code)); continuing.\n") }
        }

        var openedAny = false
        for job in ordered {
            if cancelled { statuses[job.id] = .skipped; continue }
            statuses[job.id] = .running
            appendLog("\n== \(job.name) ==\n")

            switch job.method {
            case .brewTap(let name):
                statuses[job.id] = await brewJob(["tap", name], env)
            case .brewFormula(let name):
                statuses[job.id] = await brewJob(["install", name], env)
            case .brewCask(let token):
                statuses[job.id] = await brewJob(["install", "--cask", token], env)
            case .macPort(let name):
                if let port = portPath {
                    appendLog("$ sudo -A port install \(name)\n")
                    let res = await runCommand("/usr/bin/sudo", ["-A", port, "install", name], env)
                    statuses[job.id] = outcome(res)
                } else {
                    statuses[job.id] = .failed("MacPorts is not installed")
                }
            case .shell(let command):
                appendLog("$ \(command)\n")
                let res = await runCommand("/bin/zsh", ["-lc", command], env)
                statuses[job.id] = outcome(res)
            case .directDownload(let url, let sha, let token):
                appendLog("Downloading \(url.absoluteString)\n")
                do {
                    let file = try await downloader.download(url: url, sha256: sha, fallbackName: token)
                    if cancelled { statuses[job.id] = .failed("Cancelled"); break }
                    appendLog("Saved \(file.path)\n")
                    opener(file)
                    statuses[job.id] = .opened
                } catch {
                    appendLog("Download failed: \(error.localizedDescription)\n")
                    statuses[job.id] = .failed(error.localizedDescription)
                }
            case .appStore(let id, let term):
                if openedAny { await pause() }
                let url = Resolver.appStoreURL(id: id, searchTerm: term)
                appendLog("Opening \(url.absoluteString)\n")
                opener(url); openedAny = true
                statuses[job.id] = .opened
            case .openURL(let url):
                if openedAny { await pause() }
                appendLog("Opening \(url.absoluteString)\n")
                opener(url); openedAny = true
                statuses[job.id] = .opened
            case .none:
                statuses[job.id] = .skipped
            }
        }
        appendLog(cancelled ? "\nCancelled.\n" : "\nFinished.\n")
    }

    // MARK: Helpers

    private func pause() async {
        guard openPause > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(openPause * 1_000_000_000))
    }

    private func brewJob(_ args: [String], _ env: [String: String]) async -> InstallStatus {
        guard let brew = brewPath else { return .failed("Homebrew is not installed") }
        appendLog("$ brew \(args.joined(separator: " "))\n")
        let (exe, a) = brewInvocation(brew, args)
        return outcome(await runCommand(exe, a, env))
    }

    private func brewInvocation(_ brew: String, _ args: [String]) -> (String, [String]) {
        #if arch(arm64)
        if brew.hasPrefix("/usr/local") { return ("/usr/bin/arch", ["-x86_64", brew] + args) }
        #endif
        return (brew, args)
    }

    private func outcome(_ res: (code: Int32, output: String)) -> InstallStatus {
        if cancelled { return .failed("Cancelled") }
        if res.code == 0 { return .succeeded }
        let lower = res.output.lowercased()
        if lower.contains("already installed") || lower.contains("already an app at") {
            return .succeeded
        }
        let last = res.output.split(separator: "\n").map(String.init)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return .failed(last.isEmpty ? "Exit code \(res.code)" : "Exit code \(res.code): \(last)")
    }

    private func runCommand(_ exe: String, _ args: [String], _ env: [String: String]) async -> (code: Int32, output: String) {
        let buffer = OutputBuffer()
        let code = await runner.run(exe, args, environment: env) { [weak self] line in
            buffer.append(line)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                for l in buffer.drain() { self.appendLog(l + "\n") }
            }
        }
        // Flush whatever the queued main-actor flushes have not written yet.
        for l in buffer.drain() { appendLog(l + "\n") }
        return (code, buffer.allText())
    }

    private func appendLog(_ s: String) { log += s }

    // MARK: Install Homebrew

    public static func installHomebrewScript() -> String {
        """
        #!/bin/bash
        clear
        echo "Installing Homebrew (the official installer asks for your administrator password)..."
        echo
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        echo
        echo "Finished. Go back to Software Migrator and choose Refresh."
        read -n 1 -s -r -p "Press any key to close this window."
        echo

        """
    }

    /// Writes the script to a temporary `.command` file (executable) and returns its URL.
    public static func writeInstallHomebrewScript() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SoftwareMigrator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Install Homebrew.command")
        try installHomebrewScript().write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
}
