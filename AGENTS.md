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
   - Keep clickable hit targets generous (`>= 34×30pt` with explicit `.contentShape(...)` on macOS; `>= 44×44pt` on iOS).
   - Use the pure black-and-white isometric vector kit (`RoweIsometricArtwork.swift`) for all empty states and loading states.
6. **Verification**
   - Run `RoweCore` unit tests (`swift test`), `RoweServer` Go tests (`go test ./...`), `RoweIOS` syntax check (`swiftc -parse`), and `RoweMacOS` build (`./install.sh --build-only`) before committing.
