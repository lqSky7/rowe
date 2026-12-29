import Compression
import CryptoKit
import Foundation

// MARK: - Semantic Version Comparison

public struct AppSemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let components: [Int]
    public let rawValue: String

    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var stripped = trimmed
        for prefix in ["macos-v", "ios-v", "v", "V"] {
            if stripped.lowercased().hasPrefix(prefix) {
                stripped = String(stripped.dropFirst(prefix.count))
                break
            }
        }
        // Drop pre-release/build metadata suffix if present (e.g. 1.0.116-rc1+42)
        if let dashIndex = stripped.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            stripped = String(stripped[..<dashIndex])
        }

        let parts = stripped.split(separator: ".")
        guard !parts.isEmpty else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for part in parts {
            guard let val = Int(part), val >= 0 else { return nil }
            nums.append(val)
        }
        self.components = nums
        self.rawValue = stripped
    }

    public var description: String { rawValue }

    public static func < (lhs: AppSemanticVersion, rhs: AppSemanticVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for idx in 0..<count {
            let l = idx < lhs.components.count ? lhs.components[idx] : 0
            let r = idx < rhs.components.count ? rhs.components[idx] : 0
            if l != r { return l < r }
        }
        return false
    }

    public static func == (lhs: AppSemanticVersion, rhs: AppSemanticVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for idx in 0..<count {
            let l = idx < lhs.components.count ? lhs.components[idx] : 0
            let r = idx < rhs.components.count ? rhs.components[idx] : 0
            if l != r { return false }
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        var normalized = components
        while normalized.count > 1 && normalized.last == 0 {
            normalized.removeLast()
        }
        hasher.combine(normalized)
    }

    /// Returns true if the remote version/build is strictly newer than the installed version/build.
    public static func isNewer(
        remoteVersion: String,
        remoteBuild: String?,
        than currentVersion: String,
        currentBuild: String?
    ) -> Bool {
        guard let remote = AppSemanticVersion(remoteVersion),
              let current = AppSemanticVersion(currentVersion) else {
            return remoteVersion != currentVersion
        }
        if remote != current {
            return remote > current
        }
        let rBuild = Int(remoteBuild?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        let cBuild = Int(currentBuild?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        return rBuild > 0 && cBuild > 0 && rBuild > cBuild
    }
}

// MARK: - GitHub Releases DTOs

public struct GitHubReleaseAssetDTO: Codable, Sendable, Equatable {
    public let name: String
    public let size: Int64
    public let browserDownloadURL: URL
    public let contentType: String?
    public let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
        case contentType = "content_type"
        case digest
    }

    public init(
        name: String,
        size: Int64,
        browserDownloadURL: URL,
        contentType: String? = nil,
        digest: String? = nil
    ) {
        self.name = name
        self.size = size
        self.browserDownloadURL = browserDownloadURL
        self.contentType = contentType
        self.digest = digest
    }

    /// Extracts lowercase hex SHA-256 from GitHub's `"sha256:<hex>"` digest field if present.
    public var sha256Hex: String? {
        guard let digest, digest.lowercased().hasPrefix("sha256:") else { return nil }
        let hex = String(digest.dropFirst("sha256:".count)).lowercased()
        return hex.count == 64 ? hex : nil
    }
}

public struct GitHubReleaseDTO: Codable, Sendable, Equatable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let draft: Bool
    public let prerelease: Bool
    public let publishedAt: String?
    public let htmlURL: URL
    public let assets: [GitHubReleaseAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case draft
        case prerelease
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case assets
    }

    public init(
        tagName: String,
        name: String? = nil,
        body: String? = nil,
        draft: Bool = false,
        prerelease: Bool = false,
        publishedAt: String? = nil,
        htmlURL: URL,
        assets: [GitHubReleaseAssetDTO]
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.draft = draft
        self.prerelease = prerelease
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.assets = assets
    }

    public var parsedVersion: AppSemanticVersion? {
        AppSemanticVersion(tagName)
    }

    public var manifestAsset: GitHubReleaseAssetDTO? {
        assets.first { $0.name.lowercased().hasSuffix(".manifest.json") }
    }

    public var zipAsset: GitHubReleaseAssetDTO? {
        assets.first { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macos") }
            ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    public var publishedDate: Date? {
        guard let publishedAt else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: publishedAt) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: publishedAt)
    }
}

public enum AppUpdateReleaseSelector {
    /// Picks the highest-versioned non-draft, non-prerelease `macos-v*` release that contains a downloadable payload.
    public static func latestMacOSRelease(from releases: [GitHubReleaseDTO]) -> GitHubReleaseDTO? {
        let candidates = releases.filter { release in
            guard !release.draft, !release.prerelease else { return false }
            guard release.tagName.lowercased().hasPrefix("macos-v") else { return false }
            guard release.parsedVersion != nil else { return false }
            return release.manifestAsset != nil || release.zipAsset != nil
        }

        return candidates.max { lhs, rhs in
            let lVer = lhs.parsedVersion
            let rVer = rhs.parsedVersion
            if let lVer, let rVer, lVer != rVer {
                return lVer < rVer
            }
            let lDate = lhs.publishedDate ?? .distantPast
            let rDate = rhs.publishedDate ?? .distantPast
            return lDate < rDate
        }
    }
}

// MARK: - Delta Manifest Models

public enum AppUpdateEntryKind: String, Codable, Sendable, Equatable {
    case file
    case symlink
    case directory
}

public struct AppUpdateManifestFile: Codable, Sendable, Equatable {
    public let path: String
    public let kind: AppUpdateEntryKind
    public let sha256: String?
    public let size: Int64
    public let mode: Int
    public let symlinkTarget: String?
    public let zipDataOffset: Int64?
    public let zipCompressedSize: Int64?
    public let zipCompressionMethod: Int?

    public init(
        path: String,
        kind: AppUpdateEntryKind,
        sha256: String? = nil,
        size: Int64 = 0,
        mode: Int = 0o644,
        symlinkTarget: String? = nil,
        zipDataOffset: Int64? = nil,
        zipCompressedSize: Int64? = nil,
        zipCompressionMethod: Int? = nil
    ) {
        self.path = path
        self.kind = kind
        self.sha256 = sha256
        self.size = size
        self.mode = mode
        self.symlinkTarget = symlinkTarget
        self.zipDataOffset = zipDataOffset
        self.zipCompressedSize = zipCompressedSize
        self.zipCompressionMethod = zipCompressionMethod
    }

    /// True if this file can be fetched via HTTP Range request directly from the release `.zip`.
    public var supportsRangeFetch: Bool {
        guard kind == .file,
              let offset = zipDataOffset, offset >= 0,
              let compSize = zipCompressedSize, compSize >= 0,
              let method = zipCompressionMethod, (method == 0 || method == 8) else {
            return false
        }
        return true
    }
}

public struct AppUpdateDeltaDescriptor: Codable, Sendable, Equatable {
    public let fromVersion: String
    public let fromBuild: String
    public let assetName: String
    public let size: Int64
    public let sha256: String
    /// Map of relative path inside `Rowe.app` -> required SHA-256 of the currently installed file.
    public let patchedFiles: [String: String]
    /// Relative paths included in full inside the `.rwdelta` archive (local version does not matter).
    public let replacedFiles: [String]
    /// Relative paths removed compared to the previous version.
    public let removedFiles: [String]

    public init(
        fromVersion: String,
        fromBuild: String,
        assetName: String,
        size: Int64,
        sha256: String,
        patchedFiles: [String: String],
        replacedFiles: [String],
        removedFiles: [String] = []
    ) {
        self.fromVersion = fromVersion
        self.fromBuild = fromBuild
        self.assetName = assetName
        self.size = size
        self.sha256 = sha256
        self.patchedFiles = patchedFiles
        self.replacedFiles = replacedFiles
        self.removedFiles = removedFiles
    }
}

public struct AppUpdateManifest: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let version: String
    public let build: String
    public let tag: String
    public let arch: String
    public let minMacOS: String
    public let fullZipAsset: String
    public let fullZipSize: Int64
    public let fullZipSha256: String
    public let files: [AppUpdateManifestFile]
    public let deltas: [AppUpdateDeltaDescriptor]

    public init(
        schemaVersion: Int = 1,
        version: String,
        build: String,
        tag: String,
        arch: String = "arm64",
        minMacOS: String = "15.0",
        fullZipAsset: String,
        fullZipSize: Int64,
        fullZipSha256: String,
        files: [AppUpdateManifestFile],
        deltas: [AppUpdateDeltaDescriptor] = []
    ) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.build = build
        self.tag = tag
        self.arch = arch
        self.minMacOS = minMacOS
        self.fullZipAsset = fullZipAsset
        self.fullZipSize = fullZipSize
        self.fullZipSha256 = fullZipSha256
        self.files = files
        self.deltas = deltas
    }
}

/// Embedded `delta.json` inside a `.rwdelta` archive.
public struct AppUpdateDeltaPayload: Codable, Sendable, Equatable {
    public struct PatchOp: Codable, Sendable, Equatable {
        public let path: String
        public let oldSha256: String
        public let newSha256: String
        public let patchArchivePath: String
        public let mode: Int

        public init(path: String, oldSha256: String, newSha256: String, patchArchivePath: String, mode: Int) {
            self.path = path
            self.oldSha256 = oldSha256
            self.newSha256 = newSha256
            self.patchArchivePath = patchArchivePath
            self.mode = mode
        }
    }

    public struct ReplaceOp: Codable, Sendable, Equatable {
        public let path: String
        public let newSha256: String
        public let fileArchivePath: String
        public let mode: Int

        public init(path: String, newSha256: String, fileArchivePath: String, mode: Int) {
            self.path = path
            self.newSha256 = newSha256
            self.fileArchivePath = fileArchivePath
            self.mode = mode
        }
    }

    public let schemaVersion: Int
    public let fromVersion: String
    public let toVersion: String
    public let toBuild: String
    public let patches: [PatchOp]
    public let replacements: [ReplaceOp]
    public let removed: [String]

    public init(
        schemaVersion: Int = 1,
        fromVersion: String,
        toVersion: String,
        toBuild: String,
        patches: [PatchOp],
        replacements: [ReplaceOp],
        removed: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.fromVersion = fromVersion
        self.toVersion = toVersion
        self.toBuild = toBuild
        self.patches = patches
        self.replacements = replacements
        self.removed = removed
    }
}

// MARK: - Local Bundle Inventory

public struct LocalBundleEntry: Sendable, Equatable {
    public let path: String
    public let kind: AppUpdateEntryKind
    public let sha256: String?
    public let size: Int64
    public let mode: Int
    public let symlinkTarget: String?

    public init(
        path: String,
        kind: AppUpdateEntryKind,
        sha256: String? = nil,
        size: Int64 = 0,
        mode: Int = 0o644,
        symlinkTarget: String? = nil
    ) {
        self.path = path
        self.kind = kind
        self.sha256 = sha256
        self.size = size
        self.mode = mode
        self.symlinkTarget = symlinkTarget
    }
}

public enum AppUpdateError: LocalizedError, Sendable, Equatable {
    case unsupportedArchitecture(expected: String, current: String)
    case noDownloadableAsset
    case invalidManifest(String)
    case decompressionFailed(String)
    case checksumMismatch(path: String, expected: String, actual: String)
    case missingFile(String)
    case patchApplicationFailed(String)
    case codeSignatureInvalid(String)
    case notRunningFromAppBundle
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedArchitecture(let expected, let current):
            return "This release is built for \(expected), but your Mac is \(current)."
        case .noDownloadableAsset:
            return "No compatible macOS update package was found on this GitHub release."
        case .invalidManifest(let detail):
            return "Update manifest is invalid: \(detail)"
        case .decompressionFailed(let detail):
            return "Failed to decompress update data: \(detail)"
        case .checksumMismatch(let path, _, _):
            return "Integrity check failed for \(path). Please try downloading again."
        case .missingFile(let path):
            return "Staged update is missing required file: \(path)."
        case .patchApplicationFailed(let detail):
            return "Failed to apply binary delta patch: \(detail)"
        case .codeSignatureInvalid(let detail):
            return "Updated app bundle verification failed: \(detail)"
        case .notRunningFromAppBundle:
            return "In-app updates require running Rowe from a packaged .app bundle."
        case .networkError(let detail):
            return detail
        }
    }
}

// MARK: - Update Strategy & Planner

public enum AppUpdateStrategy: Sendable, Equatable {
    case binaryDelta(
        delta: AppUpdateDeltaDescriptor,
        downloadURL: URL,
        downloadBytes: Int64,
        fullBytes: Int64,
        reusedFiles: Int
    )
    case rangeFileDelta(
        zipURL: URL,
        filesToDownload: [AppUpdateManifestFile],
        reusedFiles: [AppUpdateManifestFile],
        downloadBytes: Int64,
        fullBytes: Int64
    )
    case fullArchive(
        zipURL: URL,
        downloadBytes: Int64,
        sha256: String?
    )

    public var downloadBytes: Int64 {
        switch self {
        case .binaryDelta(_, _, let bytes, _, _): return bytes
        case .rangeFileDelta(_, _, _, let bytes, _): return bytes
        case .fullArchive(_, let bytes, _): return bytes
        }
    }

    public var fullPackageBytes: Int64 {
        switch self {
        case .binaryDelta(_, _, _, let full, _): return full
        case .rangeFileDelta(_, _, _, _, let full): return full
        case .fullArchive(_, let bytes, _): return bytes
        }
    }

    public var isIncremental: Bool {
        switch self {
        case .binaryDelta, .rangeFileDelta: return true
        case .fullArchive: return false
        }
    }

    public var savedPercent: Int {
        let full = fullPackageBytes
        guard full > 0, downloadBytes < full else { return 0 }
        return max(1, min(99, Int(round(Double(full - downloadBytes) / Double(full) * 100.0))))
    }

    public var shortBadgeText: String {
        let dl = ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file)
        switch self {
        case .binaryDelta:
            return "Delta patch · \(dl)"
        case .rangeFileDelta(_, let files, _, _, _):
            let noun = files.count == 1 ? "changed file" : "changed files"
            return "\(files.count) \(noun) · \(dl)"
        case .fullArchive:
            return "Full package · \(dl)"
        }
    }

    public var savingsDescription: String? {
        let pct = savedPercent
        guard isIncremental, pct > 0 else { return nil }
        let full = ByteCountFormatter.string(fromByteCount: fullPackageBytes, countStyle: .file)
        return "\(pct)% smaller than \(full) full download"
    }
}

public enum AppUpdatePlanner {
    /// Selects the smallest verified update strategy from Tier 1 (binary delta),
    /// Tier 2 (HTTP Range file-level delta), or Tier 3 (full zip archive).
    public static func plan(
        manifest: AppUpdateManifest?,
        localInventory: [String: LocalBundleEntry],
        releaseAssets: [GitHubReleaseAssetDTO],
        currentArch: String = currentHostArchitecture
    ) throws -> AppUpdateStrategy {
        let assetsByName = Dictionary(uniqueKeysWithValues: releaseAssets.map { ($0.name, $0) })

        guard let manifest else {
            guard let zip = releaseAssets.first(where: { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macos") })
                    ?? releaseAssets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) else {
                throw AppUpdateError.noDownloadableAsset
            }
            return .fullArchive(zipURL: zip.browserDownloadURL, downloadBytes: zip.size, sha256: zip.sha256Hex)
        }

        if manifest.arch != "universal" && manifest.arch != currentArch {
            throw AppUpdateError.unsupportedArchitecture(expected: manifest.arch, current: currentArch)
        }

        let regularManifestFiles = manifest.files.filter { $0.kind == .file }
        let fullZipAsset = assetsByName[manifest.fullZipAsset]
        let fullBytes = max(manifest.fullZipSize, fullZipAsset?.size ?? 0)

        // Evaluate Tier 2 (Range file-level delta) first so we can compare its size against Tier 1.
        var rangeCandidate: AppUpdateStrategy?
        if let zipAsset = fullZipAsset {
            var toDownload: [AppUpdateManifestFile] = []
            var reused: [AppUpdateManifestFile] = []
            var allDownloadableViaRange = true

            for entry in regularManifestFiles {
                if let local = localInventory[entry.path],
                   local.kind == .file,
                   let localSha = local.sha256,
                   let targetSha = entry.sha256,
                   localSha == targetSha {
                    reused.append(entry)
                } else {
                    if !entry.supportsRangeFetch {
                        allDownloadableViaRange = false
                        break
                    }
                    toDownload.append(entry)
                }
            }

            if allDownloadableViaRange {
                let rangeDownloadBytes = toDownload.reduce(Int64(0)) { $0 + ($1.zipCompressedSize ?? 0) }
                // Use range delta whenever we skip at least one byte vs full zip (or 0 bytes when only metadata/symlinks changed).
                if !reused.isEmpty && rangeDownloadBytes < fullBytes {
                    rangeCandidate = .rangeFileDelta(
                        zipURL: zipAsset.browserDownloadURL,
                        filesToDownload: toDownload,
                        reusedFiles: reused,
                        downloadBytes: rangeDownloadBytes,
                        fullBytes: fullBytes
                    )
                }
            }
        }

        // Evaluate Tier 1 (Binary bsdiff delta): valid only if EVERY patched source file AND EVERY untouched file matches locally.
        var bestBinaryDelta: AppUpdateStrategy?
        for delta in manifest.deltas {
            guard let asset = assetsByName[delta.assetName] else { continue }
            guard isDeltaCompatible(delta: delta, manifestFiles: regularManifestFiles, localInventory: localInventory) else {
                continue
            }
            let deltaBytes = min(delta.size > 0 ? delta.size : asset.size, asset.size > 0 ? asset.size : delta.size)
            guard deltaBytes > 0, deltaBytes < fullBytes else { continue }
            let replacedSet = Set(delta.replacedFiles)
            let reusedCount = regularManifestFiles.reduce(0) { count, entry in
                if delta.patchedFiles[entry.path] == nil && !replacedSet.contains(entry.path) {
                    return count + 1
                }
                return count
            }
            let candidate = AppUpdateStrategy.binaryDelta(
                delta: delta,
                downloadURL: asset.browserDownloadURL,
                downloadBytes: deltaBytes,
                fullBytes: fullBytes,
                reusedFiles: reusedCount
            )
            if bestBinaryDelta == nil || deltaBytes < bestBinaryDelta!.downloadBytes {
                bestBinaryDelta = candidate
            }
        }

        // Pick whichever incremental strategy downloads fewer bytes!
        switch (bestBinaryDelta, rangeCandidate) {
        case let (.some(binary), .some(range)):
            return binary.downloadBytes <= range.downloadBytes ? binary : range
        case let (.some(binary), .none):
            return binary
        case let (.none, .some(range)):
            return range
        case (.none, .none):
            guard let zipAsset = fullZipAsset ?? releaseAssets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) else {
                throw AppUpdateError.noDownloadableAsset
            }
            return .fullArchive(
                zipURL: zipAsset.browserDownloadURL,
                downloadBytes: zipAsset.size > 0 ? zipAsset.size : manifest.fullZipSize,
                sha256: manifest.fullZipSha256.isEmpty ? zipAsset.sha256Hex : manifest.fullZipSha256
            )
        }
    }

    private static func isDeltaCompatible(
        delta: AppUpdateDeltaDescriptor,
        manifestFiles: [AppUpdateManifestFile],
        localInventory: [String: LocalBundleEntry]
    ) -> Bool {
        // 1. Every patched file must exist locally with the exact required source SHA-256.
        for (path, requiredOldSha) in delta.patchedFiles {
            guard let local = localInventory[path],
                  local.kind == .file,
                  local.sha256 == requiredOldSha else {
                return false
            }
        }

        // 2. Every file in the target manifest that is NOT patched and NOT replaced must already exist unchanged locally.
        let replacedSet = Set(delta.replacedFiles)
        for entry in manifestFiles {
            if delta.patchedFiles[entry.path] != nil || replacedSet.contains(entry.path) {
                continue
            }
            guard let local = localInventory[entry.path],
                  local.kind == .file,
                  let localSha = local.sha256,
                  let targetSha = entry.sha256,
                  localSha == targetSha else {
                return false
            }
        }
        return true
    }

    public static var currentHostArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

// MARK: - HTTP Range Coalescing

public struct AppUpdateRangeSlice: Sendable, Equatable {
    public let file: AppUpdateManifestFile
    /// Byte offset of this file's compressed payload relative to the batch's `startOffset`.
    public let relativeOffset: Int
    public let length: Int

    public init(file: AppUpdateManifestFile, relativeOffset: Int, length: Int) {
        self.file = file
        self.relativeOffset = relativeOffset
        self.length = length
    }
}

public struct AppUpdateRangeBatch: Sendable, Equatable {
    public let startOffset: Int64
    /// Inclusive end offset for HTTP `Range: bytes=startOffset-endOffset`.
    public let endOffset: Int64
    public let slices: [AppUpdateRangeSlice]

    public var byteLength: Int64 { endOffset - startOffset + 1 }

    public var httpRangeHeaderValue: String {
        "bytes=\(startOffset)-\(endOffset)"
    }
}

public enum AppUpdateRangeBatcher {
    /// Sorts files by zip offset and merges adjacent ranges separated by at most `maxGapBytes`
    /// while capping each HTTP Range request at `maxBatchBytes` (unless a single file exceeds it).
    public static func coalesce(
        files: [AppUpdateManifestFile],
        maxGapBytes: Int64 = 8 * 1024,
        maxBatchBytes: Int64 = 4 * 1024 * 1024
    ) -> [AppUpdateRangeBatch] {
        let sorted = files
            .filter { $0.supportsRangeFetch && ($0.zipCompressedSize ?? 0) > 0 }
            .sorted { ($0.zipDataOffset ?? 0) < ($1.zipDataOffset ?? 0) }

        guard !sorted.isEmpty else { return [] }

        var batches: [AppUpdateRangeBatch] = []
        var curStart: Int64 = sorted[0].zipDataOffset!
        var curEnd: Int64 = curStart + sorted[0].zipCompressedSize! - 1
        var curFiles: [AppUpdateManifestFile] = [sorted[0]]

        func flush() {
            let slices = curFiles.map { file in
                AppUpdateRangeSlice(
                    file: file,
                    relativeOffset: Int(file.zipDataOffset! - curStart),
                    length: Int(file.zipCompressedSize!)
                )
            }
            batches.append(AppUpdateRangeBatch(startOffset: curStart, endOffset: curEnd, slices: slices))
        }

        for file in sorted.dropFirst() {
            let fStart = file.zipDataOffset!
            let fLen = file.zipCompressedSize!
            let fEnd = fStart + fLen - 1
            let gap = fStart - (curEnd + 1)
            let proposedLength = fEnd - curStart + 1

            if gap >= 0 && gap <= maxGapBytes && proposedLength <= maxBatchBytes {
                curEnd = max(curEnd, fEnd)
                curFiles.append(file)
            } else {
                flush()
                curStart = fStart
                curEnd = fEnd
                curFiles = [file]
            }
        }
        flush()
        return batches
    }
}

// MARK: - Raw DEFLATE Decompression (ZIP Method 8)

public enum AppUpdateCompression {
    /// Decompresses a raw RFC 1951 DEFLATE stream (ZIP compression method 8) using Apple's Compression framework.
    public static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 {
            return Data()
        }
        guard !compressed.isEmpty else {
            throw AppUpdateError.decompressionFailed("Empty compressed payload for non-empty file.")
        }

        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }
        var stream = compression_stream(
            dst_ptr: dummy,
            dst_size: 0,
            src_ptr: UnsafePointer(dummy),
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus == COMPRESSION_STATUS_OK else {
            throw AppUpdateError.decompressionFailed("compression_stream_init failed (\(initStatus)).")
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        output.reserveCapacity(max(0, expectedSize))

        try compressed.withUnsafeBytes { rawSrc in
            guard let srcBase = rawSrc.bindMemory(to: UInt8.self).baseAddress else {
                throw AppUpdateError.decompressionFailed("Invalid source buffer.")
            }
            stream.src_ptr = srcBase
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_OK {
                    if produced == 0 && stream.src_size == 0 {
                        throw AppUpdateError.decompressionFailed("Unexpected EOF during DEFLATE stream.")
                    }
                } else {
                    throw AppUpdateError.decompressionFailed("compression_stream_process returned error (\(status)).")
                }
            }
        }

        guard output.count == expectedSize else {
            throw AppUpdateError.decompressionFailed("Size mismatch: expected \(expectedSize) bytes, got \(output.count).")
        }
        return output
    }
}

// MARK: - Bundle Scanner & Verifier

public enum AppUpdateBundleInspector {
    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Scans all entries inside a `.app` bundle directory without following symlinks.
    public static func scanBundle(at bundleURL: URL) throws -> [String: LocalBundleEntry] {
        let fm = FileManager.default
        let resolvedRoot = bundleURL.resolvingSymlinksInPath()

        guard let enumerator = fm.enumerator(atPath: resolvedRoot.path) else {
            throw AppUpdateError.invalidManifest("Unable to enumerate bundle at \(bundleURL.path).")
        }

        var inventory: [String: LocalBundleEntry] = [:]
        while let relPath = enumerator.nextObject() as? String {
            guard !relPath.isEmpty else { continue }
            let itemURL = resolvedRoot.appendingPathComponent(relPath)
            let itemPath = itemURL.path

            let attrs = try fm.attributesOfItem(atPath: itemPath)
            let fileType = attrs[.type] as? FileAttributeType
            let posixMode = (attrs[.posixPermissions] as? Int) ?? 0o644

            if fileType == .typeSymbolicLink {
                enumerator.skipDescendants()
                let target = try fm.destinationOfSymbolicLink(atPath: itemPath)
                inventory[relPath] = LocalBundleEntry(
                    path: relPath,
                    kind: .symlink,
                    sha256: nil,
                    size: 0,
                    mode: posixMode,
                    symlinkTarget: target
                )
            } else if fileType == .typeDirectory {
                inventory[relPath] = LocalBundleEntry(
                    path: relPath,
                    kind: .directory,
                    sha256: nil,
                    size: 0,
                    mode: posixMode
                )
            } else if fileType == .typeRegular {
                let sha = try sha256Hex(ofFileAt: itemURL)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                inventory[relPath] = LocalBundleEntry(
                    path: relPath,
                    kind: .file,
                    sha256: sha,
                    size: size,
                    mode: posixMode
                )
            }
        }
        return inventory
    }
}

public enum AppUpdateBundleVerifier {
    /// Verifies that every entry in `manifest` exists inside `stagedBundleURL` with matching SHA-256 and symlink targets.
    public static func verifyBundle(at stagedBundleURL: URL, against manifest: AppUpdateManifest) throws {
        let fm = FileManager.default
        for entry in manifest.files {
            // Prevent path traversal attacks in untrusted manifests.
            guard !entry.path.isEmpty,
                  !entry.path.hasPrefix("/"),
                  !entry.path.split(separator: "/").contains("..") else {
                throw AppUpdateError.invalidManifest("Unsafe relative path: \(entry.path)")
            }

            let targetURL = stagedBundleURL.appendingPathComponent(entry.path)
            let attrs: [FileAttributeKey: Any]
            do {
                attrs = try fm.attributesOfItem(atPath: targetURL.path)
            } catch {
                throw AppUpdateError.missingFile(entry.path)
            }

            let fileType = attrs[.type] as? FileAttributeType
            switch entry.kind {
            case .directory:
                guard fileType == .typeDirectory else {
                    throw AppUpdateError.invalidManifest("Expected directory at \(entry.path).")
                }
            case .symlink:
                guard fileType == .typeSymbolicLink else {
                    throw AppUpdateError.invalidManifest("Expected symlink at \(entry.path).")
                }
                let actualTarget = try fm.destinationOfSymbolicLink(atPath: targetURL.path)
                if let expectedTarget = entry.symlinkTarget, actualTarget != expectedTarget {
                    throw AppUpdateError.checksumMismatch(path: entry.path, expected: expectedTarget, actual: actualTarget)
                }
            case .file:
                guard fileType == .typeRegular else {
                    throw AppUpdateError.invalidManifest("Expected regular file at \(entry.path).")
                }
                if let expectedSha = entry.sha256 {
                    let actualSha = try AppUpdateBundleInspector.sha256Hex(ofFileAt: targetURL)
                    if actualSha != expectedSha {
                        throw AppUpdateError.checksumMismatch(path: entry.path, expected: expectedSha, actual: actualSha)
                    }
                }
            }
        }
    }
}
