import Foundation
import Testing
@testable import RoweCore

@Suite("Color Theory & Cross-Device Preferences Sync Tests")
struct ColorAndPreferencesSyncTests {
    private func luminance(of hex: String) -> Double {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt32(cleaned, radix: 16) else { return 0 }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    @Test("Graphite Dark Mode toggle tint stays clearly visible under a white switch thumb")
    func graphiteToggleContrastInDarkMode() {
        let darkTrackLum = luminance(of: AccentColorChoice.graphite.toggleTintHex(isDark: true))
        let resolvedLum = luminance(of: AccentColorChoice.graphite.resolvedHex(isDark: true))
        // Track must stay mid-tone (well below white) so the white thumb is always visible
        #expect(darkTrackLum < 0.55)
        #expect(darkTrackLum > 0.15)
        // Resolved accent remains high-contrast light pearl in Dark Mode with dark foreground glyphs
        #expect(resolvedLum > 0.80)
        #expect(AccentColorChoice.graphite.prefersDarkForeground(isDark: true) == true)
    }

    @Test("All Light Mode accent colors are airy pastels (except Graphite)")
    func lightModeColorsArePastel() {
        for choice in AccentColorChoice.allCases where choice != .graphite {
            let lum = luminance(of: choice.lightHex)
            #expect(lum >= 0.50, "Expected \(choice.rawValue) lightHex (\(choice.lightHex)) to be pastel (lum >= 0.50), got \(lum)")
            // And toggle track tints stay darker than pure white so white thumbs remain legible
            let trackLumDark = luminance(of: choice.toggleTintHex(isDark: true))
            let trackLumLight = luminance(of: choice.toggleTintHex(isDark: false))
            #expect(trackLumDark < 0.65)
            #expect(trackLumLight < 0.72)
        }
    }

    @Test("Updating accentColor creates a hidden synced preferences document excluded from visibleDocuments")
    @MainActor
    func accentColorUpdateCreatesHiddenPreferencesDoc() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-pref-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)

        store.updateSettings { $0.accentColor = .lavenderHaze }

        let prefDoc = store.documents.first(where: { $0.id == RoweDocument.preferencesDocumentId })
        #expect(prefDoc != nil)
        #expect(prefDoc?.isHiddenPreferencesDocument == true)
        #expect(!store.visibleDocuments.contains(where: { $0.id == RoweDocument.preferencesDocumentId }))
        #expect(store.hasPendingCloudSync == true)
    }

    @Test("Remote preferences document syncs accentColor across devices without creating Sync Conflict")
    @MainActor
    func remotePreferencesMergeAdoptsNewerAccentColor() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-pref-merge-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)
        store.updateSettings { $0.accentColor = .slateSky }

        let futureDate = Date().addingTimeInterval(30)
        let block = Block(
            id: "sys-pref-block-v1",
            documentId: RoweDocument.preferencesDocumentId,
            kind: .text,
            content: #"{"accentColor":"Baby Pink"}"#,
            updatedAt: futureDate
        )
        let env = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [block],
            style: nil,
            isClassDocument: nil,
            lastClassPageDateKey: nil,
            classCardStyle: nil
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let payloadJson = String(data: try enc.encode(env), encoding: .utf8) ?? "{}"
        let dto = SyncDocumentDTO(
            id: RoweDocument.preferencesDocumentId,
            spaceId: store.space.id,
            folderId: nil,
            title: "Preferences",
            isLocked: false,
            payloadJson: payloadJson,
            encryptedPayload: nil,
            isStarred: false,
            isTrashed: false,
            updatedAt: futureDate
        )

        let merged = store.mergeRemoteDocuments([dto], localDirtyIds: [RoweDocument.preferencesDocumentId])
        #expect(merged == true)
        #expect(store.settings.accentColor == .babyPink)
        #expect(store.syncConflictDocumentCount == 0)
    }

    @Test("AppSettings mascot properties default cleanly and decode backward-compatibly from legacy JSON")
    func mascotSettingsDefaultsAndBackwardCompatibility() throws {
        let defaults = AppSettings()
        #expect(defaults.showSidebarMascot == true)
        #expect(defaults.mascotShapeRaw == "circle")
        #expect(defaults.mascotStyleRaw == "plush")
        #expect(defaults.mascotColorRaw == "accent")
        #expect(defaults.mascotPlushTransitionRaw == "flip")

        // Legacy JSON missing all mascot keys must decode without throwing
        let legacyJSON = #"{"appearanceMode":"Dark","accentColor":"Slate Sky"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.showSidebarMascot == true)
        #expect(decoded.mascotShapeRaw == "circle")
        #expect(decoded.mascotStyleRaw == "plush")
        #expect(decoded.mascotColorRaw == "accent")
        #expect(decoded.mascotPlushTransitionRaw == "flip")

        // Round-trip custom mascot preferences
        var custom = defaults
        custom.showSidebarMascot = false
        custom.mascotShapeRaw = "clover"
        custom.mascotStyleRaw = "flat"
        custom.mascotColorRaw = "lavender"
        custom.mascotPlushTransitionRaw = "warp"
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTripped.showSidebarMascot == false)
        #expect(roundTripped.mascotShapeRaw == "clover")
        #expect(roundTripped.mascotStyleRaw == "flat")
        #expect(roundTripped.mascotColorRaw == "lavender")
        #expect(roundTripped.mascotPlushTransitionRaw == "warp")
    }
}
