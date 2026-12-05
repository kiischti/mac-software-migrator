import Foundation

public struct SystemSnapshot: Sendable {
    /// Lowercased app name (without ".app") -> version (nil if unknown).
    public var installedApps: [String: String?]
    public var brewPath: String?
    public var brewFormulae: Set<String>
    public var brewCasks: Set<String>
    public var brewTaps: Set<String>
    public var portPath: String?
    public var ports: Set<String>
    /// Host ("VS Code", "VS Code Insiders", "Cursor", "VSCodium", "Windsurf") -> CLI path.
    public var codeCLIs: [String: String]
    /// Keys: pipx, npm, cargo, gem, python3.
    public var toolPaths: [String: String]

    public init(installedApps: [String: String?] = [:], brewPath: String? = nil,
                brewFormulae: Set<String> = [], brewCasks: Set<String> = [], brewTaps: Set<String> = [],
                portPath: String? = nil, ports: Set<String> = [],
                codeCLIs: [String: String] = [:], toolPaths: [String: String] = [:]) {
        self.installedApps = installedApps; self.brewPath = brewPath
        self.brewFormulae = brewFormulae; self.brewCasks = brewCasks; self.brewTaps = brewTaps
        self.portPath = portPath; self.ports = ports
        self.codeCLIs = codeCLIs; self.toolPaths = toolPaths
    }
}

public protocol SystemProbing {
    func snapshot() async -> SystemSnapshot
}

public struct LiveSystemProbe: SystemProbing {
    public init() {}

    public func snapshot() async -> SystemSnapshot {
        await Task.detached(priority: .userInitiated) { LiveSystemProbe.probe() }.value
    }

    static func probe() -> SystemSnapshot {
        let fm = FileManager.default
        var snap = SystemSnapshot()
        snap.installedApps = scanApps()

        // Homebrew
        for p in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] where fm.isExecutableFile(atPath: p) {
            snap.brewPath = p; break
        }
        if let brew = snap.brewPath {
            func brewRun(_ args: [String]) -> [String] {
                var exe = brew, a = args
                #if arch(arm64)
                if brew.hasPrefix("/usr/local") { exe = "/usr/bin/arch"; a = ["-x86_64", brew] + args }
                #endif
                return (runSync(exe, a) ?? "").split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            snap.brewFormulae = Set(brewRun(["list", "--formula", "-1"]))
            snap.brewCasks = Set(brewRun(["list", "--cask", "-1"]))
            snap.brewTaps = Set(brewRun(["tap"]))
        }

        // MacPorts
        if fm.isExecutableFile(atPath: "/opt/local/bin/port") {
            snap.portPath = "/opt/local/bin/port"
            let out = runSync("/opt/local/bin/port", ["-q", "installed"]) ?? ""
            var names = Set<String>()
            for line in out.split(separator: "\n") {
                if let first = line.split(separator: " ", omittingEmptySubsequences: true).first {
                    names.insert(String(first))
                }
            }
            snap.ports = names
        }

        // Editor CLIs
        let home = NSHomeDirectory()
        let codeCandidates: [(String, [String])] = [
            ("VS Code", ["/usr/local/bin/code", "/opt/homebrew/bin/code",
                         "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
                         "\(home)/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"]),
            ("VS Code Insiders", ["/usr/local/bin/code-insiders", "/opt/homebrew/bin/code-insiders",
                                  "/Applications/Visual Studio Code - Insiders.app/Contents/Resources/app/bin/code-insiders"]),
            ("Cursor", ["/usr/local/bin/cursor", "/opt/homebrew/bin/cursor",
                        "/Applications/Cursor.app/Contents/Resources/app/bin/cursor"]),
            ("VSCodium", ["/usr/local/bin/codium", "/opt/homebrew/bin/codium",
                          "/Applications/VSCodium.app/Contents/Resources/app/bin/codium"]),
            ("Windsurf", ["/usr/local/bin/windsurf", "/opt/homebrew/bin/windsurf",
                          "/Applications/Windsurf.app/Contents/Resources/app/bin/windsurf"]),
        ]
        for (host, paths) in codeCandidates {
            if let p = paths.first(where: { fm.isExecutableFile(atPath: $0) }) { snap.codeCLIs[host] = p }
        }

        // Language tools
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.cargo/bin", "\(home)/.local/bin",
                    "/opt/local/bin", "/usr/bin"]
        for tool in ["pipx", "npm", "cargo", "gem", "python3"] {
            for d in dirs {
                let p = "\(d)/\(tool)"
                if fm.isExecutableFile(atPath: p) {
                    // /usr/bin/python3 is an Xcode CLT stub when the tools are missing; accept only Homebrew-style paths then.
                    if d == "/usr/bin" && tool == "python3" && !fm.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/python3") { continue }
                    snap.toolPaths[tool] = p; break
                }
            }
        }
        return snap
    }

    static func scanApps() -> [String: String?] {
        let fm = FileManager.default
        var result: [String: String?] = [:]
        for base in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let root = URL(fileURLWithPath: base)
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                         options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in en {
                if en.level > 3 { en.skipDescendants(); continue }
                guard url.pathExtension == "app" else { continue }
                en.skipDescendants()
                let name = url.deletingPathExtension().lastPathComponent.lowercased()
                let info = Bundle(url: url)?.infoDictionary
                let ver = (info?["CFBundleShortVersionString"] as? String) ?? (info?["CFBundleVersion"] as? String)
                if result[name] == nil { result[name] = .some(ver) }
            }
        }
        return result
    }

    /// Runs a command, returns stdout (nil if it could not be started or exited non-zero).
    static func runSync(_ exe: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
