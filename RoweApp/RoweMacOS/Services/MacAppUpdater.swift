import AppKit
import Foundation
import RoweCore

public struct MacUpdateReleaseInfo: Sendable, Equatable {
    public let version: String
    public let build: String
    public let tagName: String
    public let releaseName: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let releaseURL: URL
    public let manifest: AppUpdateManifest?
    public let strategy: AppUpdateStrategy
}

public enum MacUpdateState: Sendable, Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(MacUpdateReleaseInfo)
    case downloading(info: MacUpdateReleaseInfo, downloadedBytes: Int64, totalBytes: Int64, detail: String)
    case applying(info: MacUpdateReleaseInfo, detail: String, progress: Double)
    case readyToRelaunch(info: MacUpdateReleaseInfo, stagedAppURL: URL)
    case error(message: String)
}

@MainActor
@Observable
final class MacAppUpdater {
    static let shared = MacAppUpdater()

    static let repositorySlug = "lqSky7/rowe"
    private static let lastCheckedKey = "rowe.macos.updater.lastCheckedAt"
    private static let autoCheckInterval: TimeInterval = 6 * 60 * 60

    var state: MacUpdateState = .idle
    var lastCheckedAt: Date?
    var isRelaunchPromptPresented: Bool = false
    var isInstallingRelaunch: Bool = false
    var relaunchErrorMessage: String?

    private var activeTask: Task<Void, Never>?
    private var hasScheduledLaunchCheck = false

    private init() {
        let ts = UserDefaults.standard.double(forKey: Self.lastCheckedKey)
        if ts > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
        cleanupOldStagingDirectories()
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    var hasPendingUpdateBadge: Bool {
        switch state {
        case .available, .readyToRelaunch:
            return true
        default:
            return false
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .applying:
            return true
        default:
            return false
        }
    }

    /// Runs a quiet, throttled background check shortly after app launch (no UI popups unless ready).
    func scheduleQuietLaunchCheckIfNeeded() {
        guard !hasScheduledLaunchCheck else { return }
        hasScheduledLaunchCheck = true
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        if let last = lastCheckedAt, Date().timeIntervalSince(last) < Self.autoCheckInterval {
            return
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .idle = self.state else { return }
            await self.checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) {
        if case .downloading = state { return }
        if case .applying = state { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.checkForUpdates(userInitiated: userInitiated)
        }
    }

    private func checkForUpdates(userInitiated: Bool) async {
        if case .downloading = state { return }
        if case .applying = state { return }

        state = .checking
        let installedVersion = currentVersion
        let installedBuild = currentBuild
        let currentAppURL = Bundle.main.bundleURL

        do {
            let releases = try await fetchGitHubReleases()
            guard let latest = AppUpdateReleaseSelector.latestMacOSRelease(from: releases) else {
                recordCheckedNow()
                state = .upToDate(checkedAt: Date())
                if userInitiated {
                    RoweMascotReactionBus.shared.reactSettingAction("Up to date")
                }
                return
            }

            // Fetch optional manifest (~10 KB) to get exact build number, file list, and delta descriptors.
            let manifest: AppUpdateManifest?
            if let manifestAsset = latest.manifestAsset {
                manifest = try? await fetchManifest(from: manifestAsset.browserDownloadURL)
            } else {
                manifest = nil
            }

            let remoteVersion = manifest?.version ?? latest.parsedVersion?.rawValue ?? latest.tagName
            let remoteBuild = manifest?.build ?? "0"

            recordCheckedNow()

            guard AppSemanticVersion.isNewer(
                remoteVersion: remoteVersion,
                remoteBuild: remoteBuild == "0" ? nil : remoteBuild,
                than: installedVersion,
                currentBuild: installedBuild
            ) else {
                state = .upToDate(checkedAt: Date())
                if userInitiated {
                    RoweMascotReactionBus.shared.reactSettingAction("Up to date")
                }
                return
            }

            // Scan installed app off-main-thread to plan the smallest delta strategy.
            let inventory: [String: LocalBundleEntry] = await Task.detached(priority: .userInitiated) {
                guard currentAppURL.pathExtension == "app" else { return [:] }
                return (try? AppUpdateBundleInspector.scanBundle(at: currentAppURL)) ?? [:]
            }.value

            let strategy = try AppUpdatePlanner.plan(
                manifest: manifest,
                localInventory: inventory,
                releaseAssets: latest.assets
            )

            let info = MacUpdateReleaseInfo(
                version: remoteVersion,
                build: remoteBuild,
                tagName: latest.tagName,
                releaseName: latest.name ?? "Rowe macOS \(remoteVersion)",
                releaseNotes: (latest.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                publishedAt: latest.publishedDate,
                releaseURL: latest.htmlURL,
                manifest: manifest,
                strategy: strategy
            )

            // If we already staged & verified this exact version earlier, jump straight to ready!
            let existingStaged = stagedAppURL(for: info)
            if FileManager.default.fileExists(atPath: existingStaged.path) {
                let valid = await Task.detached(priority: .userInitiated) {
                    if let manifest {
                        guard (try? AppUpdateBundleVerifier.verifyBundle(at: existingStaged, against: manifest)) != nil else {
                            return false
                        }
                    }
                    return Self.verifyCodeSignature(at: existingStaged) == nil
                }.value
                if valid {
                    state = .readyToRelaunch(info: info, stagedAppURL: existingStaged)
                    if userInitiated {
                        isRelaunchPromptPresented = true
                    }
                    return
                }
            }

            state = .available(info)
            if userInitiated {
                RoweMascotReactionBus.shared.reactSettingAction("Update \(remoteVersion) ready")
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            if userInitiated {
                state = .error(message: friendlyErrorMessage(for: error))
            } else {
                state = .idle
            }
        }
    }

    func startDownloadAndStage() {
        guard case .available(let info) = state else { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performDownloadAndStage(info: info)
        }
    }

    func cancelDownload() {
        activeTask?.cancel()
        activeTask = nil
        if case .downloading(let info, _, _, _) = state {
            state = .available(info)
        } else if case .applying(let info, _, _) = state {
            state = .available(info)
        } else if case .checking = state {
            state = .idle
        }
    }

    func dismissRelaunchPrompt() {
        isRelaunchPromptPresented = false
        relaunchErrorMessage = nil
    }

    func presentRelaunchPrompt() {
        guard case .readyToRelaunch = state else { return }
        relaunchErrorMessage = nil
        isRelaunchPromptPresented = true
    }

    /// Saves the local workspace, launches a detached atomic swap helper, and quits Rowe cleanly.
    func relaunchToApplyUpdate(store: WorkspaceStore) async {
        guard case .readyToRelaunch(_, let stagedApp) = state else { return }
        guard !isInstallingRelaunch else { return }

        let targetApp = Bundle.main.bundleURL
        guard targetApp.pathExtension == "app" else {
            relaunchErrorMessage = AppUpdateError.notRunningFromAppBundle.localizedDescription
            return
        }

        isInstallingRelaunch = true
        relaunchErrorMessage = nil

        // Persist any unsaved document/task edits before handing off to the swap script.
        let saved = await store.saveLocallyForQuit()
        guard saved else {
            isInstallingRelaunch = false
            relaunchErrorMessage = "Could not finish saving your local workspace. Check available disk space and try again."
            return
        }

        do {
            try launchSwapAndRelaunchHelper(stagedAppURL: stagedApp, targetAppURL: targetApp)
            NSApp.terminate(nil)
        } catch {
            isInstallingRelaunch = false
            relaunchErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Download & Delta Assembly Pipeline

    private func performDownloadAndStage(info: MacUpdateReleaseInfo) async {
        let currentAppURL = Bundle.main.bundleURL
        let stageRoot = stagingRootURL(for: info)
        let stagedApp = stageRoot.appendingPathComponent("Rowe.app", isDirectory: true)
        let downloadsDir = updatesRootURL().appendingPathComponent("Downloads", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: stageRoot)
            try FileManager.default.createDirectory(at: stageRoot, withIntermediateDirectories: true)

            switch info.strategy {
            case .binaryDelta(let delta, let downloadURL, let downloadBytes, _, _):
                guard let manifest = info.manifest else {
                    throw AppUpdateError.invalidManifest("Missing manifest for binary delta.")
                }
                let deltaFile = downloadsDir.appendingPathComponent(delta.assetName)
                state = .downloading(info: info, downloadedBytes: 0, totalBytes: downloadBytes, detail: "Downloading binary delta…")
                try await streamDownload(from: downloadURL, to: deltaFile, expectedTotal: downloadBytes) { [weak self] done, total in
                    self?.state = .downloading(info: info, downloadedBytes: done, totalBytes: max(total, done), detail: "Downloading binary delta…")
                }

                state = .applying(info: info, detail: "Verifying delta checksum…", progress: 0.15)
                try await Task.detached(priority: .userInitiated) {
                    let actualSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: deltaFile)
                    guard actualSha == delta.sha256 else {
                        throw AppUpdateError.checksumMismatch(path: delta.assetName, expected: delta.sha256, actual: actualSha)
                    }
                }.value

                try await applyBinaryDelta(
                    deltaArchiveURL: deltaFile,
                    manifest: manifest,
                    currentAppURL: currentAppURL,
                    stagedAppURL: stagedApp,
                    info: info
                )
                try? FileManager.default.removeItem(at: deltaFile)

            case .rangeFileDelta(let zipURL, let filesToDownload, let reusedFiles, let downloadBytes, _):
                guard let manifest = info.manifest else {
                    throw AppUpdateError.invalidManifest("Missing manifest for incremental update.")
                }
                let appliedViaRange = try await applyRangeFileDelta(
                    zipURL: zipURL,
                    filesToDownload: filesToDownload,
                    reusedFiles: reusedFiles,
                    manifest: manifest,
                    currentAppURL: currentAppURL,
                    stagedAppURL: stagedApp,
                    totalDownloadBytes: downloadBytes,
                    info: info
                )
                if !appliedViaRange {
                    // Server did not honor HTTP 206 Partial Content; gracefully fall back to full archive.
                    try? FileManager.default.removeItem(at: stagedApp)
                    try await downloadAndExtractFullArchive(
                        zipURL: zipURL,
                        expectedBytes: manifest.fullZipSize,
                        expectedSha256: manifest.fullZipSha256,
                        stagedAppURL: stagedApp,
                        downloadsDir: downloadsDir,
                        info: info
                    )
                }

            case .fullArchive(let zipURL, let downloadBytes, let expectedSha):
                try await downloadAndExtractFullArchive(
                    zipURL: zipURL,
                    expectedBytes: downloadBytes,
                    expectedSha256: expectedSha,
                    stagedAppURL: stagedApp,
                    downloadsDir: downloadsDir,
                    info: info
                )
            }

            // Final verification: manifest checksums + macOS code signature.
            state = .applying(info: info, detail: "Verifying app integrity & signature…", progress: 0.92)
            try await Task.detached(priority: .userInitiated) {
                if let manifest = info.manifest {
                    try AppUpdateBundleVerifier.verifyBundle(at: stagedApp, against: manifest)
                }
                Self.stripQuarantineAttribute(at: stagedApp)
                if let sigErr = Self.verifyCodeSignature(at: stagedApp) {
                    throw AppUpdateError.codeSignatureInvalid(sigErr)
                }
            }.value

            state = .readyToRelaunch(info: info, stagedAppURL: stagedApp)
            isRelaunchPromptPresented = true
            RoweMascotReactionBus.shared.reactSettingAction("Ready to relaunch")
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: stageRoot)
            state = .available(info)
        } catch {
            try? FileManager.default.removeItem(at: stageRoot)
            state = .error(message: friendlyErrorMessage(for: error))
        }
    }

    private func applyBinaryDelta(
        deltaArchiveURL: URL,
        manifest: AppUpdateManifest,
        currentAppURL: URL,
        stagedAppURL: URL,
        info: MacUpdateReleaseInfo
    ) async throws {
        state = .applying(info: info, detail: "Extracting binary delta…", progress: 0.25)

        let extractDir = updatesRootURL().appendingPathComponent("DeltaExtract-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: extractDir) }

        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try Self.runProcess("/usr/bin/ditto", arguments: ["-x", "-k", deltaArchiveURL.path, extractDir.path])
        }.value

        let deltaJSONURL = extractDir.appendingPathComponent("delta.json")
        let payloadData = try Data(contentsOf: deltaJSONURL)
        let payload = try JSONDecoder().decode(AppUpdateDeltaPayload.self, from: payloadData)

        let patchesByPath = Dictionary(uniqueKeysWithValues: payload.patches.map { ($0.path, $0) })
        let replacementsByPath = Dictionary(uniqueKeysWithValues: payload.replacements.map { ($0.path, $0) })

        state = .applying(info: info, detail: "Applying binary patches & reusing unchanged files…", progress: 0.45)

        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: stagedAppURL, withIntermediateDirectories: true)

            // 1. Create directories first.
            for entry in manifest.files where entry.kind == .directory {
                try Self.validateSafeRelativePath(entry.path)
                let dirURL = stagedAppURL.appendingPathComponent(entry.path, isDirectory: true)
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            }

            // 2. Process all regular files: bspatch, replace, or clone unchanged from current app.
            for entry in manifest.files where entry.kind == .file {
                try Task.checkCancellation()
                try Self.validateSafeRelativePath(entry.path)
                let destURL = stagedAppURL.appendingPathComponent(entry.path)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                if let patchOp = patchesByPath[entry.path] {
                    try Self.validateSafeRelativePath(patchOp.patchArchivePath)
                    let oldFile = currentAppURL.appendingPathComponent(entry.path)
                    let patchFile = extractDir.appendingPathComponent(patchOp.patchArchivePath)
                    let actualOldSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: oldFile)
                    guard actualOldSha == patchOp.oldSha256 else {
                        throw AppUpdateError.checksumMismatch(path: entry.path, expected: patchOp.oldSha256, actual: actualOldSha)
                    }
                    try Self.runProcess("/usr/bin/bspatch", arguments: [oldFile.path, destURL.path, patchFile.path])
                    let actualNewSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: destURL)
                    guard actualNewSha == patchOp.newSha256 else {
                        throw AppUpdateError.checksumMismatch(path: entry.path, expected: patchOp.newSha256, actual: actualNewSha)
                    }
                } else if let replaceOp = replacementsByPath[entry.path] {
                    try Self.validateSafeRelativePath(replaceOp.fileArchivePath)
                    let srcFile = extractDir.appendingPathComponent(replaceOp.fileArchivePath)
                    try fm.copyItem(at: srcFile, to: destURL)
                    let actualNewSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: destURL)
                    guard actualNewSha == replaceOp.newSha256 else {
                        throw AppUpdateError.checksumMismatch(path: entry.path, expected: replaceOp.newSha256, actual: actualNewSha)
                    }
                } else {
                    let existingFile = currentAppURL.appendingPathComponent(entry.path)
                    try fm.copyItem(at: existingFile, to: destURL)
                    if let expectedSha = entry.sha256 {
                        let actualSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: destURL)
                        guard actualSha == expectedSha else {
                            throw AppUpdateError.checksumMismatch(path: entry.path, expected: expectedSha, actual: actualSha)
                        }
                    }
                }

                try fm.setAttributes([.posixPermissions: entry.mode], ofItemAtPath: destURL.path)
            }

            // 3. Recreate symlinks.
            for entry in manifest.files where entry.kind == .symlink {
                try Self.validateSafeRelativePath(entry.path)
                guard let target = entry.symlinkTarget else { continue }
                let destURL = stagedAppURL.appendingPathComponent(entry.path)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.createSymbolicLink(atPath: destURL.path, withDestinationPath: target)
            }
        }.value

        state = .applying(info: info, detail: "Finalizing staged bundle…", progress: 0.85)
    }

    /// Downloads ONLY changed files via HTTP `Range` requests on the release `.zip` and clones unchanged files locally.
    /// Returns `false` if the server does not support HTTP 206 Partial Content so caller can fall back to full zip.
    private func applyRangeFileDelta(
        zipURL: URL,
        filesToDownload: [AppUpdateManifestFile],
        reusedFiles: [AppUpdateManifestFile],
        manifest: AppUpdateManifest,
        currentAppURL: URL,
        stagedAppURL: URL,
        totalDownloadBytes: Int64,
        info: MacUpdateReleaseInfo
    ) async throws -> Bool {
        let batches = AppUpdateRangeBatcher.coalesce(files: filesToDownload)
        let totalBatchBytes = max(totalDownloadBytes, batches.reduce(Int64(0)) { $0 + $1.byteLength })
        let changedNoun = filesToDownload.count == 1 ? "changed file" : "changed files"
        let detail = "Downloading \(filesToDownload.count) \(changedNoun)…"

        let fm = FileManager.default
        try fm.createDirectory(at: stagedAppURL, withIntermediateDirectories: true)
        for entry in manifest.files where entry.kind == .directory {
            try Self.validateSafeRelativePath(entry.path)
            try fm.createDirectory(at: stagedAppURL.appendingPathComponent(entry.path), withIntermediateDirectories: true)
        }

        // Write any zero-byte new/changed files directly without an HTTP request.
        for file in filesToDownload where (file.zipCompressedSize ?? 0) == 0 && file.size == 0 {
            try Self.validateSafeRelativePath(file.path)
            let destURL = stagedAppURL.appendingPathComponent(file.path)
            try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: destURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: file.mode], ofItemAtPath: destURL.path)
        }

        state = .downloading(info: info, downloadedBytes: 0, totalBytes: totalBatchBytes, detail: detail)

        var cumulativeBytes: Int64 = 0
        for batch in batches {
            try Task.checkCancellation()
            var req = URLRequest(url: zipURL)
            req.setValue(batch.httpRangeHeaderValue, forHTTPHeaderField: "Range")
            req.setValue("Rowe-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw AppUpdateError.networkError("Unexpected response while fetching update range.")
            }
            if http.statusCode == 200 {
                // Upstream ignored Range header; fall back cleanly to full zip.
                return false
            }
            guard http.statusCode == 206 else {
                throw AppUpdateError.networkError("GitHub Releases returned HTTP \(http.statusCode) for range download.")
            }

            var batchData = Data()
            batchData.reserveCapacity(Int(batch.byteLength))
            var buffer = [UInt8]()
            buffer.reserveCapacity(64 * 1024)

            for try await byte in asyncBytes {
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try Task.checkCancellation()
                    batchData.append(contentsOf: buffer)
                    cumulativeBytes += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    state = .downloading(info: info, downloadedBytes: cumulativeBytes, totalBytes: max(totalBatchBytes, cumulativeBytes), detail: detail)
                }
            }
            if !buffer.isEmpty {
                batchData.append(contentsOf: buffer)
                cumulativeBytes += Int64(buffer.count)
                state = .downloading(info: info, downloadedBytes: cumulativeBytes, totalBytes: max(totalBatchBytes, cumulativeBytes), detail: detail)
            }

            guard Int64(batchData.count) == batch.byteLength else {
                throw AppUpdateError.networkError("Incomplete range response: expected \(batch.byteLength) bytes, got \(batchData.count).")
            }

            // Inflate & write every file slice from this batch off the main thread.
            let immutableBatchData = batchData
            let slices = batch.slices
            try await Task.detached(priority: .userInitiated) {
                let localFM = FileManager.default
                for slice in slices {
                    try Task.checkCancellation()
                    try Self.validateSafeRelativePath(slice.file.path)
                    let rawSlice = immutableBatchData.subdata(in: slice.relativeOffset..<(slice.relativeOffset + slice.length))
                    let decoded: Data
                    switch slice.file.zipCompressionMethod {
                    case 0:
                        decoded = rawSlice
                    case 8:
                        decoded = try AppUpdateCompression.inflateRawDeflate(rawSlice, expectedSize: Int(slice.file.size))
                    default:
                        throw AppUpdateError.decompressionFailed("Unsupported ZIP method \(slice.file.zipCompressionMethod ?? -1) for \(slice.file.path).")
                    }

                    if let expectedSha = slice.file.sha256 {
                        let actualSha = AppUpdateBundleInspector.sha256Hex(of: decoded)
                        guard actualSha == expectedSha else {
                            throw AppUpdateError.checksumMismatch(path: slice.file.path, expected: expectedSha, actual: actualSha)
                        }
                    }

                    let destURL = stagedAppURL.appendingPathComponent(slice.file.path)
                    try localFM.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try decoded.write(to: destURL, options: .atomic)
                    try localFM.setAttributes([.posixPermissions: slice.file.mode], ofItemAtPath: destURL.path)
                }
            }.value
        }

        // Clone all unchanged files directly from the installed app (0 bytes downloaded!).
        state = .applying(info: info, detail: "Reusing \(reusedFiles.count) unchanged files…", progress: 0.72)
        try await Task.detached(priority: .userInitiated) {
            let localFM = FileManager.default
            for entry in reusedFiles {
                try Task.checkCancellation()
                try Self.validateSafeRelativePath(entry.path)
                let srcURL = currentAppURL.appendingPathComponent(entry.path)
                let destURL = stagedAppURL.appendingPathComponent(entry.path)
                try localFM.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try localFM.copyItem(at: srcURL, to: destURL)
                try localFM.setAttributes([.posixPermissions: entry.mode], ofItemAtPath: destURL.path)
            }
            for entry in manifest.files where entry.kind == .symlink {
                try Self.validateSafeRelativePath(entry.path)
                guard let target = entry.symlinkTarget else { continue }
                let destURL = stagedAppURL.appendingPathComponent(entry.path)
                try localFM.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try localFM.createSymbolicLink(atPath: destURL.path, withDestinationPath: target)
            }
        }.value

        return true
    }

    private func downloadAndExtractFullArchive(
        zipURL: URL,
        expectedBytes: Int64,
        expectedSha256: String?,
        stagedAppURL: URL,
        downloadsDir: URL,
        info: MacUpdateReleaseInfo
    ) async throws {
        let zipFile = downloadsDir.appendingPathComponent("Rowe-macOS-\(info.version).zip")
        state = .downloading(info: info, downloadedBytes: 0, totalBytes: expectedBytes, detail: "Downloading update package…")
        try await streamDownload(from: zipURL, to: zipFile, expectedTotal: expectedBytes) { [weak self] done, total in
            self?.state = .downloading(info: info, downloadedBytes: done, totalBytes: max(total, done), detail: "Downloading update package…")
        }

        state = .applying(info: info, detail: "Extracting update archive…", progress: 0.45)
        let extractDir = updatesRootURL().appendingPathComponent("FullExtract-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: extractDir)
            try? FileManager.default.removeItem(at: zipFile)
        }

        try await Task.detached(priority: .userInitiated) {
            if let expectedSha256, !expectedSha256.isEmpty {
                let actualSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: zipFile)
                guard actualSha == expectedSha256 else {
                    throw AppUpdateError.checksumMismatch(path: zipFile.lastPathComponent, expected: expectedSha256, actual: actualSha)
                }
            }
            let fm = FileManager.default
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try Self.runProcess("/usr/bin/ditto", arguments: ["-x", "-k", zipFile.path, extractDir.path])

            // Locate Rowe.app inside extracted directory.
            let candidate = extractDir.appendingPathComponent("Rowe.app")
            let foundApp: URL
            if fm.fileExists(atPath: candidate.path) {
                foundApp = candidate
            } else if let nested = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "app" }) {
                foundApp = nested
            } else {
                throw AppUpdateError.missingFile("Rowe.app")
            }

            try? fm.removeItem(at: stagedAppURL)
            try fm.moveItem(at: foundApp, to: stagedAppURL)
        }.value
    }

    // MARK: - Networking Helpers

    private func fetchGitHubReleases() async throws -> [GitHubReleaseDTO] {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repositorySlug)/releases?per_page=30") else {
            throw AppUpdateError.networkError("Invalid GitHub Releases URL.")
        }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Rowe-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.networkError("No HTTP response from GitHub.")
        }
        if http.statusCode == 403 {
            throw AppUpdateError.networkError("GitHub API rate limit reached. Please try again in a few minutes.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdateError.networkError("GitHub Releases returned HTTP \(http.statusCode).")
        }
        return try JSONDecoder().decode([GitHubReleaseDTO].self, from: data)
    }

    private func fetchManifest(from url: URL) async throws -> AppUpdateManifest {
        var req = URLRequest(url: url)
        req.setValue("Rowe-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppUpdateError.invalidManifest("Failed to download update manifest.")
        }
        return try JSONDecoder().decode(AppUpdateManifest.self, from: data)
    }

    private func streamDownload(
        from url: URL,
        to destination: URL,
        expectedTotal: Int64,
        onProgress: @escaping @MainActor (Int64, Int64) -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.setValue("Rowe-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppUpdateError.networkError("Download failed with HTTP \(code).")
        }

        let total = http.expectedContentLength > 0 ? http.expectedContentLength : expectedTotal
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        fm.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var written: Int64 = 0
        var chunk = [UInt8]()
        chunk.reserveCapacity(64 * 1024)

        for try await byte in asyncBytes {
            chunk.append(byte)
            if chunk.count >= 64 * 1024 {
                try Task.checkCancellation()
                try handle.write(contentsOf: chunk)
                written += Int64(chunk.count)
                chunk.removeAll(keepingCapacity: true)
                onProgress(written, total)
            }
        }
        if !chunk.isEmpty {
            try handle.write(contentsOf: chunk)
            written += Int64(chunk.count)
            onProgress(written, total)
        }
    }

    // MARK: - Atomic Swap & Relaunch Helper

    private func launchSwapAndRelaunchHelper(stagedAppURL: URL, targetAppURL: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let stageRoot = stagedAppURL.deletingLastPathComponent()
        let scriptURL = updatesRootURL().appendingPathComponent("apply_update_\(pid).sh")

        let script = """
        #!/bin/sh
        set -eu
        PID=\(pid)
        TARGET=\(Self.shellQuote(targetAppURL.path))
        STAGED=\(Self.shellQuote(stagedAppURL.path))
        STAGE_ROOT=\(Self.shellQuote(stageRoot.path))
        BACKUP="${TARGET}.rowe-update-backup.${PID}"
        SCRIPT_SELF=\(Self.shellQuote(scriptURL.path))

        i=0
        while kill -0 "$PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 200 ]; then
                exit 1
            fi
            sleep 0.1
        done

        [ -d "$STAGED" ] || exit 1
        rm -rf "$BACKUP"
        mv "$TARGET" "$BACKUP"
        if mv "$STAGED" "$TARGET"; then
            rm -rf "$BACKUP"
            rm -rf "$STAGE_ROOT"
            rm -f "$SCRIPT_SELF"
            /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
            /usr/bin/touch "$TARGET" 2>/dev/null || true
            /usr/bin/open "$TARGET"
        else
            mv "$BACKUP" "$TARGET" 2>/dev/null || true
            exit 1
        fi
        """

        try FileManager.default.createDirectory(at: updatesRootURL(), withIntermediateDirectories: true)
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let fm = FileManager.default
        let parentDir = targetAppURL.deletingLastPathComponent()
        let canWriteDirectly = fm.isWritableFile(atPath: targetAppURL.path) && fm.isWritableFile(atPath: parentDir.path)

        if canWriteDirectly {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = [scriptURL.path]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
        } else {
            // Request standard macOS administrator authorization when Rowe.app is owned by root.
            let escaped = scriptURL.path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let appleScriptSource = "do shell script \"/bin/sh \\\"\(escaped)\\\" >/dev/null 2>&1 &\" with administrator privileges"
            var errDict: NSDictionary?
            guard let appleScript = NSAppleScript(source: appleScriptSource) else {
                throw AppUpdateError.patchApplicationFailed("Unable to launch privileged update helper.")
            }
            appleScript.executeAndReturnError(&errDict)
            if let errDict {
                let msg = (errDict[NSAppleScript.errorMessage] as? String) ?? "Administrator authorization was cancelled."
                throw AppUpdateError.patchApplicationFailed(msg)
            }
        }
    }

    // MARK: - Paths & Utilities

    private func updatesRootURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Rowe/Updates", isDirectory: true)
    }

    private func stagingRootURL(for info: MacUpdateReleaseInfo) -> URL {
        updatesRootURL().appendingPathComponent("Staged-\(info.version)-\(info.build)", isDirectory: true)
    }

    private func stagedAppURL(for info: MacUpdateReleaseInfo) -> URL {
        stagingRootURL(for: info).appendingPathComponent("Rowe.app", isDirectory: true)
    }

    private func cleanupOldStagingDirectories() {
        let root = updatesRootURL()
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        let installedVersion = currentVersion
        let installedBuild = currentBuild
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix("DeltaExtract-") || name.hasPrefix("FullExtract-") || name.hasPrefix("apply_update_") {
                try? fm.removeItem(at: item)
            } else if name.hasPrefix("Staged-") {
                let suffix = String(name.dropFirst("Staged-".count))
                let parts = suffix.split(separator: "-", maxSplits: 1).map(String.init)
                if let ver = parts.first {
                    let bld = parts.count > 1 ? parts[1] : nil
                    if !AppSemanticVersion.isNewer(remoteVersion: ver, remoteBuild: bld, than: installedVersion, currentBuild: installedBuild) {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }

    private func recordCheckedNow() {
        let now = Date()
        lastCheckedAt = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastCheckedKey)
    }

    private func friendlyErrorMessage(for error: Error) -> String {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You appear to be offline. Connect to the internet to check for updates."
            case .timedOut:
                return "Connection to GitHub timed out. Please try again."
            default:
                return urlErr.localizedDescription
            }
        }
        return error.localizedDescription
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated private static func validateSafeRelativePath(_ path: String) throws {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.split(separator: "/").contains("..") else {
            throw AppUpdateError.invalidManifest("Unsafe relative path in update payload: \(path)")
        }
    }

    nonisolated private static func runProcess(_ executable: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        proc.standardOutput = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw AppUpdateError.patchApplicationFailed(
                errText.isEmpty ? "\(executable) exited with status \(proc.terminationStatus)." : errText
            )
        }
    }

    nonisolated private static func stripQuarantineAttribute(at appURL: URL) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        proc.arguments = ["-dr", "com.apple.quarantine", appURL.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }

    nonisolated private static func verifyCodeSignature(at appURL: URL) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["--verify", "--deep", "--strict", appURL.path]
        let stderrPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = stderrPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                return nil
            }
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Invalid signature"
            return errText
        } catch {
            return error.localizedDescription
        }
    }
}
