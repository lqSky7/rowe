# Rowe Repository Engineering Rules

## 1. Mandatory Full-Stack Feature Parity Rule
Whenever adding or modifying a domain feature, document subtype, entity, or block kind (such as **Classes**, **Image Blocks**, **Voice Recording Blocks**, **Tasks**, **Collections**, etc.), **ALL existing cross-cutting systems across the repository MUST be extended for it before the change is considered complete**:

1. **Cloud Sync & Storage (`RoweCore` + `RoweServer`)**
   - Preserve all new document/block metadata inside `SyncDocumentPayloadEnvelope` in `RoweCore/Sources/RoweCore/Store/WorkspaceStore.swift` (`buildSyncDTOs`, `decodeSyncPayload`, `mergeRemoteDocuments`).
   - Verify local persistence in `RoweDatabaseActor` and backward-compatible `Codable` decoding.
   - Verify media payloads (images, voice notes, attachments) sync cleanly between iOS and macOS and stay within `RoweServer` body size limits.
2. **Global Contextual Search (`SearchIndexActor` + Quick Open)**
   - Index all new titles, codes, subtitles, captions, and block metadata in `RoweCore/Sources/RoweCore/Concurrency/SearchIndexActor.swift`.
   - Extend `matchesTier(_:tier:context:)` for any new `WorkspaceDestination`.
   - Ensure hit navigation works in both macOS `QuickOpenPanel` and iOS `IOSQuickOpenView`.
3. **MCP Server & External API (`RoweServer/internal/httpapi/mcp_handler.go` & `mcp_docs.go`)**
   - Expose new document subtypes/metadata in `list_documents`, `read_document`, `search_documents`, and `create_document`.
   - Render new block kinds cleanly in `renderBlocksToMarkdown` (never dumping raw base64 blobs into LLM context; emit structured markdown links/summaries instead).
   - Keep `encodePayloadWithBlocks` lossless so MCP edits never strip client-only style or card metadata.
4. **Export & Import (`ExportServiceActor.swift`)**
   - Support every `BlockKind` in `exportMarkdown`, `exportPlainText`, and `exportHTML`.
5. **Cross-Platform UI & Ergonomics (`RoweIOS` + `RoweMacOS` + `RoweShared`)**
   - Maintain visual parity and Liquid Glass materials on both platforms.
   - Prefer overdamped SwiftUI springs (`bounce < 0`) for large surfaces that should settle without overshoot; preserve intentional tactile, hero, and celebratory bounce, and respect Reduce Motion.
   - **Mandatory Custom Glass Popups on macOS Only**:
     - **macOS**: Always use Rowe's custom Liquid Glass popup controls instead of SwiftUI's default popup `Picker` or dropdown `Menu`: `RoweGlassMenuPicker` for value pickers, `RoweGlassCircleMenu` for circular icon dropdowns, and `RoweGlassActionMenu` for custom-label dropdowns (all in `RoweApp/RoweMacOS/DesignSystem/GlassComponents.swift`).
     - **macOS Accent Color Rule**: Only the **selection highlight** and **checkmark** take from the app's resolved accent color (`@Environment(\.roweAccentColor)`). Popup item **text must always stay neutral (`.primary`)** — never tint popup labels with the accent color.
     - **iOS**: Always use SwiftUI's native default `Picker` and `Menu` controls — do **not** replace them with custom popup menus on iOS.
     - Segmented controls, `DatePicker`, `PhotosPicker`, `ColorPicker`, `.familyActivityPicker`, native `.contextMenu`, and macOS menu bar `CommandMenu` are exempt.
   - Keep clickable hit targets generous (`>= 34×30pt` with explicit `.contentShape(...)` on macOS; `>= 44×44pt` on iOS).
   - Use the pure black-and-white isometric vector kit (`RoweIsometricArtwork.swift`) for all empty states and loading states.
6. **Verification**
   - Run `RoweCore` unit tests (`swift test`), `RoweServer` Go tests (`go test ./...`), `RoweIOS` syntax check (`xcrun swiftc -parse`), and install/verify `RoweMacOS` locally (`cd RoweApp && ./install.sh`) before finishing.

## 2. iOS & macOS Build / Release Workflow (Mandatory)
- **NEVER run the iOS Simulator or build for iOS Simulator locally** (do not invoke `xcodebuild` targeting iOS Simulator or launch `simctl`).
- Whenever making any iOS change:
  1. Run a quick syntax check (`xcrun swiftc -parse`) on modified iOS files.
  2. Automatically increment both `CFBundleShortVersionString` (patch version) and `CFBundleVersion` (build number) in `RoweApp/RoweIOS/Info.plist`.
  3. Commit and push the changes to GitHub (`origin main`).
  4. Trigger the GitHub Actions iOS release workflow (`gh workflow run release-ios.yml -f notes="..."`).
- Always install the macOS app locally via `cd RoweApp && ./install.sh`.
