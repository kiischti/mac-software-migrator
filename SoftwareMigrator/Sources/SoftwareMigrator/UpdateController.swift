import SwiftUI
import AppKit
import MigratorCore

/// Checks GitHub for a newer release, downloads it and replaces the running app.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    static let shared = UpdateController()

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, received: Int64, total: Int64)
        case ready(ReleaseInfo, app: URL)
        case installing
        case failed(String)
    }

    @Published var phase: Phase = .idle
    /// The update window (opened by "Check for Updates…" or the banner's "Download").
    @Published var sheetShown = false
    /// A newer release found by the background check; drives the banner.
    @Published var bannerRelease: ReleaseInfo?

    private var downloadTask: URLSessionDownloadTask?
    private var session: URLSession?
    private var downloadContinuation: CheckedContinuation<URL, Error>?

    var currentVersion: String {
        // Testing aid: `--pretend-version 1.0` makes the app believe it is an older version.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--pretend-version"), i + 1 < args.count { return args[i + 1] }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    // MARK: Checking

    /// Called at launch: checks at most once a day, quietly. A newer version shows a banner, nothing else.
    func checkInBackgroundIfDue() {
        let d = UserDefaults.standard
        guard d.bool(forKey: Pref.checkForUpdates), !CommandLine.arguments.contains("--no-update-check") else { return }
        if let last = d.object(forKey: Pref.lastUpdateCheck) as? Date, Date().timeIntervalSince(last) < 24 * 3600 { return }
        Task {
            guard let release = try? await UpdateCheck.fetchLatest() else { return }
            d.set(Date(), forKey: Pref.lastUpdateCheck)
            if UpdateCheck.newer(release, than: currentVersion, skipping: d.string(forKey: Pref.skippedVersion)) {
                bannerRelease = release
                if phase == .idle { phase = .available(release) }
            }
        }
    }

    /// "Check for Updates…": always opens the update window and reports the result.
    func checkNow() {
        if case .downloading = phase { sheetShown = true; return }
        phase = .checking
        sheetShown = true
        Task {
            do {
                let release = try await UpdateCheck.fetchLatest()
                UserDefaults.standard.set(Date(), forKey: Pref.lastUpdateCheck)
                // A manual check ignores "Skip This Version".
                if UpdateCheck.newer(release, than: currentVersion) {
                    phase = .available(release)
                    bannerRelease = release
                } else {
                    phase = .upToDate
                    bannerRelease = nil
                }
            } catch {
                phase = .failed("Could not check for updates. \(error.localizedDescription)")
            }
        }
    }

    func showAvailable() {
        if let r = bannerRelease, phase == .idle || phase == .upToDate { phase = .available(r) }
        sheetShown = true
    }

    func skip(_ release: ReleaseInfo) {
        UserDefaults.standard.set(release.version?.description ?? release.tagName, forKey: Pref.skippedVersion)
        bannerRelease = nil
        close()
    }

    func remindLater() {
        bannerRelease = nil
        close()
    }

    func close() {
        sheetShown = false
        switch phase {
        case .downloading, .installing: break      // keep going in the background
        case .ready: break                         // keep the downloaded app for "Install and Relaunch"
        default: phase = .idle
        }
    }

    // MARK: Downloading

    func download(_ release: ReleaseInfo) {
        guard let asset = release.appAsset else { phase = .failed(UpdateCheck.Failure.noDownload.localizedDescription); return }
        phase = .downloading(release, received: 0, total: Int64(asset.size))
        Task {
            do {
                let zip = try await fetch(asset.browserDownloadURL)
                let app = try await Task.detached { try Self.extract(zip: zip, expecting: release) }.value
                phase = .ready(release, app: app)
                bannerRelease = nil
                sheetShown = true
                if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            } catch is CancellationError {
                phase = .available(release)
            } catch let e as URLError where e.code == .cancelled {
                phase = .available(release)
            } catch {
                phase = .failed("The download failed. \(error.localizedDescription)")
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func fetch(_ url: URL) async throws -> URL {
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        session = s
        defer { s.finishTasksAndInvalidate(); session = nil; downloadTask = nil }
        return try await withCheckedThrowingContinuation { cont in
            downloadContinuation = cont
            let task = s.downloadTask(with: url)
            downloadTask = task
            task.resume()
        }
    }

    fileprivate func progress(received: Int64, total: Int64) {
        if case .downloading(let r, _, let t) = phase {
            phase = .downloading(r, received: received, total: total > 0 ? total : t)
        }
    }

    fileprivate func finishDownload(_ result: Result<URL, Error>) {
        downloadContinuation?.resume(with: result)
        downloadContinuation = nil
    }

    /// Unzips the download and checks it is this app, at the advertised version, with a valid signature.
    nonisolated static func extract(zip: URL, expecting release: ReleaseInfo) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoftwareMigratorUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, dir.path]
        try unzip.run(); unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw UpdateCheck.Failure.badDownload("it could not be unzipped.") }

        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard let app = items.first(where: { $0.pathExtension == "app" }), let bundle = Bundle(url: app) else {
            throw UpdateCheck.Failure.badDownload("it contains no app.")
        }
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateCheck.Failure.badDownload("it is a different app (\(bundle.bundleIdentifier ?? "unknown")).")
        }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        if let want = release.version, let got = AppVersion(version), got != want {
            throw UpdateCheck.Failure.badDownload("it is version \(version), not \(want).")
        }
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", app.path]
        verify.standardError = FileHandle.nullDevice
        try verify.run(); verify.waitUntilExit()
        guard verify.terminationStatus == 0 else { throw UpdateCheck.Failure.badDownload("its code signature is broken.") }
        return app
    }

    // MARK: Installing

    /// Where the running app lives, if it can be replaced in place (a .app bundle in a folder we can write to).
    var replaceableBundle: URL? {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path) else { return nil }
        return url
    }

    /// Moves the running app to the Trash, puts the new one in its place and relaunches.
    func installAndRelaunch(_ newApp: URL) {
        guard let current = replaceableBundle else { revealInDownloads(newApp); return }
        phase = .installing
        do {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: current, resultingItemURL: &trashed)
            do {
                try FileManager.default.moveItem(at: newApp, to: current)
            } catch {
                if let t = trashed as URL? { try? FileManager.default.moveItem(at: t, to: current) }
                throw error
            }
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                                  "sh", String(ProcessInfo.processInfo.processIdentifier), current.path]
            try relaunch.run()
            // Close the sheet first: AppKit may refuse to terminate while a sheet is up.
            sheetShown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
            // The new app is already in place; if anything still holds termination up, force it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        } catch {
            phase = .failed("The update could not be installed. \(error.localizedDescription)")
        }
    }

    /// Fallback when the app can't replace itself: put the new app in Downloads and show it in Finder.
    func revealInDownloads(_ newApp: URL) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var target = downloads.appendingPathComponent(newApp.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent("\(newApp.deletingPathExtension().lastPathComponent) \(n).app")
            n += 1
        }
        do {
            try FileManager.default.moveItem(at: newApp, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
            phase = .idle
            sheetShown = false
        } catch {
            phase = .failed("The new version could not be saved to Downloads. \(error.localizedDescription)")
        }
    }
}

extension UpdateController: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in self.progress(received: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // The file at `location` is deleted when this method returns: move it first.
        let keep = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoftwareMigratorUpdate-\(UUID().uuidString).zip")
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let result: Result<URL, Error>
        if status != 200 {
            result = .failure(UpdateCheck.Failure.http(status))
        } else {
            do { try FileManager.default.moveItem(at: location, to: keep); result = .success(keep) }
            catch { result = .failure(error) }
        }
        Task { @MainActor in self.finishDownload(result) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.finishDownload(.failure(error)) }
    }
}
