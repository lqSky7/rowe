import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import SQLite3

// MARK: - Public Craft Import Models

public enum CraftLocalAccessStatus: Equatable, Sendable {
    case available(path: String)
    case needsFullDiskAccess
    case notInstalled
}

public enum CraftImportPreset: String, CaseIterable, Codable, Sendable {
    case everything = "Everything"
    case allDocs = "All Docs"
    case allTasks = "All Tasks"
    case selective = "Select Docs"
}

public struct CraftImportOptions: Sendable, Hashable {
    public var preset: CraftImportPreset
    public var selectedDocumentIds: Set<String>
    public var includeCompletedTasks: Bool
    public var includeCanceledTasks: Bool
    public var preserveNestedPages: Bool
    public var preserveFolders: Bool
    public var importDailyNotes: Bool

    public init(
        preset: CraftImportPreset = .everything,
        selectedDocumentIds: Set<String> = [],
        includeCompletedTasks: Bool = true,
        includeCanceledTasks: Bool = true,
        preserveNestedPages: Bool = true,
        preserveFolders: Bool = true,
        importDailyNotes: Bool = true
    ) {
        self.preset = preset
        self.selectedDocumentIds = selectedDocumentIds
        self.includeCompletedTasks = includeCompletedTasks
        self.includeCanceledTasks = includeCanceledTasks
        self.preserveNestedPages = preserveNestedPages
        self.preserveFolders = preserveFolders
        self.importDailyNotes = importDailyNotes
    }
}

public struct CraftPreviewFolder: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let documentCount: Int

    public init(id: String, name: String, documentCount: Int) {
        self.id = id
        self.name = name
        self.documentCount = documentCount
    }
}

public enum CraftPreviewSourceKind: String, Sendable, Hashable {
    case localCache = "Local Craft"
    case textBundle = "TextBundle"
    case craftJSON = "Craft JSON"
    case markdown = "Markdown"
    case sqlite = "Craft DB"
}

public struct CraftPreviewDocument: Identifiable, Hashable, Sendable {
    public let id: String
    public let externalSourceId: String
    public let title: String
    public let folderName: String?
    public let isDailyNote: Bool
    public let dailyNoteDateKey: String?
    public let subpageCount: Int
    public let blockCount: Int
    public let pendingTaskCount: Int
    public let completedTaskCount: Int
    public let canceledTaskCount: Int
    public let updatedAt: Date
    public let previewSnippet: String
    public let sourceKind: CraftPreviewSourceKind
    public let tags: [String]
    /// Root document + any nested subdocuments (flattened tree for commit).
    public let documents: [RoweDocument]

    public var totalTaskCount: Int {
        pendingTaskCount + completedTaskCount + canceledTaskCount
    }
}

public struct CraftPreviewTask: Identifiable, Hashable, Sendable {
    public let id: String
    public let externalId: String
    public let content: String
    public let state: TaskCompletionState
    public let scheduleDate: Date?
    public let deadlineDate: Date?
    public let checkedDate: Date?
    public let canceledDate: Date?
    public let isInbox: Bool
    public let notes: String
    public let originDocumentId: String?
    public let originDocumentTitle: String?
}

public struct CraftImportPreview: Sendable {
    public let sourceDescription: String
    public let localAccessStatus: CraftLocalAccessStatus
    public let folders: [CraftPreviewFolder]
    public let documents: [CraftPreviewDocument]
    public let standaloneTasks: [CraftPreviewTask]
    public let diagnosticMessage: String?

    public let totalDocumentCount: Int
    public let totalNestedPageCount: Int
    public let allTasks: [CraftPreviewTask]
    public let totalPendingTasks: Int
    public let totalCompletedTasks: Int
    public let totalCanceledTasks: Int

    public init(
        sourceDescription: String,
        localAccessStatus: CraftLocalAccessStatus,
        folders: [CraftPreviewFolder],
        documents: [CraftPreviewDocument],
        standaloneTasks: [CraftPreviewTask],
        diagnosticMessage: String? = nil
    ) {
        self.sourceDescription = sourceDescription
        self.localAccessStatus = localAccessStatus
        self.folders = folders
        self.documents = documents
        self.standaloneTasks = standaloneTasks
        self.diagnosticMessage = diagnosticMessage

        self.totalDocumentCount = documents.count
        self.totalNestedPageCount = documents.reduce(0) { $0 + $1.subpageCount }

        var seen: Set<String> = []
        var result: [CraftPreviewTask] = []
        var pendingCount = 0
        var completedCount = 0
        var canceledCount = 0

        for doc in documents {
            for rDoc in doc.documents {
                for b in rDoc.blocks where b.isTask {
                    if let t = b.task {
                        let extId = t.externalId ?? "craft:\(b.id)"
                        if seen.insert(extId).inserted {
                            result.append(CraftPreviewTask(
                                id: b.id,
                                externalId: extId,
                                content: b.content,
                                state: t.state,
                                scheduleDate: t.scheduleDate,
                                deadlineDate: t.deadlineDate,
                                checkedDate: t.checkedDate,
                                canceledDate: t.canceledDate,
                                isInbox: t.isInbox,
                                notes: t.notes,
                                originDocumentId: rDoc.id,
                                originDocumentTitle: t.originDocumentTitle ?? rDoc.title
                            ))
                            switch t.state {
                            case .pending: pendingCount += 1
                            case .completed: completedCount += 1
                            case .canceled: canceledCount += 1
                            }
                        }
                    }
                }
            }
        }
        for t in standaloneTasks where seen.insert(t.externalId).inserted {
            result.append(t)
            switch t.state {
            case .pending: pendingCount += 1
            case .completed: completedCount += 1
            case .canceled: canceledCount += 1
            }
        }
        self.allTasks = result
        self.totalPendingTasks = pendingCount
        self.totalCompletedTasks = completedCount
        self.totalCanceledTasks = canceledCount
    }
}

public struct CraftImportResult: Sendable, Hashable {
    public let importedDocuments: Int
    public let importedNestedPages: Int
    public let importedFolders: Int
    public let importedPendingTasks: Int
    public let importedCompletedTasks: Int
    public let importedCanceledTasks: Int
    public let skippedDuplicates: Int

    public var totalTasks: Int {
        importedPendingTasks + importedCompletedTasks + importedCanceledTasks
    }
}

// MARK: - CraftImportService

public actor CraftImportService {
    public init() {}

    // MARK: - Local Craft Discovery (macOS)

    public nonisolated func checkLocalCraftAccess() -> CraftLocalAccessStatus {
        #if os(macOS)
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let dataRoot = home.appendingPathComponent("Library/Containers/com.lukilabs.lukiapp/Data", isDirectory: true)
        let containerRoot = home.appendingPathComponent("Library/Containers/com.lukilabs.lukiapp", isDirectory: true)
        let groupContainer = home.appendingPathComponent("Library/Group Containers/group.com.lukilabs.lukiapp.share", isDirectory: true)
        let craftAppExists = fm.fileExists(atPath: "/Applications/Craft.app") || fm.fileExists(atPath: containerRoot.path)

        guard craftAppExists else {
            return .notInstalled
        }

        let probePaths = [
            dataRoot.appendingPathComponent("Library/Application Support", isDirectory: true).path,
            dataRoot.appendingPathComponent("Library/Caches", isDirectory: true).path,
            dataRoot.appendingPathComponent("Documents", isDirectory: true).path,
            groupContainer.path
        ]
        for path in probePaths {
            if (try? fm.contentsOfDirectory(atPath: path)) != nil {
                return .available(path: dataRoot.path)
            }
        }
        return .needsFullDiskAccess
        #else
        return .notInstalled
        #endif
    }

    public func scanLocalCraft(spaceId: String) async -> CraftImportPreview {
        let access = checkLocalCraftAccess()
        #if os(macOS)
        guard case .available(let dataRootPath) = access else {
            let msg: String? = (access == .needsFullDiskAccess)
                ? "macOS denied access to Craft's container. Click \"Grant Craft Folder Access…\" below, or toggle Rowe off & on in Full Disk Access."
                : nil
            return CraftImportPreview(
                sourceDescription: "Local Craft App",
                localAccessStatus: access,
                folders: [],
                documents: [],
                standaloneTasks: [],
                diagnosticMessage: msg
            )
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let dataRoot = URL(fileURLWithPath: dataRootPath, isDirectory: true)
        let candidates: [URL] = [
            dataRoot.appendingPathComponent("Library/Application Support", isDirectory: true),
            dataRoot.appendingPathComponent("Library/Caches", isDirectory: true),
            dataRoot.appendingPathComponent("Documents", isDirectory: true),
            home.appendingPathComponent("Library/Group Containers/group.com.lukilabs.lukiapp.share", isDirectory: true)
        ]

        var previewDocs: [CraftPreviewDocument] = []
        var seenExtIds: Set<String> = []
        var standaloneTasks: [CraftPreviewTask] = []
        var seenTaskIds: Set<String> = []
        var scannedCount = 0

        for root in candidates {
            guard (try? fm.contentsOfDirectory(atPath: root.path)) != nil else { continue }
            for fileURL in enumerateFiles(under: root) {
                scannedCount += 1
                let ext = fileURL.pathExtension.lowercased()
                let isInPlainTextSearch = fileURL.path.contains("/PlainTextSearch/")
                if ext == "json" && (fileURL.lastPathComponent.hasPrefix("document_") || isInPlainTextSearch) {
                    if let parsed = parsePlainTextSearchJSON(at: fileURL, spaceId: spaceId) {
                        if seenExtIds.insert(parsed.externalSourceId).inserted {
                            previewDocs.append(parsed)
                        }
                    }
                } else if ext == "sqlite" || ext == "sqlite3" || ext == "db" {
                    let sqliteRes = readCraftSQLiteSafely(at: fileURL, spaceId: spaceId)
                    for doc in sqliteRes.documents where seenExtIds.insert(doc.externalSourceId).inserted {
                        previewDocs.append(doc)
                    }
                    for task in sqliteRes.tasks where seenTaskIds.insert(task.externalId).inserted {
                        standaloneTasks.append(task)
                    }
                }
            }
        }

        let folders = buildFolderSummaries(from: previewDocs)
        let totalFoundTasks = previewDocs.reduce(0) { $0 + $1.totalTaskCount } + standaloneTasks.count
        let diag: String?
        if previewDocs.isEmpty && standaloneTasks.isEmpty {
            diag = "Scanned \(scannedCount) files in Craft's local container — no readable PlainTextSearch JSON or SQLite docs found. Export your Space as Markdown/TextBundle from Craft and drop it below."
        } else if totalFoundTasks == 0 {
            diag = "Craft's local search cache strips task checkboxes — export your Space as Markdown/TextBundle from Craft for 100% of tasks & nested cards."
        } else {
            diag = nil
        }
        return CraftImportPreview(
            sourceDescription: "Local Craft App",
            localAccessStatus: access,
            folders: folders,
            documents: previewDocs.sorted { $0.updatedAt > $1.updatedAt },
            standaloneTasks: standaloneTasks,
            diagnosticMessage: diag
        )
        #else
        return CraftImportPreview(
            sourceDescription: "Local Craft App",
            localAccessStatus: access,
            folders: [],
            documents: [],
            standaloneTasks: []
        )
        #endif
    }

    // MARK: - Export Folder / File / Archive Scanner

    public func scan(urls: [URL], spaceId: String) async -> CraftImportPreview {
        let fm = FileManager.default
        var tempDirsToCleanup: [URL] = []
        defer {
            for dir in tempDirsToCleanup {
                try? fm.removeItem(at: dir)
            }
        }

        var expandedRoots: [URL] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if ext == "zip" || ext == "textpack" {
                #if os(macOS)
                if let extracted = await extractArchiveMacOS(at: url) {
                    tempDirsToCleanup.append(extracted)
                    expandedRoots.append(extracted)
                }
                #endif
            } else {
                expandedRoots.append(url)
            }
        }

        var previewDocs: [CraftPreviewDocument] = []
        var seenExtIds: Set<String> = []
        var standaloneTasks: [CraftPreviewTask] = []
        var seenTaskIds: Set<String> = []
        var scannedFileCount = 0

        for root in expandedRoots {
            let collected = scanExportRoot(root, spaceId: spaceId, scannedFileCount: &scannedFileCount)
            for doc in collected.documents where seenExtIds.insert(doc.externalSourceId).inserted {
                previewDocs.append(doc)
            }
            for task in collected.tasks where seenTaskIds.insert(task.externalId).inserted {
                standaloneTasks.append(task)
            }
        }

        let folders = buildFolderSummaries(from: previewDocs)
        let sourceName = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) Craft Items"
        let totalFoundTasks = previewDocs.reduce(0) { $0 + $1.totalTaskCount } + standaloneTasks.count
        let hasLocalCacheDocs = previewDocs.contains(where: { $0.sourceKind == .localCache })
        let diag: String?
        if previewDocs.isEmpty && standaloneTasks.isEmpty {
            diag = "Scanned \(scannedFileCount) files in \(sourceName) — no Craft Markdown, TextBundle, JSON, or SQLite data found."
        } else if totalFoundTasks == 0 && hasLocalCacheDocs {
            diag = "Craft's local search cache strips task checkboxes — export your Space as Markdown/TextBundle from Craft for 100% of tasks & nested cards."
        } else {
            diag = nil
        }
        return CraftImportPreview(
            sourceDescription: sourceName,
            localAccessStatus: checkLocalCraftAccess(),
            folders: folders,
            documents: previewDocs.sorted { $0.updatedAt > $1.updatedAt },
            standaloneTasks: standaloneTasks,
            diagnosticMessage: diag
        )
    }

    // MARK: - Export Root Walker

    private func scanExportRoot(
        _ rootURL: URL,
        spaceId: String,
        scannedFileCount: inout Int
    ) -> (documents: [CraftPreviewDocument], tasks: [CraftPreviewTask]) {
        var results: [CraftPreviewDocument] = []
        var tasks: [CraftPreviewTask] = []

        let isDir = (try? rootURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if !isDir {
            scannedFileCount += 1
            let ext = rootURL.pathExtension.lowercased()
            if ext == "sqlite" || ext == "sqlite3" || ext == "db" {
                let sqliteRes = readCraftSQLiteSafely(at: rootURL, spaceId: spaceId)
                return (sqliteRes.documents, sqliteRes.tasks)
            }
            if let doc = parseSingleExportFile(rootURL, folderName: nil, spaceId: spaceId) {
                results.append(doc)
            }
            return (results, tasks)
        }

        if rootURL.pathExtension.lowercased() == "textbundle" {
            scannedFileCount += 1
            if let doc = parseTextBundle(at: rootURL, folderName: nil, spaceId: spaceId) {
                results.append(doc)
            }
            return (results, tasks)
        }

        var textBundleDirs: [URL] = []
        var candidateFiles: [URL] = []
        var sqliteFiles: [URL] = []
        var plainTextSearchJSONs: [URL] = []

        for url in enumerateFiles(under: rootURL, skipTextBundleDescendants: true) {
            if url.pathExtension.lowercased() == "textbundle" {
                textBundleDirs.append(url)
                continue
            }
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isRegular else { continue }
            scannedFileCount += 1
            let ext = url.pathExtension.lowercased()
            if ext == "sqlite" || ext == "sqlite3" || ext == "db" {
                sqliteFiles.append(url)
            } else if ext == "json" && (url.path.contains("/PlainTextSearch/") || url.lastPathComponent.hasPrefix("document_")) {
                plainTextSearchJSONs.append(url)
            } else if ["md", "markdown", "txt", "json"].contains(ext) {
                candidateFiles.append(url)
            }
        }

        for tbURL in textBundleDirs {
            let parentName = tbURL.deletingLastPathComponent().lastPathComponent
            let rawFolder = (parentName != rootURL.lastPathComponent) ? parentName : nil
            let folderName = isInternalContainerFolderName(rawFolder) ? nil : rawFolder
            if let doc = parseTextBundle(at: tbURL, folderName: folderName, spaceId: spaceId) {
                results.append(doc)
            }
        }

        for ptsURL in plainTextSearchJSONs {
            if let doc = parsePlainTextSearchJSON(at: ptsURL, spaceId: spaceId) {
                results.append(doc)
            }
        }

        for dbURL in sqliteFiles {
            let sqliteRes = readCraftSQLiteSafely(at: dbURL, spaceId: spaceId)
            results.append(contentsOf: sqliteRes.documents)
            tasks.append(contentsOf: sqliteRes.tasks)
        }

        for fileURL in candidateFiles {
            let parentName = fileURL.deletingLastPathComponent().lastPathComponent
            let rawFolder = (parentName != rootURL.lastPathComponent) ? parentName : nil
            let folderName = isInternalContainerFolderName(rawFolder) ? nil : rawFolder
            if let doc = parseSingleExportFile(fileURL, folderName: folderName, spaceId: spaceId) {
                results.append(doc)
            }
        }

        return (results, tasks)
    }

    private func parseSingleExportFile(_ fileURL: URL, folderName: String?, spaceId: String) -> CraftPreviewDocument? {
        let ext = fileURL.pathExtension.lowercased()
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let modDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()

        if ext == "json", let data = try? Data(contentsOf: fileURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let parsed = parseCraftJSONTree(
                root: root,
                spaceId: spaceId,
                folderName: folderName,
                fallbackTitle: baseName,
                externalKey: "craft:json:\(fileURL.lastPathComponent):\(baseName)",
                assetBaseURL: fileURL.deletingLastPathComponent(),
                updatedAt: modDate,
                sourceKind: .craftJSON
            ) {
                return parsed
            }
        }

        guard let text = try? String(contentsOf: fileURL, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return parseCraftMarkdownTree(
            markdown: text,
            spaceId: spaceId,
            folderName: folderName,
            fallbackTitle: baseName,
            externalKey: "craft:md:\(folderName ?? "root"):\(fileURL.lastPathComponent)",
            assetBaseURL: fileURL.deletingLastPathComponent(),
            updatedAt: modDate,
            sourceKind: .markdown,
            tags: []
        )
    }

    // MARK: - TextBundle Parser

    private func parseTextBundle(at bundleURL: URL, folderName: String?, spaceId: String) -> CraftPreviewDocument? {
        let fm = FileManager.default
        let mdCandidates = ["text.markdown", "text.md", "text.txt"]
        var textURL: URL?
        for name in mdCandidates {
            let candidate = bundleURL.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) {
                textURL = candidate
                break
            }
        }
        guard let mdURL = textURL,
              let markdown = try? String(contentsOf: mdURL, encoding: .utf8),
              !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let baseName = bundleURL.deletingPathExtension().lastPathComponent
        let modDate = (try? bundleURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()

        return parseCraftMarkdownTree(
            markdown: markdown,
            spaceId: spaceId,
            folderName: folderName,
            fallbackTitle: baseName,
            externalKey: "craft:tb:\(folderName ?? "root"):\(baseName)",
            assetBaseURL: bundleURL,
            updatedAt: modDate,
            sourceKind: .textBundle,
            tags: []
        )
    }

    // MARK: - PlainTextSearch JSON Parser

    private func parsePlainTextSearchJSON(at fileURL: URL, spaceId: String) -> CraftPreviewDocument? {
        guard let data = try? Data(contentsOf: fileURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rawId = (json["id"] as? String)
            ?? (json["documentId"] as? String)
            ?? fileURL.deletingPathExtension().lastPathComponent
        let title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tags = (json["tags"] as? [String]) ?? []
        let isDaily = (json["isDailyNote"] as? Bool) ?? false
        let rawFolderName = (json["folderName"] as? String) ?? (isDaily ? "Daily Notes" : nil)
        let folderName = isInternalContainerFolderName(rawFolderName) ? nil : rawFolderName
        let modDate = parseAnyDate(json["modificationDate"] ?? json["updatedAt"]) ?? Date()

        if json["subBlocks"] != nil || json["blocks"] != nil || json["children"] != nil || json["items"] != nil {
            var normalized = json
            if normalized["subBlocks"] == nil {
                normalized["subBlocks"] = normalized["blocks"] ?? normalized["children"] ?? normalized["items"]
            }
            if let parsed = parseCraftJSONTree(
                root: normalized,
                spaceId: spaceId,
                folderName: folderName,
                fallbackTitle: title.isEmpty ? "Untitled Craft Doc" : title,
                externalKey: "craft:pts:\(rawId)",
                assetBaseURL: fileURL.deletingLastPathComponent(),
                updatedAt: modDate,
                sourceKind: .localCache
            ) {
                return parsed
            }
        }

        let topLevelText = (json["markdown"] as? String)
            ?? (json["content"] as? String)
            ?? (json["plainText"] as? String)
            ?? (json["text"] as? String)
            ?? (json["searchText"] as? String)
            ?? (json["body"] as? String)
            ?? (json["indexedText"] as? String)
            ?? (json["fullText"] as? String)
            ?? (json["documentText"] as? String)
            ?? (json["searchableText"] as? String)
            ?? ""

        var markdown = topLevelText
        if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let extracted = extractMeaningfulStrings(from: json, excludingTitle: title)
            if !extracted.isEmpty {
                markdown = extracted.joined(separator: "\n")
            }
        }

        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !title.isEmpty else {
            return nil
        }

        return parseCraftMarkdownTree(
            markdown: markdown,
            spaceId: spaceId,
            folderName: folderName,
            fallbackTitle: title.isEmpty ? "Untitled Craft Doc" : title,
            externalKey: "craft:pts:\(rawId)",
            assetBaseURL: fileURL.deletingLastPathComponent(),
            updatedAt: modDate,
            sourceKind: .localCache,
            tags: tags,
            isDailyNoteOverride: isDaily
        )
    }

    private func extractMeaningfulStrings(from node: Any, excludingTitle title: String) -> [String] {
        let skippedKeys: Set<String> = [
            "id", "documentid", "spaceid", "folderid", "title", "type", "entitytype",
            "tags", "url", "icon", "color", "hash", "checksum", "modificationdate",
            "createdat", "updatedat", "isdailynote", "foldername", "version", "schemaversion",
            "blockid", "parentid", "styleattributes", "liststyle", "textstyle", "language", "source"
        ]
        var lines: [String] = []
        var seen: Set<String> = []
        let lowerTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func walk(_ value: Any, key: String?) {
            if let k = key?.lowercased(), skippedKeys.contains(k) {
                return
            }
            if let str = value as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.lowercased() != lowerTitle else { return }
                // Skip pure UUIDs / hex hashes
                if trimmed.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil {
                    return
                }
                if trimmed.count >= 24 && trimmed.range(of: #"^[0-9a-fA-F]+$"#, options: .regularExpression) != nil {
                    return
                }
                if seen.insert(trimmed).inserted {
                    lines.append(trimmed)
                }
            } else if let arr = value as? [Any] {
                for item in arr { walk(item, key: nil) }
            } else if let dict = value as? [String: Any] {
                for (k, v) in dict { walk(v, key: k) }
            }
        }

        walk(node, key: nil)
        return lines
    }

    // MARK: - SQLite Safe Reader (Copies DB + WAL/SHM to Temp Dir)

    private struct SQLiteScanResult {
        var documents: [CraftPreviewDocument] = []
        var tasks: [CraftPreviewTask] = []
    }

    private func readCraftSQLiteSafely(at dbURL: URL, spaceId: String) -> SQLiteScanResult {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("rowe-craft-sqlite-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let copiedDB = tempDir.appendingPathComponent(dbURL.lastPathComponent)
        do {
            try fm.copyItem(at: dbURL, to: copiedDB)
            for suffix in ["-wal", "-shm"] {
                let sidecar = URL(fileURLWithPath: dbURL.path + suffix)
                if fm.fileExists(atPath: sidecar.path) {
                    try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: copiedDB.path + suffix))
                }
            }
        } catch {
            return SQLiteScanResult()
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(copiedDB.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return SQLiteScanResult()
        }
        defer { sqlite3_close(db) }

        var tables: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type IN ('table', 'view')", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    tables.append(String(cString: cStr))
                }
            }
        }
        sqlite3_finalize(stmt)

        var result = SQLiteScanResult()
        for table in tables {
            let lower = table.lowercased()
            if lower.contains("document") || lower.contains("page") || lower.contains("block") || lower.contains("note") || lower.contains("search") || lower.contains("fts") || lower.contains("item") {
                result.documents.append(contentsOf: extractDocsFromSQLiteTable(db: db, table: table, spaceId: spaceId))
            }
            result.tasks.append(contentsOf: extractTasksFromSQLiteTable(db: db, table: table))
        }
        return result
    }

    private func extractDocsFromSQLiteTable(db: OpaquePointer, table: String, spaceId: String) -> [CraftPreviewDocument] {
        var cols: [String] = []
        var pragmaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(table)\")", -1, &pragmaStmt, nil) == SQLITE_OK {
            while sqlite3_step(pragmaStmt) == SQLITE_ROW {
                if let cName = sqlite3_column_text(pragmaStmt, 1) {
                    cols.append(String(cString: cName))
                }
            }
        }
        sqlite3_finalize(pragmaStmt)

        let lowerCols = cols.map { $0.lowercased() }
        guard let titleIdx = lowerCols.firstIndex(where: { $0 == "title" || $0 == "name" }),
              let contentIdx = lowerCols.firstIndex(where: { $0 == "content" || $0 == "markdown" || $0 == "text" || $0 == "body" }) else {
            return []
        }
        let idIdx = lowerCols.firstIndex(where: { $0 == "id" || $0 == "document_id" || $0 == "docid" })

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT * FROM \"\(table)\" LIMIT 2000", -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var docs: [CraftPreviewDocument] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let title = sqlite3_column_text(stmt, Int32(titleIdx)).map { String(cString: $0) } ?? ""
            let body = sqlite3_column_text(stmt, Int32(contentIdx)).map { String(cString: $0) } ?? ""
            let rowId = idIdx.flatMap { idx in sqlite3_column_text(stmt, Int32(idx)).map { String(cString: $0) } } ?? UUID().uuidString
            if title.isEmpty && body.isEmpty { continue }
            if let doc = parseCraftMarkdownTree(
                markdown: body,
                spaceId: spaceId,
                folderName: nil,
                fallbackTitle: title.isEmpty ? "Untitled Craft Doc" : title,
                externalKey: "craft:sqlite:\(rowId)",
                assetBaseURL: nil,
                updatedAt: Date(),
                sourceKind: .sqlite,
                tags: []
            ) {
                docs.append(doc)
            }
        }
        return docs
    }

    private func readSQLiteDate(stmt: OpaquePointer, index: Int?) -> Date? {
        guard let index else { return nil }
        let col = Int32(index)
        let colType = sqlite3_column_type(stmt, col)
        switch colType {
        case SQLITE_INTEGER:
            return parseAnyDate(Double(sqlite3_column_int64(stmt, col)))
        case SQLITE_FLOAT:
            return parseAnyDate(sqlite3_column_double(stmt, col))
        case SQLITE_TEXT:
            guard let cStr = sqlite3_column_text(stmt, col) else { return nil }
            let raw = String(cString: cStr)
            if let numeric = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parseAnyDate(numeric)
            }
            return parseAnyDate(raw)
        default:
            return nil
        }
    }

    private func extractTasksFromSQLiteTable(db: OpaquePointer, table: String) -> [CraftPreviewTask] {
        var cols: [String] = []
        var pragmaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(table)\")", -1, &pragmaStmt, nil) == SQLITE_OK {
            while sqlite3_step(pragmaStmt) == SQLITE_ROW {
                if let cName = sqlite3_column_text(pragmaStmt, 1) {
                    cols.append(String(cString: cName))
                }
            }
        }
        sqlite3_finalize(pragmaStmt)

        let lowerCols = cols.map { $0.lowercased() }
        let hasTaskIndicator = table.lowercased().contains("task") || table.lowercased().contains("todo")
            || lowerCols.contains(where: { ["istodochecked", "taskstate", "task_state", "todo_state", "liststyle", "list_style", "completed", "canceled"].contains($0) })
        guard hasTaskIndicator,
              let titleIdx = lowerCols.firstIndex(where: { $0 == "title" || $0 == "content" || $0 == "text" }) else {
            return []
        }
        let idIdx = lowerCols.firstIndex(where: { $0 == "id" || $0 == "task_id" })
        let stateIdx = lowerCols.firstIndex(where: { $0 == "state" || $0 == "status" || $0 == "istodochecked" })
        let schedIdx = lowerCols.firstIndex(where: { ["scheduledate", "scheduled_date", "schedule_date", "targetdate", "startdate", "date", "day"].contains($0) })
        let dueIdx = lowerCols.firstIndex(where: { ["deadlinedate", "deadline_date", "duedate", "due_date"].contains($0) })
        let completedIdx = lowerCols.firstIndex(where: { ["completedat", "completed_at", "checkeddate", "checked_date", "doneat", "done_at"].contains($0) })
        let canceledIdx = lowerCols.firstIndex(where: { ["canceledat", "canceled_at", "cancelledat", "cancelled_at"].contains($0) })
        let modIdx = lowerCols.firstIndex(where: { ["updatedat", "updated_at", "modificationdate", "modifiedat", "createdat", "created_at"].contains($0) })
        let originIdx = lowerCols.firstIndex(where: { ["documenttitle", "doctitle", "parenttitle", "origintitle"].contains($0) })

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT * FROM \"\(table)\" LIMIT 25000", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var tasks: [CraftPreviewTask] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let content = sqlite3_column_text(stmt, Int32(titleIdx)).map { String(cString: $0) } ?? ""
            guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let rowId = idIdx.flatMap { idx in sqlite3_column_text(stmt, Int32(idx)).map { String(cString: $0) } } ?? UUID().uuidString
            let rawState = stateIdx.flatMap { idx in sqlite3_column_text(stmt, Int32(idx)).map { String(cString: $0) } } ?? "0"
            let state = mapTaskState(rawState)
            let scheduleDate = readSQLiteDate(stmt: stmt, index: schedIdx)
            let deadlineDate = readSQLiteDate(stmt: stmt, index: dueIdx)
            let parsedCompleted = readSQLiteDate(stmt: stmt, index: completedIdx)
            let parsedCanceled = readSQLiteDate(stmt: stmt, index: canceledIdx)
            let fallbackModDate = readSQLiteDate(stmt: stmt, index: modIdx)
            let originTitle = originIdx.flatMap { idx in sqlite3_column_text(stmt, Int32(idx)).map { String(cString: $0) } }
            let effectiveOrigin = (originTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? originTitle : "Craft Tasks"

            let checkedDate: Date? = (state == .completed) ? (parsedCompleted ?? fallbackModDate) : parsedCompleted
            let canceledDate: Date? = (state == .canceled) ? (parsedCanceled ?? fallbackModDate) : parsedCanceled
            let isInbox = (scheduleDate == nil && deadlineDate == nil)

            tasks.append(CraftPreviewTask(
                id: rowId,
                externalId: "craft:sqlite-task:\(rowId)",
                content: content,
                state: state,
                scheduleDate: scheduleDate,
                deadlineDate: deadlineDate,
                checkedDate: checkedDate,
                canceledDate: canceledDate,
                isInbox: isInbox,
                notes: "",
                originDocumentId: nil,
                originDocumentTitle: effectiveOrigin
            ))
        }
        return tasks
    }

    // MARK: - Recursive Craft JSON Tree Parser

    private func parseCraftJSONTree(
        root: [String: Any],
        spaceId: String,
        folderName: String?,
        fallbackTitle: String,
        externalKey: String,
        assetBaseURL: URL?,
        updatedAt: Date,
        sourceKind: CraftPreviewSourceKind
    ) -> CraftPreviewDocument? {
        let rawSubBlockSource = root["subBlocks"] ?? root["blocks"] ?? root["children"] ?? root["items"] ?? root["content"]
        var subBlocks: [[String: Any]] = []
        if let dictArr = rawSubBlockSource as? [[String: Any]] {
            subBlocks = dictArr
        } else if let stringArr = rawSubBlockSource as? [String] {
            subBlocks = stringArr.compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : ["type": "text", "content": trimmed]
            }
        } else {
            return nil
        }

        let rootDocId = UUID().uuidString
        let rawTitle = ((root["title"] as? String) ?? (root["content"] as? String) ?? fallbackTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? fallbackTitle : rawTitle
        let dailyKey = detectDailyNoteKey(from: title)
        let isDaily = (root["isDailyNote"] as? Bool) ?? (dailyKey != nil)
        let tags = (root["tags"] as? [String]) ?? []

        var allDocs: [RoweDocument] = []
        var imageBudgetBytes = 5_500_000

        func buildBlocks(from rawList: [[String: Any]], ownerDocId: String, ownerTitle: String) -> [Block] {
            var blocks: [Block] = []
            for raw in rawList {
                let typeStr = (raw["type"] as? String ?? "text").lowercased()
                let styleDict = raw["styleAttributes"] as? [String: Any]
                let props = raw["properties"] as? [String: Any]
                let indent = max(0, min((styleDict?["indentationLevel"] as? Int) ?? 0, 8))
                let content = (raw["content"] as? String)
                    ?? (raw["plainText"] as? String)
                    ?? (raw["text"] as? String)
                    ?? (raw["textContent"] as? String)
                    ?? (raw["markdown"] as? String)
                    ?? (raw["body"] as? String)
                    ?? (raw["value"] as? String)
                    ?? (raw["snippet"] as? String)
                    ?? (raw["rawText"] as? String)
                    ?? (raw["title"] as? String)
                    ?? ""

                if typeStr == "line" || typeStr == "horizontalrule" {
                    blocks.append(Block(documentId: ownerDocId, kind: .line, content: "---", indentLevel: indent))
                    continue
                }

                if typeStr == "code" {
                    let lang = (props?["language"] as? String) ?? (raw["language"] as? String) ?? "swift"
                    blocks.append(Block(documentId: ownerDocId, kind: .code, content: content, indentLevel: indent, codeLanguage: lang))
                    continue
                }

                if typeStr == "image" {
                    let urlStr = (props?["url"] as? String) ?? (raw["url"] as? String) ?? (raw["src"] as? String)
                    var b64 = (raw["imageBase64"] as? String)
                    if b64 == nil, let urlStr, let base = assetBaseURL {
                        b64 = loadAndCompressImageBase64(relativePath: urlStr, baseURL: base, remainingBudget: &imageBudgetBytes)
                    }
                    blocks.append(Block(
                        documentId: ownerDocId,
                        kind: .image,
                        content: content,
                        indentLevel: indent,
                        urlString: urlStr,
                        imageBase64: b64
                    ))
                    continue
                }

                if typeStr == "url" || typeStr == "bookmark" {
                    let urlStr = (props?["url"] as? String) ?? (raw["url"] as? String) ?? content
                    blocks.append(Block(documentId: ownerDocId, kind: .url, content: content, indentLevel: indent, urlString: urlStr))
                    continue
                }

                if typeStr == "table", let rowsRaw = raw["rows"] as? [[String]] {
                    var table = TableData(rows: max(1, rowsRaw.count), columns: max(1, rowsRaw.first?.count ?? 1), hasHeaderRow: true)
                    table.cells = rowsRaw.map { row in row.map { TableCell(rawContent: $0) } }
                    blocks.append(Block(documentId: ownerDocId, kind: .table, content: "", indentLevel: indent, tableData: table))
                    continue
                }

                let rawTextStyle = (styleDict?["textStyle"] as? String) ?? ""
                let isPageOrCard = rawTextStyle == "pageRegular" || rawTextStyle == "pageCard" || typeStr == "page" || typeStr == "card"
                let nestedChildren = (raw["subBlocks"] as? [[String: Any]])
                    ?? (raw["blocks"] as? [[String: Any]])
                    ?? (raw["children"] as? [[String: Any]])
                    ?? (raw["items"] as? [[String: Any]])
                    ?? (raw["content"] as? [[String: Any]])
                    ?? []

                if isPageOrCard {
                    let childDocId = UUID().uuidString
                    let blockId = UUID().uuidString
                    let blockStyle: BlockTextStyle = (rawTextStyle == "pageCard" || typeStr == "card") ? .pageCard : .pageRegular
                    let layout: PageCardLayout = (blockStyle == .pageCard) ? .card : .regular
                    let childTitle = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Page" : content.trimmingCharacters(in: .whitespacesAndNewlines)

                    var childBlocks = buildBlocks(from: nestedChildren, ownerDocId: childDocId, ownerTitle: childTitle)
                    if childBlocks.isEmpty {
                        childBlocks = [Block(documentId: childDocId, content: "")]
                    }

                    let childDoc = RoweDocument(
                        id: childDocId,
                        spaceId: spaceId,
                        folderId: nil,
                        title: childTitle,
                        blocks: childBlocks,
                        tags: tags,
                        authorName: "Craft Import",
                        createdAt: updatedAt,
                        updatedAt: updatedAt,
                        lastViewedAt: updatedAt,
                        parentDocumentId: ownerDocId,
                        parentBlockId: blockId,
                        externalSourceId: "\(externalKey):sub:\(childTitle):\(blocks.count)"
                    )
                    allDocs.append(childDoc)

                    blocks.append(Block(
                        id: blockId,
                        documentId: ownerDocId,
                        kind: .text,
                        content: childTitle,
                        textStyle: blockStyle,
                        indentLevel: indent,
                        subdocumentId: childDocId,
                        pageCardStyle: PageCardStyle(layout: layout),
                        updatedAt: updatedAt
                    ))
                    continue
                }

                let textStyle: BlockTextStyle = switch rawTextStyle {
                case "title": .title
                case "subtitle": .subtitle
                case "heading": .heading
                case "strong": .strong
                case "caption": .caption
                default: .body
                }

                let rawListStyle = (styleDict?["listStyle"] as? String) ?? ""
                let listStyle: BlockListStyle = switch rawListStyle {
                case "bullet": .bullet
                case "numbered": .numbered
                case "todo": .todo
                case "toggle": .toggle
                default: .none
                }

                let decorations = styleDict?["decorations"] as? [String: Any]
                let dec: BlockDecoration = (decorations?["block"] != nil) ? .block : ((decorations?["focus"] != nil) ? .focus : .none)

                var taskMeta: TaskMetadata?
                if listStyle == .todo || raw["taskState"] != nil || props?["isTodoChecked"] != nil {
                    let rawState = (props?["isTodoChecked"] as? String)
                        ?? (raw["taskState"] as? String)
                        ?? (props?["taskState"] as? String)
                        ?? "0"
                    let state = mapTaskState(rawState)
                    let sched = parseAnyDate(props?["scheduleDate"] ?? raw["scheduleDate"])
                    let due = parseAnyDate(props?["deadlineDate"] ?? raw["deadlineDate"] ?? raw["dueDate"])
                    let checked = parseAnyDate(props?["completedAt"] ?? raw["checkedDate"]) ?? (state == .pending ? nil : updatedAt)
                    let canceled = parseAnyDate(props?["canceledAt"] ?? raw["canceledDate"]) ?? (state == .canceled ? updatedAt : nil)
                    let taskId = (raw["id"] as? String) ?? UUID().uuidString
                    taskMeta = TaskMetadata(
                        state: state,
                        scheduleDate: sched,
                        deadlineDate: due,
                        checkedDate: checked,
                        notes: (props?["notes"] as? String) ?? "",
                        isInbox: (props?["isInbox"] as? Bool) ?? false,
                        source: .craft,
                        externalId: "craft:task:\(taskId)",
                        canceledDate: canceled,
                        originDocumentTitle: ownerTitle
                    )
                }

                blocks.append(Block(
                    documentId: ownerDocId,
                    kind: .text,
                    content: content,
                    textStyle: textStyle,
                    listStyle: listStyle == .none && taskMeta != nil ? .todo : listStyle,
                    indentLevel: indent,
                    decoration: dec,
                    task: taskMeta,
                    updatedAt: updatedAt
                ))
            }
            return blocks
        }

        let rootBlocks = buildBlocks(from: subBlocks, ownerDocId: rootDocId, ownerTitle: title)
        let hasMeaningfulContent = rootBlocks.contains { blk in
            blk.kind == .image || blk.kind == .table || blk.isSubdocumentBlock
                || !blk.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !hasMeaningfulContent && allDocs.isEmpty {
            return nil
        }

        let rootDoc = RoweDocument(
            id: rootDocId,
            spaceId: spaceId,
            folderId: nil,
            title: title,
            blocks: rootBlocks,
            tags: tags,
            isDailyNote: isDaily,
            dailyNoteDateKey: dailyKey,
            authorName: "Craft Import",
            createdAt: updatedAt,
            updatedAt: updatedAt,
            lastViewedAt: updatedAt,
            externalSourceId: externalKey
        )
        allDocs.insert(rootDoc, at: 0)

        return makePreviewDocument(
            rootDoc: rootDoc,
            allDocs: allDocs,
            folderName: folderName,
            sourceKind: sourceKind
        )
    }

    // MARK: - Recursive Craft Markdown Tree Parser

    private func parseCraftMarkdownTree(
        markdown: String,
        spaceId: String,
        folderName: String?,
        fallbackTitle: String,
        externalKey: String,
        assetBaseURL: URL?,
        updatedAt: Date,
        sourceKind: CraftPreviewSourceKind,
        tags: [String],
        isDailyNoteOverride: Bool? = nil
    ) -> CraftPreviewDocument? {
        let rootDocId = UUID().uuidString
        var allDocs: [RoweDocument] = []
        var imageBudgetBytes = 5_500_000

        let (extractedTitle, parsedBlocks) = MarkdownBlockParser.parseBlocks(
            from: markdown,
            documentId: rootDocId,
            extractFirstH1AsTitle: true
        )
        let title = (extractedTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? extractedTitle!.trimmingCharacters(in: .whitespacesAndNewlines)
            : fallbackTitle
        let dailyKey = detectDailyNoteKey(from: title) ?? detectDailyNoteKey(from: fallbackTitle)
        let isDaily = isDailyNoteOverride ?? (dailyKey != nil)

        var finalBlocks: [Block] = []
        for var block in parsedBlocks {
            // Resolve local image paths into compressed base64
            if block.kind == .image, let urlStr = block.urlString, block.imageBase64 == nil, let base = assetBaseURL {
                if let b64 = loadAndCompressImageBase64(relativePath: urlStr, baseURL: base, remainingBudget: &imageBudgetBytes) {
                    block.imageBase64 = b64
                }
            }

            // Convert <page>...</page> or <card>...</card> into real nested subdocuments
            let trimmed = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("<page>") && trimmed.hasSuffix("</page>")) ||
               (trimmed.hasPrefix("<card>") && trimmed.hasSuffix("</card>")) {
                let isCard = trimmed.hasPrefix("<card>")
                let tagLen = 6 // "<page>" or "<card>"
                let endTagLen = 7 // "</page>" or "</card>"
                let inner = String(trimmed.dropFirst(tagLen).dropLast(endTagLen)).trimmingCharacters(in: .whitespacesAndNewlines)
                let childTitle = inner.isEmpty ? (isCard ? "Untitled Card" : "Untitled Page") : inner
                let childDocId = UUID().uuidString
                let childDoc = RoweDocument(
                    id: childDocId,
                    spaceId: spaceId,
                    folderId: nil,
                    title: childTitle,
                    blocks: [Block(documentId: childDocId, content: "")],
                    tags: tags,
                    authorName: "Craft Import",
                    createdAt: updatedAt,
                    updatedAt: updatedAt,
                    lastViewedAt: updatedAt,
                    parentDocumentId: rootDocId,
                    parentBlockId: block.id,
                    externalSourceId: "\(externalKey):sub:\(childTitle):\(finalBlocks.count)"
                )
                allDocs.append(childDoc)

                block.content = childTitle
                block.textStyle = isCard ? .pageCard : .pageRegular
                block.subdocumentId = childDocId
                block.pageCardStyle = PageCardStyle(layout: isCard ? .card : .regular)
                finalBlocks.append(block)
                continue
            }

            // Enrich Craft tasks with source, externalId, originDocumentTitle, and inline date markers
            if block.isTask, var t = block.task {
                t.source = .craft
                t.externalId = "craft:md-task:\(externalKey):\(finalBlocks.count):\(block.content.prefix(24))"
                t.originDocumentTitle = title
                if t.scheduleDate == nil, let inlineDate = extractInlineDate(from: block.content) {
                    t.scheduleDate = inlineDate
                }
                if t.state == .canceled && t.canceledDate == nil {
                    t.canceledDate = t.checkedDate ?? updatedAt
                }
                block.task = t
            }

            finalBlocks.append(block)
        }

        if finalBlocks.isEmpty {
            finalBlocks = [Block(documentId: rootDocId, content: "")]
        }

        let rootDoc = RoweDocument(
            id: rootDocId,
            spaceId: spaceId,
            folderId: nil,
            title: title,
            blocks: finalBlocks,
            tags: tags,
            isDailyNote: isDaily,
            dailyNoteDateKey: dailyKey,
            authorName: "Craft Import",
            createdAt: updatedAt,
            updatedAt: updatedAt,
            lastViewedAt: updatedAt,
            externalSourceId: externalKey
        )
        allDocs.insert(rootDoc, at: 0)

        return makePreviewDocument(
            rootDoc: rootDoc,
            allDocs: allDocs,
            folderName: folderName,
            sourceKind: sourceKind
        )
    }

    private nonisolated func enumerateFiles(under root: URL, skipTextBundleDescendants: Bool = false) -> [URL] {
        var urls: [URL] = []
        let fm = FileManager.default
        let errorHandler: (URL, Error) -> Bool = { _, _ in true }
        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
            errorHandler: errorHandler
        ) {
            for case let url as URL in enumerator {
                urls.append(url)
                if skipTextBundleDescendants && url.pathExtension.lowercased() == "textbundle" {
                    enumerator.skipDescendants()
                }
            }
        }
        return urls
    }

    // MARK: - Helpers

    private func makePreviewDocument(
        rootDoc: RoweDocument,
        allDocs: [RoweDocument],
        folderName: String?,
        sourceKind: CraftPreviewSourceKind
    ) -> CraftPreviewDocument {
        var blockCount = 0
        var pending = 0
        var completed = 0
        var canceled = 0
        for d in allDocs {
            blockCount += d.blocks.count
            for b in d.blocks where b.isTask {
                switch b.task?.state ?? .pending {
                case .pending: pending += 1
                case .completed: completed += 1
                case .canceled: canceled += 1
                }
            }
        }
        return CraftPreviewDocument(
            id: rootDoc.id,
            externalSourceId: rootDoc.externalSourceId ?? rootDoc.id,
            title: rootDoc.displayTitle,
            folderName: folderName,
            isDailyNote: rootDoc.isDailyNote,
            dailyNoteDateKey: rootDoc.dailyNoteDateKey,
            subpageCount: max(0, allDocs.count - 1),
            blockCount: blockCount,
            pendingTaskCount: pending,
            completedTaskCount: completed,
            canceledTaskCount: canceled,
            updatedAt: rootDoc.updatedAt,
            previewSnippet: rootDoc.previewSnippet,
            sourceKind: sourceKind,
            tags: rootDoc.tags,
            documents: allDocs
        )
    }

    private func isInternalContainerFolderName(_ name: String?) -> Bool {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return true }
        let internalNames: Set<String> = [
            "application support", "caches", "preferences", "plaintextsearch", "search",
            "webkit", "cookies", "httpstorages", "saved application state", "splashboard",
            "syncedpreferences", "data", "library", "com.lukilabs.lukiapp",
            "group.com.lukilabs.lukiapp.share", "logs", "tmp", "temp", "thumbnails", "assets"
        ]
        if internalNames.contains(raw.lowercased()) { return true }
        if raw.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private func buildFolderSummaries(from docs: [CraftPreviewDocument]) -> [CraftPreviewFolder] {
        var counts: [String: Int] = [:]
        for doc in docs {
            if let f = doc.folderName?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty {
                counts[f, default: 0] += 1
            }
        }
        return counts.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map {
            CraftPreviewFolder(id: $0, name: $0, documentCount: counts[$0] ?? 0)
        }
    }

    private func mapTaskState(_ raw: String) -> TaskCompletionState {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "done", "completed", "checked", "true":
            return .completed
        case "2", "canceled", "cancelled", "crossed":
            return .canceled
        default:
            return .pending
        }
    }

    private static let dateFormatterLock = NSLock()
    nonisolated(unsafe) private static let sharedISOFracFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let sharedISOPlainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let sharedDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()
    private static let inlineDateRegex = try? NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2}"#)

    private func parseAnyDate(_ value: Any?) -> Date? {
        if let intVal = value as? Int {
            return parseAnyDate(Double(intVal))
        }
        if let ts = value as? TimeInterval {
            guard ts > 1_000_000 else { return nil }
            if ts > 1_000_000_000_000 {
                return Date(timeIntervalSince1970: ts / 1000.0)
            }
            // Apple CoreData / Cocoa reference date (2001-01-01): values roughly between 2010 and 2031
            if ts >= 300_000_000 && ts <= 950_000_000 {
                return Date(timeIntervalSinceReferenceDate: ts)
            }
            return Date(timeIntervalSince1970: ts)
        }
        guard let str = value as? String, !str.isEmpty else { return nil }
        if let fast = RoweDatabaseActor.fastParseISO8601UTC(str) { return fast }
        Self.dateFormatterLock.lock()
        defer { Self.dateFormatterLock.unlock() }
        if let d = Self.sharedISOFracFormatter.date(from: str) { return d }
        if let d = Self.sharedISOPlainFormatter.date(from: str) { return d }
        return Self.sharedDayFormatter.date(from: str)
    }

    private func detectDailyNoteKey(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count == 10 else { return nil }
        let bytes = Array(trimmed.utf8)
        guard bytes[4] == 45, bytes[7] == 45,
              bytes[0] >= 48 && bytes[0] <= 57, bytes[1] >= 48 && bytes[1] <= 57,
              bytes[2] >= 48 && bytes[2] <= 57, bytes[3] >= 48 && bytes[3] <= 57,
              bytes[5] >= 48 && bytes[5] <= 57, bytes[6] >= 48 && bytes[6] <= 57,
              bytes[8] >= 48 && bytes[8] <= 57, bytes[9] >= 48 && bytes[9] <= 57 else {
            return nil
        }
        return trimmed
    }

    private func extractInlineDate(from text: String) -> Date? {
        guard let regex = Self.inlineDateRegex else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange),
              let range = Range(match.range, in: text) else { return nil }
        Self.dateFormatterLock.lock()
        defer { Self.dateFormatterLock.unlock() }
        return Self.sharedDayFormatter.date(from: String(text[range]))
    }

    private func loadAndCompressImageBase64(relativePath: String, baseURL: URL, remainingBudget: inout Int) -> String? {
        guard remainingBudget > 4096 else { return nil }
        let decodedPath = relativePath.removingPercentEncoding ?? relativePath
        let candidate = baseURL.appendingPathComponent(decodedPath)
        guard FileManager.default.fileExists(atPath: candidate.path),
              let src = CGImageSourceCreateWithURL(candidate as CFURL, nil) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let opts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.78
        ]
        CGImageDestinationAddImage(dest, cgImage, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }

        let finalData = outData as Data
        let b64 = finalData.base64EncodedString()
        guard b64.utf8.count <= remainingBudget else { return nil }
        remainingBudget -= b64.utf8.count
        return b64
    }

    #if os(macOS)
    private func extractArchiveMacOS(at archiveURL: URL) async -> URL? {
        let fm = FileManager.default
        let dest = fm.temporaryDirectory.appendingPathComponent("rowe-craft-zip-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-xk", archiveURL.path, dest.path]
        return await withCheckedContinuation { continuation in
            proc.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume(returning: dest)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    continuation.resume(returning: nil)
                }
            }
            do {
                try proc.run()
            } catch {
                proc.terminationHandler = nil
                try? fm.removeItem(at: dest)
                continuation.resume(returning: nil)
            }
        }
    }
    #endif
}
