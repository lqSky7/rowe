import Foundation
import XCTest
import CoreText
import ImageIO
@testable import RoweCore

final class DocumentEditionsTests: XCTestCase {
    func testGalleryDiscoveryIsCuratedButOldIDsStillResolve() throws {
        let offered = ThemePreset.builtInPresets
        XCTAssertEqual(offered.first?.id, "original")
        XCTAssertEqual(Set(offered.map(\.id)).count, 25)
        XCTAssertEqual(offered.filter(EditionShelf.prints.includes).count, 6)
        XCTAssertEqual(offered.filter(EditionShelf.papers.includes).count, 19)
        XCTAssertEqual(Set(offered.map(\.name)).count, offered.count)
        for old in ThemePreset.retiredCatalog where old.id != "original" {
            XCTAssertFalse(offered.contains { $0.id == old.id })
            XCTAssertEqual(ThemePreset.named(old.id), old)
            let oldBytes = try JSONEncoder().encode(old.style)
            XCTAssertEqual(try JSONDecoder().decode(DocumentStyle.self, from: oldBytes), old.style)
            assertReadable(old)
        }
        for p in offered where p.id != "original" { assertReadable(p) }
    }

    private func assertReadable(_ p: ThemePreset, file: StaticString = #filePath, line: UInt = #line) {
        for dark in [false, true] {
            let style = p.style.resolved(forDarkAppearance: dark)
            XCTAssertEqual(style.explicitPaperIsLight, !dark, p.id, file: file, line: line)
            guard let paper = style.documentColorHex, let ink = style.safeTextColorHex else {
                return XCTFail("Missing paper/ink: \(p.id)", file: file, line: line)
            }
            func luminance(_ hex: String) -> Double {
                guard hex.first == "#", hex.count == 7, let rgb = UInt32(hex.dropFirst(), radix: 16) else { return .nan }
                func channel(_ shift: Int) -> Double {
                    let x = Double((rgb >> shift) & 255) / 255
                    return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
            }
            let a = luminance(paper), b = luminance(ink)
            XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 7, "\(p.id): \(paper), \(ink)", file: file, line: line)
        }
    }

    func testMixedVersionDocumentAndSyncPayloadCanRoundTrip() throws {
        for family in FontFamily.allCases {
            var doc = RoweDocument(spaceId: "test", title: "Typesetter")
            doc.style = try XCTUnwrap(ThemePreset.named("tideland")).style
            doc.style.fontFamily = family
            let disk = try JSONEncoder().encode(doc)
            let restored = try JSONDecoder().decode(RoweDocument.self, from: disk)
            XCTAssertEqual(restored.style, doc.style)
            let payload = WorkspaceStore.SyncDocumentPayloadEnvelope(blocks: [], style: doc.style,
                isClassDocument: nil, lastClassPageDateKey: nil, classCardStyle: nil)
            let bytes = try JSONEncoder().encode(payload)
            let restoredPayload = try JSONDecoder().decode(WorkspaceStore.SyncDocumentPayloadEnvelope.self, from: bytes)
            XCTAssertEqual(restoredPayload.style, doc.style)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            let style = try XCTUnwrap(fields["style"] as? [String: Any])
            XCTAssertEqual(style["fontFamily"] as? String, family.legacyCompatibleFamily.rawValue)
            var oldClient = style
            oldClient["preferredFontFamily"] = nil
            let old = try JSONSerialization.data(withJSONObject: oldClient)
            XCTAssertEqual(try JSONDecoder().decode(DocumentStyle.self, from: old).fontFamily, family.legacyCompatibleFamily)
        }
    }

    func testUnknownFontDoesNotDiscardDocumentAndExplicitOverrideSurvives() throws {
        let unknown = Data(##"{"themeId":"future","fontFamily":"Not Installed","documentColorHex":"#E9DABA"}"##.utf8)
        let decoded = try JSONDecoder().decode(DocumentStyle.self, from: unknown)
        XCTAssertEqual(decoded.fontFamily, .system)
        XCTAssertEqual(decoded.resolved(forDarkAppearance: true), decoded)
        var custom = try XCTUnwrap(ThemePreset.named("tideland")).style
        custom.documentColorHex = "#123456"
        custom.textColorHex = "#ABCDEF"
        custom.backdropColorsHex = ["#BB9977"]
        custom.customBackdropBase64 = "existing"
        custom.isWidePage = true
        XCTAssertEqual(custom.resolved(forDarkAppearance: true), custom)
        // New font metadata from a stale client must not mask a later compatible edit.
        let edited = Data(#"{"fontFamily":"Round","preferredFontFamily":"Iowan Old Style"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DocumentStyle.self, from: edited).fontFamily, .rounded)
    }

    func testNamedNewFontFacesOnThisAppleHost() {
        for family in FontFamily.allCases where family != family.legacyCompatibleFamily {
            for bold in [false, true] {
                guard let ps = family.postScriptName(bold: bold) else { return XCTFail("Missing face: \(family)") }
                let font = CTFontCreateWithName(ps as CFString, 14, nil)
                XCTAssertEqual(CTFontCopyPostScriptName(font) as String, ps)
            }
        }
    }

    func testOriginalBundledArtIsIdenticalOnBothPlatforms() throws {
        let repoApp = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: repoApp.appendingPathComponent("RoweIOS/project.yml").path),
                          "Running a standalone copy of RoweCore.")
        let names = ThemePreset.builtInPresets.compactMap(\.style.coverImageName)
        XCTAssertEqual(Set(names).count, 6)
        for name in names {
            let relative = "Resources/Wallpapers/\(name).jpg"
            let ios = try Data(contentsOf: repoApp.appendingPathComponent("RoweIOS/\(relative)"))
            let mac = try Data(contentsOf: repoApp.appendingPathComponent("RoweMacOS/\(relative)"))
            XCTAssertEqual(ios, mac, name)
            XCTAssertLessThan(ios.count, 600_000, name)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(ios as CFData, nil))
            let thumb = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 448
            ] as CFDictionary))
            XCTAssertEqual(max(thumb.width, thumb.height), 448, name)
        }
    }

    func testHTMLIsPortableAdaptiveAndDoesNotInjectArbitraryColorStrings() async throws {
        let exporter = ExportServiceActor()
        var doc = RoweDocument(spaceId: "x", title: "Journal")
        doc.style = try XCTUnwrap(ThemePreset.named("tideland")).style
        let html = await exporter.exportHTML(document: doc)
        let night = doc.style.resolved(forDarkAppearance: true)
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(html.contains(try XCTUnwrap(night.documentColorHex)))
        XCTAssertTrue(html.contains("Iowan Old Style"))
        doc.style.documentColorHex = "</style><unsafe-marker>"
        let invalid = await exporter.exportHTML(document: doc)
        XCTAssertFalse(invalid.contains("unsafe-marker"))
    }
}
