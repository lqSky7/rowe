import Foundation
import XCTest
@testable import RoweCore

final class AppUpdateEngineTests: XCTestCase {

    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(AppSemanticVersion("macos-v1.0.115")?.rawValue, "1.0.115")
        XCTAssertEqual(AppSemanticVersion("v1.0"), AppSemanticVersion("1.0.0"))
        XCTAssertLessThan(AppSemanticVersion("1.0.9")!, AppSemanticVersion("1.0.10")!)
        XCTAssertLessThan(AppSemanticVersion("1.0.115")!, AppSemanticVersion("1.1.0")!)

        XCTAssertTrue(AppSemanticVersion.isNewer(remoteVersion: "1.0.116", remoteBuild: "117", than: "1.0.115", currentBuild: "116"))
        XCTAssertTrue(AppSemanticVersion.isNewer(remoteVersion: "1.0.115", remoteBuild: "117", than: "1.0.115", currentBuild: "116"))
        XCTAssertFalse(AppSemanticVersion.isNewer(remoteVersion: "1.0.115", remoteBuild: "116", than: "1.0.115", currentBuild: "116"))
        XCTAssertFalse(AppSemanticVersion.isNewer(remoteVersion: "1.0.114", remoteBuild: "200", than: "1.0.115", currentBuild: "116"))
    }

    func testReleaseSelectorIgnoresIOSDraftsAndPrereleases() {
        let baseURL = URL(string: "https://github.com/lqSky7/rowe/releases/tag/test")!
        let assetURL = URL(string: "https://github.com/lqSky7/rowe/releases/download/test/Rowe.zip")!

        let releases = [
            GitHubReleaseDTO(
                tagName: "ios-v1.0.200",
                name: "Rowe iOS 1.0.200",
                htmlURL: baseURL,
                assets: [GitHubReleaseAssetDTO(name: "Rowe-1.0.200.ipa", size: 5_000_000, browserDownloadURL: assetURL)]
            ),
            GitHubReleaseDTO(
                tagName: "macos-v1.0.119",
                name: "Draft macOS",
                draft: true,
                htmlURL: baseURL,
                assets: [GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.119.zip", size: 22_000_000, browserDownloadURL: assetURL)]
            ),
            GitHubReleaseDTO(
                tagName: "macos-v1.0.118",
                name: "Beta macOS",
                prerelease: true,
                htmlURL: baseURL,
                assets: [GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.118.zip", size: 22_000_000, browserDownloadURL: assetURL)]
            ),
            GitHubReleaseDTO(
                tagName: "macos-v1.0.114",
                name: "Rowe macOS 1.0.114",
                htmlURL: baseURL,
                assets: [GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.114.zip", size: 22_000_000, browserDownloadURL: assetURL)]
            ),
            GitHubReleaseDTO(
                tagName: "macos-v1.0.116",
                name: "Rowe macOS 1.0.116",
                htmlURL: baseURL,
                assets: [
                    GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.116.zip", size: 22_000_000, browserDownloadURL: assetURL),
                    GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.116.manifest.json", size: 12_000, browserDownloadURL: assetURL)
                ]
            )
        ]

        let selected = AppUpdateReleaseSelector.latestMacOSRelease(from: releases)
        XCTAssertEqual(selected?.tagName, "macos-v1.0.116")
    }

    func testPlannerChoosesBinaryDeltaWhenMatchingAndFallsBackToRangeDeltaOtherwise() throws {
        let zipURL = URL(string: "https://example.com/Rowe-macOS-1.0.116.zip")!
        let deltaURL = URL(string: "https://example.com/Rowe-macOS-1.0.115-to-1.0.116.rwdelta")!

        let manifest = AppUpdateManifest(
            version: "1.0.116",
            build: "117",
            tag: "macos-v1.0.116",
            arch: "arm64",
            fullZipAsset: "Rowe-macOS-1.0.116.zip",
            fullZipSize: 22_000_000,
            fullZipSha256: String(repeating: "a", count: 64),
            files: [
                AppUpdateManifestFile(
                    path: "Contents/MacOS/Rowe",
                    kind: .file,
                    sha256: "new_bin_sha",
                    size: 28_000_000,
                    mode: 0o755,
                    zipDataOffset: 100,
                    zipCompressedSize: 8_000_000,
                    zipCompressionMethod: 8
                ),
                AppUpdateManifestFile(
                    path: "Contents/Resources/RoweMonths.png",
                    kind: .file,
                    sha256: "same_res_sha",
                    size: 3_700_000,
                    mode: 0o644,
                    zipDataOffset: 8_000_200,
                    zipCompressedSize: 3_700_000,
                    zipCompressionMethod: 8
                ),
                AppUpdateManifestFile(
                    path: "Contents/Info.plist",
                    kind: .file,
                    sha256: "new_plist_sha",
                    size: 1_800,
                    mode: 0o644,
                    zipDataOffset: 11_700_300,
                    zipCompressedSize: 800,
                    zipCompressionMethod: 8
                )
            ],
            deltas: [
                AppUpdateDeltaDescriptor(
                    fromVersion: "1.0.115",
                    fromBuild: "116",
                    assetName: "Rowe-macOS-1.0.115-to-1.0.116.rwdelta",
                    size: 2_100_000,
                    sha256: String(repeating: "d", count: 64),
                    patchedFiles: ["Contents/MacOS/Rowe": "old_bin_sha"],
                    replacedFiles: ["Contents/Info.plist"]
                )
            ]
        )

        let assets = [
            GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.116.zip", size: 22_000_000, browserDownloadURL: zipURL),
            GitHubReleaseAssetDTO(name: "Rowe-macOS-1.0.115-to-1.0.116.rwdelta", size: 2_100_000, browserDownloadURL: deltaURL)
        ]

        // Case 1: Installed v1.0.115 matches binary delta source hashes -> picks Tier 1 binaryDelta (~2.1 MB).
        let matchingLocal: [String: LocalBundleEntry] = [
            "Contents/MacOS/Rowe": LocalBundleEntry(path: "Contents/MacOS/Rowe", kind: .file, sha256: "old_bin_sha", size: 27_900_000, mode: 0o755),
            "Contents/Resources/RoweMonths.png": LocalBundleEntry(path: "Contents/Resources/RoweMonths.png", kind: .file, sha256: "same_res_sha", size: 3_700_000, mode: 0o644),
            "Contents/Info.plist": LocalBundleEntry(path: "Contents/Info.plist", kind: .file, sha256: "old_plist_sha", size: 1_800, mode: 0o644)
        ]
        let plan1 = try AppUpdatePlanner.plan(manifest: manifest, localInventory: matchingLocal, releaseAssets: assets, currentArch: "arm64")
        guard case .binaryDelta(let chosenDelta, _, let dlBytes, let fullBytes, let reusedCount) = plan1 else {
            return XCTFail("Expected binaryDelta strategy, got \(plan1)")
        }
        XCTAssertEqual(chosenDelta.fromVersion, "1.0.115")
        XCTAssertEqual(dlBytes, 2_100_000)
        XCTAssertEqual(fullBytes, 22_000_000)
        XCTAssertEqual(reusedCount, 1)
        XCTAssertEqual(plan1.savedPercent, 90)

        // Case 2: Installed older/custom binary does not match old_bin_sha, but resources are unchanged -> Tier 2 rangeFileDelta (~8 MB, skipping 3.7 MB PNG).
        let olderLocal: [String: LocalBundleEntry] = [
            "Contents/MacOS/Rowe": LocalBundleEntry(path: "Contents/MacOS/Rowe", kind: .file, sha256: "ancient_bin_sha", size: 25_000_000, mode: 0o755),
            "Contents/Resources/RoweMonths.png": LocalBundleEntry(path: "Contents/Resources/RoweMonths.png", kind: .file, sha256: "same_res_sha", size: 3_700_000, mode: 0o644),
            "Contents/Info.plist": LocalBundleEntry(path: "Contents/Info.plist", kind: .file, sha256: "ancient_plist_sha", size: 1_700, mode: 0o644)
        ]
        let plan2 = try AppUpdatePlanner.plan(manifest: manifest, localInventory: olderLocal, releaseAssets: assets, currentArch: "arm64")
        guard case .rangeFileDelta(_, let toDownload, let reused, let rangeBytes, _) = plan2 else {
            return XCTFail("Expected rangeFileDelta strategy, got \(plan2)")
        }
        XCTAssertEqual(toDownload.map(\.path).sorted(), ["Contents/Info.plist", "Contents/MacOS/Rowe"])
        XCTAssertEqual(reused.map(\.path), ["Contents/Resources/RoweMonths.png"])
        XCTAssertEqual(rangeBytes, 8_000_800)

        // Case 3: Wrong architecture throws unsupportedArchitecture.
        XCTAssertThrowsError(
            try AppUpdatePlanner.plan(manifest: manifest, localInventory: matchingLocal, releaseAssets: assets, currentArch: "x86_64")
        ) { err in
            XCTAssertEqual(err as? AppUpdateError, .unsupportedArchitecture(expected: "arm64", current: "x86_64"))
        }
    }

    func testRangeBatcherCoalescesAdjacentFilesAndSplitsLargeGaps() {
        let f1 = AppUpdateManifestFile(path: "a", kind: .file, sha256: "1", size: 100, mode: 0o644, zipDataOffset: 100, zipCompressedSize: 50, zipCompressionMethod: 8)
        let f2 = AppUpdateManifestFile(path: "b", kind: .file, sha256: "2", size: 200, mode: 0o644, zipDataOffset: 200, zipCompressedSize: 100, zipCompressionMethod: 8)
        let f3 = AppUpdateManifestFile(path: "c", kind: .file, sha256: "3", size: 300, mode: 0o644, zipDataOffset: 50_000, zipCompressedSize: 120, zipCompressionMethod: 8)

        let batches = AppUpdateRangeBatcher.coalesce(files: [f3, f1, f2], maxGapBytes: 1_024, maxBatchBytes: 10_000)
        XCTAssertEqual(batches.count, 2)

        XCTAssertEqual(batches[0].httpRangeHeaderValue, "bytes=100-299")
        XCTAssertEqual(batches[0].slices.count, 2)
        XCTAssertEqual(batches[0].slices[0].relativeOffset, 0)
        XCTAssertEqual(batches[0].slices[0].length, 50)
        XCTAssertEqual(batches[0].slices[1].relativeOffset, 100)
        XCTAssertEqual(batches[0].slices[1].length, 100)

        XCTAssertEqual(batches[1].httpRangeHeaderValue, "bytes=50000-50119")
        XCTAssertEqual(batches[1].slices.count, 1)
    }

    func testEndToEndPackagerAndRangeDeflateReconstruction() throws {
        #if os(macOS)
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("rowe-updater-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Locate scripts/package_macos_update.py relative to RoweCore test file.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RoweCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RoweCore
            .deletingLastPathComponent() // RoweApp
            .deletingLastPathComponent() // repo root
        let packagerScript = repoRoot.appendingPathComponent("scripts/package_macos_update.py")
        guard fm.fileExists(atPath: packagerScript.path) else {
            return XCTFail("Missing packager script at \(packagerScript.path)")
        }

        // Build synthetic v1 and v2 app bundles with shared large asset + changed binary + plist.
        let oldApp = tmp.appendingPathComponent("old/Rowe.app", isDirectory: true)
        let newApp = tmp.appendingPathComponent("new/Rowe.app", isDirectory: true)
        let sharedPayload = Data((0..<(128 * 1024)).map { UInt8($0 & 0xFF) })
        let oldBin = Data("OLD-BINARY-HEADER-".utf8) + Data(repeating: 0x41, count: 64 * 1024)
        let newBin = Data("NEW-BINARY-HEADER-".utf8) + Data(repeating: 0x41, count: 64 * 1024) + Data("TAIL".utf8)

        func writeSyntheticApp(at root: URL, version: String, build: String, binData: Data) throws {
            try fm.createDirectory(at: root.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>CFBundleShortVersionString</key><string>\(version)</string>
            <key>CFBundleVersion</key><string>\(build)</string>
            </dict></plist>
            """
            try plist.write(to: root.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
            let binURL = root.appendingPathComponent("Contents/MacOS/Rowe")
            try binData.write(to: binURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)
            try sharedPayload.write(to: root.appendingPathComponent("Contents/Resources/SharedAsset.bin"))
        }

        try writeSyntheticApp(at: oldApp, version: "1.0.115", build: "116", binData: oldBin)
        try writeSyntheticApp(at: newApp, version: "1.0.116", build: "117", binData: newBin)

        // Zip newApp with macOS ditto (exact same command as release-macos.yml).
        let zipURL = tmp.appendingPathComponent("Rowe-macOS-1.0.116.zip")
        let dittoProc = Process()
        dittoProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoProc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", newApp.path, zipURL.path]
        try dittoProc.run()
        dittoProc.waitUntilExit()
        XCTAssertEqual(dittoProc.terminationStatus, 0)

        // Run scripts/package_macos_update.py to generate manifest (+ optional .rwdelta if bsdiff present).
        let outDir = tmp.appendingPathComponent("out", isDirectory: true)
        let pyProc = Process()
        pyProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        pyProc.arguments = [
            packagerScript.path,
            "--app", newApp.path,
            "--zip", zipURL.path,
            "--version", "1.0.116",
            "--build", "117",
            "--tag", "macos-v1.0.116",
            "--arch", "arm64",
            "--out-dir", outDir.path,
            "--previous-app", oldApp.path
        ]
        try pyProc.run()
        pyProc.waitUntilExit()
        XCTAssertEqual(pyProc.terminationStatus, 0)

        // Decode manifest.json in Swift.
        let manifestData = try Data(contentsOf: outDir.appendingPathComponent("Rowe-macOS-1.0.116.manifest.json"))
        let manifest = try JSONDecoder().decode(AppUpdateManifest.self, from: manifestData)
        XCTAssertEqual(manifest.version, "1.0.116")
        XCTAssertEqual(manifest.build, "117")

        // Scan oldApp and plan Range-based update (by passing only the zip asset so we test Tier 2 directly).
        let oldInventory = try AppUpdateBundleInspector.scanBundle(at: oldApp)
        let zipSize = (try fm.attributesOfItem(atPath: zipURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let plan = try AppUpdatePlanner.plan(
            manifest: manifest,
            localInventory: oldInventory,
            releaseAssets: [GitHubReleaseAssetDTO(name: zipURL.lastPathComponent, size: zipSize, browserDownloadURL: zipURL)],
            currentArch: "arm64"
        )

        guard case .rangeFileDelta(_, let filesToDownload, let reusedFiles, _, _) = plan else {
            return XCTFail("Expected rangeFileDelta, got \(plan)")
        }
        XCTAssertEqual(reusedFiles.map(\.path), ["Contents/Resources/SharedAsset.bin"])
        XCTAssertEqual(filesToDownload.map(\.path).sorted(), ["Contents/Info.plist", "Contents/MacOS/Rowe"])

        // Reconstruct staged app by slicing exact byte ranges from zipURL + inflating with Compression framework + copying reused files!
        let stagedApp = tmp.appendingPathComponent("staged/Rowe.app", isDirectory: true)
        try fm.createDirectory(at: stagedApp, withIntermediateDirectories: true)
        for dir in manifest.files where dir.kind == .directory {
            try fm.createDirectory(at: stagedApp.appendingPathComponent(dir.path), withIntermediateDirectories: true)
        }

        let zipHandle = try FileHandle(forReadingFrom: zipURL)
        defer { try? zipHandle.close() }
        for batch in AppUpdateRangeBatcher.coalesce(files: filesToDownload) {
            try zipHandle.seek(toOffset: UInt64(batch.startOffset))
            let batchData = try zipHandle.read(upToCount: Int(batch.byteLength)) ?? Data()
            XCTAssertEqual(Int64(batchData.count), batch.byteLength)
            for slice in batch.slices {
                let raw = batchData.subdata(in: slice.relativeOffset..<(slice.relativeOffset + slice.length))
                let decoded = slice.file.zipCompressionMethod == 8
                    ? try AppUpdateCompression.inflateRawDeflate(raw, expectedSize: Int(slice.file.size))
                    : raw
                let dest = stagedApp.appendingPathComponent(slice.file.path)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try decoded.write(to: dest)
                try fm.setAttributes([.posixPermissions: slice.file.mode], ofItemAtPath: dest.path)
            }
        }
        for reused in reusedFiles {
            let dest = stagedApp.appendingPathComponent(reused.path)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: oldApp.appendingPathComponent(reused.path), to: dest)
            try fm.setAttributes([.posixPermissions: reused.mode], ofItemAtPath: dest.path)
        }

        // Verify reconstructed bundle passes 100% SHA-256 verification against manifest!
        try AppUpdateBundleVerifier.verifyBundle(at: stagedApp, against: manifest)
        #endif
    }
}
