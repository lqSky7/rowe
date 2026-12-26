import Foundation

public struct SearchOptions: Hashable, Sendable {
    public var useRegex: Bool
    public var caseInsensitive: Bool
    public var diacriticsInsensitive: Bool

    public init(useRegex: Bool = false, caseInsensitive: Bool = true, diacriticsInsensitive: Bool = true) {
        self.useRegex = useRegex
        self.caseInsensitive = caseInsensitive
        self.diacriticsInsensitive = diacriticsInsensitive
    }
}

public enum GlobalSearchHitKind: Hashable, Sendable {
    case document(documentId: String)
    case pin(pinDocumentId: String)
    case habit(habitDocumentId: String)
    case block(documentId: String, blockId: String)
    case task(documentId: String, blockId: String)
    case folder(folderId: String)
    case tag(name: String)
    case connection(connectionId: String)
    case sharedDocument(sharedId: String)
    case settingsSection(sectionId: String)
}

public struct GlobalSearchHit: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: GlobalSearchHitKind
    public var title: String
    public var subtitle: String
    public var depthTier: SearchMaxDepth
    public var scopeLabel: String
    public var score: Int

    public init(
        id: String,
        kind: GlobalSearchHitKind,
        title: String,
        subtitle: String,
        depthTier: SearchMaxDepth,
        scopeLabel: String,
        score: Int
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.depthTier = depthTier
        self.scopeLabel = scopeLabel
        self.score = score
    }
}

public struct ContextualSearchResponse: Hashable, Sendable {
    public var hits: [GlobalSearchHit]
    public var reachedDepth: SearchMaxDepth
    public var servedFromCache: Bool

    public init(hits: [GlobalSearchHit] = [], reachedDepth: SearchMaxDepth = .currentView, servedFromCache: Bool = false) {
        self.hits = hits
        self.reachedDepth = reachedDepth
        self.servedFromCache = servedFromCache
    }
}

public struct SearchIndexStats: Hashable, Sendable {
    public var indexedRecordCount: Int
    public var uniqueTokenCount: Int
    public var cachedQueryCount: Int
    public var cacheLimit: Int

    public init(indexedRecordCount: Int = 0, uniqueTokenCount: Int = 0, cachedQueryCount: Int = 0, cacheLimit: Int = 128) {
        self.indexedRecordCount = indexedRecordCount
        self.uniqueTokenCount = uniqueTokenCount
        self.cachedQueryCount = cachedQueryCount
        self.cacheLimit = cacheLimit
    }
}

public struct InDocumentMatch: Identifiable, Hashable, Sendable {
    public var id: String { "\(blockId)::\(utf16Location)" }
    public var blockId: String
    public var utf16Location: Int
    public var utf16Length: Int
    public var preview: String

    public init(blockId: String, utf16Location: Int, utf16Length: Int, preview: String) {
        self.blockId = blockId
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
        self.preview = preview
    }
}

/// Off-main-thread inverted-token search engine with bounded LRU query caching
/// and contextual tiered deepening (Current View -> Related -> Everything).
public actor SearchIndexActor {
    private struct IndexedRecord: Sendable {
        let id: String
        let kind: GlobalSearchHitKind
        let title: String
        let foldedTitle: String
        let subtitle: String
        let tokens: Set<String>
        let ownerDocumentId: String?
        let parentDocumentId: String?
        let folderId: String?
        let tags: Set<String>
        let isClassDocument: Bool
        let isDeepBlockBody: Bool

        init(
            id: String,
            kind: GlobalSearchHitKind,
            title: String,
            foldedTitle: String,
            subtitle: String,
            tokens: Set<String>,
            ownerDocumentId: String?,
            parentDocumentId: String? = nil,
            folderId: String?,
            tags: Set<String>,
            isClassDocument: Bool,
            isDeepBlockBody: Bool
        ) {
            self.id = id
            self.kind = kind
            self.title = title
            self.foldedTitle = foldedTitle
            self.subtitle = subtitle
            self.tokens = tokens
            self.ownerDocumentId = ownerDocumentId
            self.parentDocumentId = parentDocumentId
            self.folderId = folderId
            self.tags = tags
            self.isClassDocument = isClassDocument
            self.isDeepBlockBody = isDeepBlockBody
        }
    }

    private struct CacheKey: Hashable {
        let normalizedQuery: String
        let context: WorkspaceDestination
        let maxDepth: SearchMaxDepth
        let autoDeepen: Bool
        let limit: Int
    }

    private var records: [String: IndexedRecord] = [:]
    // nil owns workspace metadata, never document blocks.
    private var idsByOwner: [String?: Set<String>] = [:]
    private var sharedTargetByRecord: [String: String] = [:]
    private var sharedRecordsByTarget: [String: Set<String>] = [:]
    private var lockedIDs: Set<String> = []
    private var privacyExcludedIDs: Set<String> = []
    private var latestSnapshotVersion: UInt64 = 0
    private var invertedIndex: [String: Set<String>] = [:]
    private var queryCache: [CacheKey: ContextualSearchResponse] = [:]
    private var cacheOrder: [CacheKey] = []
    private var cacheLimit: Int = 128

    public init() {}

    public func setCacheLimit(_ limit: Int) {
        cacheLimit = max(0, limit)
        trimCacheIfNeeded()
    }

    public func clearCache() {
        queryCache.removeAll()
        cacheOrder.removeAll()
    }

    public func currentStats() -> SearchIndexStats {
        SearchIndexStats(
            indexedRecordCount: records.count,
            uniqueTokenCount: invertedIndex.count,
            cachedQueryCount: queryCache.count,
            cacheLimit: cacheLimit
        )
    }

    /// Return false if a newer delivery won the race; the store retries with live inputs.
    private func accept(_ version: UInt64?) -> Bool {
        guard let version else { return true }
        guard version >= latestSnapshotVersion else { return false }
        latestSnapshotVersion = version
        return true
    }

    @discardableResult
    public func rebuildFullIndex(
        documents: [RoweDocument],
        folders: [Folder],
        tags: [TagItem],
        connections: [ConnectionItem],
        sharedDocuments: [SharedDocumentItem],
        snapshotVersion: UInt64? = nil
    ) -> Bool {
        guard accept(snapshotVersion) else { return false }
        records.removeAll(keepingCapacity: true)
        idsByOwner.removeAll(keepingCapacity: true)
        invertedIndex.removeAll(keepingCapacity: true)
        sharedTargetByRecord.removeAll(keepingCapacity: true)
        sharedRecordsByTarget.removeAll(keepingCapacity: true)
        lockedIDs = Set(documents.lazy.filter { $0.isLocked || $0.encryptedPayload != nil }.map(\.id))
        clearCache()

        indexMetadata(folders: folders, tags: tags, connections: connections, sharedDocuments: sharedDocuments)
        for doc in documents { indexIfVisible(doc) }
        return true
    }

    @discardableResult
    public func replaceMetadata(folders: [Folder], tags: [TagItem], connections: [ConnectionItem],
                                sharedDocuments: [SharedDocumentItem], snapshotVersion: UInt64? = nil) -> Bool {
        guard accept(snapshotVersion) else { return false }
        for id in idsByOwner[nil] ?? [] { removeRecord(id: id) }
        indexMetadata(folders: folders, tags: tags, connections: connections, sharedDocuments: sharedDocuments)
        clearCache()
        return true
    }

    private func indexMetadata(folders: [Folder], tags: [TagItem], connections: [ConnectionItem],
                               sharedDocuments: [SharedDocumentItem]) {
        for folder in folders { insertRecord(makeFolderRecord(folder)) }
        for tag in tags { insertRecord(makeTagRecord(tag)) }
        for connection in connections { insertRecord(makeConnectionRecord(connection)) }
        for shared in sharedDocuments { insertShared(shared) }
        for rec in makeSettingsRecords() { insertRecord(rec) }
    }

    private func insertShared(_ item: SharedDocumentItem) {
        let target = item.documentId ?? item.id
        guard !lockedIDs.contains(target), !privacyExcludedIDs.contains(target),
              !lockedIDs.contains(item.id), !privacyExcludedIDs.contains(item.id) else { return }
        let record = makeSharedRecord(item)
        insertRecord(record)
        sharedTargetByRecord[record.id] = target
        sharedRecordsByTarget[target, default: []].insert(record.id)
    }

    private func indexIfVisible(_ doc: RoweDocument) {
        guard !doc.isTrashed, !doc.isLocked, doc.encryptedPayload == nil,
              !privacyExcludedIDs.contains(doc.id) else { return }
        for record in makeDocumentRecords(doc) { insertRecord(record) }
    }

    private func removeOwnedRecords(_ id: String) {
        for record in idsByOwner[id] ?? [] { removeRecord(id: record) }
    }

    private func removeSharedAliases(_ id: String) {
        for record in sharedRecordsByTarget[id] ?? [] { removeRecord(id: record) }
        removeRecord(id: "shared:\(id)")
    }

    /// Device-only and retired cloud IDs cannot re-enter from a delayed snapshot.
    public func setPrivacyExcludedIDs(_ ids: Set<String>) {
        let added = ids.subtracting(privacyExcludedIDs)
        guard !added.isEmpty else { return }
        privacyExcludedIDs.formUnion(added)
        for id in added {
            removeOwnedRecords(id)
            removeSharedAliases(id)

        }
        clearCache()
    }

    /// Clear all old owners before inserting, so moving a stable block ID is order-independent.
    @discardableResult
    public func applyDocumentChanges(_ documents: [RoweDocument], deleting ids: Set<String>,
                                     sharedDocuments: [SharedDocumentItem] = [],
                                     snapshotVersion: UInt64? = nil) -> Bool {
        guard accept(snapshotVersion) else { return false }
        var unlocked = Set<String>()
        for id in ids {
            removeOwnedRecords(id)
            removeSharedAliases(id)
            lockedIDs.remove(id)
        }
        for doc in documents {
            removeOwnedRecords(doc.id)
            if doc.isLocked || doc.encryptedPayload != nil {
                lockedIDs.insert(doc.id)
                removeSharedAliases(doc.id)
            } else if lockedIDs.remove(doc.id) != nil {
                unlocked.insert(doc.id)
            }
        }
        for doc in documents { indexIfVisible(doc) }
        if !unlocked.isEmpty {
            for shared in sharedDocuments where unlocked.contains(shared.documentId ?? shared.id) || unlocked.contains(shared.id) {
                insertShared(shared)
            }
        }
        clearCache()
        return true
    }

    public func indexDocument(_ doc: RoweDocument) {
        applyDocumentChanges([doc], deleting: [])
    }

    public func removeDocument(id docId: String) {
        applyDocumentChanges([], deleting: [docId])
    }

    /// Executes contextual tiered search:
    /// 1) Current View scope first.
    /// 2) If empty (and `autoDeepen` + `maxDepth` allow), widens to Related metadata scope.
    /// 3) If still empty (and `maxDepth == .everything`), searches the full workspace index.
    public func searchContextual(
        query: String,
        context: WorkspaceDestination,
        maxDepth: SearchMaxDepth,
        autoDeepen: Bool,
        limit: Int = 30
    ) -> ContextualSearchResponse {
        let normalized = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !normalized.isEmpty else {
            return ContextualSearchResponse(hits: [], reachedDepth: .currentView, servedFromCache: false)
        }

        let cacheKey = CacheKey(
            normalizedQuery: normalized,
            context: context,
            maxDepth: maxDepth,
            autoDeepen: autoDeepen,
            limit: max(0, limit)
        )

        if cacheLimit > 0, let cached = queryCache[cacheKey] {
            touchCacheKey(cacheKey)
            return ContextualSearchResponse(hits: cached.hits, reachedDepth: cached.reachedDepth, servedFromCache: true)
        }

        let candidateIds = candidateRecordIDs(for: tokenize(normalized))

        var collected: [GlobalSearchHit] = []
        var seenIds = Set<String>()
        var reachedDepth: SearchMaxDepth = .currentView

        func runTier(_ tier: SearchMaxDepth) {
            reachedDepth = tier
            for recId in candidateIds where !seenIds.contains(recId) {
                guard let rec = records[recId] else { continue }
                guard matchesTier(rec, tier: tier, context: context) else { continue }
                let matchScore = scoreMatch(rec, fullQuery: normalized, tier: tier)
                seenIds.insert(recId)
                collected.append(GlobalSearchHit(
                    id: rec.id,
                    kind: rec.kind,
                    title: rec.title,
                    subtitle: rec.subtitle,
                    depthTier: tier,
                    scopeLabel: scopeLabel(for: rec, tier: tier),
                    score: matchScore
                ))
            }
        }

        // Tier 1: Current View
        runTier(.currentView)

        // Tier 2: Related Scope (only if needed or auto-deepening)
        if maxDepth >= .relatedScope && (collected.isEmpty || (autoDeepen && collected.count < 5)) {
            runTier(.relatedScope)
        }

        // Tier 3: Everything (deep block bodies, tables, collections across all docs)
        if maxDepth >= .everything && (collected.isEmpty || (autoDeepen && collected.count < 8)) {
            runTier(.everything)
        }

        collected.sort { lhs, rhs in
            if lhs.depthTier != rhs.depthTier { return lhs.depthTier < rhs.depthTier }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        let response = ContextualSearchResponse(
            hits: Array(collected.prefix(cacheKey.limit)),
            reachedDepth: reachedDepth,
            servedFromCache: false
        )

        if cacheLimit > 0 {
            storeInCache(cacheKey, response: response)
        }
        return response
    }

    public struct TextSearchBlock: Sendable {
        public let id: String
        public let content: String
        public init(id: String, content: String) {
            self.id = id
            self.content = content
        }
    }

    public func findInDocument(_ document: RoweDocument, query: String, options: SearchOptions) -> [InDocumentMatch] {
        guard !query.isEmpty else { return [] }
        var flat: [TextSearchBlock] = []
        flat.reserveCapacity(document.blocks.count)
        func flatten(_ blocks: [Block]) {
            for b in blocks where b.deletedAt == nil {
                if !b.content.isEmpty {
                    flat.append(TextSearchBlock(id: b.id, content: b.content))
                }
                if !b.subblocks.isEmpty { flatten(b.subblocks) }
            }
        }
        flatten(document.blocks)
        return findInBlocks(flat, query: query, options: options)
    }

    public func findInBlocks(_ blocks: [TextSearchBlock], query: String, options: SearchOptions) -> [InDocumentMatch] {
        guard !query.isEmpty else { return [] }
        var matches: [InDocumentMatch] = []

        let compiledRegex: NSRegularExpression?
        if options.useRegex {
            var regexOpts: NSRegularExpression.Options = []
            if options.caseInsensitive { regexOpts.insert(.caseInsensitive) }
            compiledRegex = try? NSRegularExpression(pattern: query, options: regexOpts)
            if compiledRegex == nil { return [] }
        } else {
            compiledRegex = nil
        }

        var compareOpts: NSString.CompareOptions = []
        if options.caseInsensitive { compareOpts.insert(.caseInsensitive) }
        if options.diacriticsInsensitive { compareOpts.insert(.diacriticInsensitive) }

        for block in blocks {
            if Task.isCancelled { return [] }
            let text = block.content
            guard !text.isEmpty else { continue }
            let nsText = text as NSString
            if let regex = compiledRegex {
                let range = NSRange(location: 0, length: nsText.length)
                for m in regex.matches(in: text, range: range) where m.range.length > 0 {
                    matches.append(InDocumentMatch(
                        blockId: block.id,
                        utf16Location: m.range.location,
                        utf16Length: m.range.length,
                        preview: text
                    ))
                }
            } else {
                var searchLocation = 0
                while searchLocation < nsText.length {
                    let remaining = NSRange(location: searchLocation, length: nsText.length - searchLocation)
                    let found = nsText.range(of: query, options: compareOpts, range: remaining)
                    if found.location == NSNotFound || found.length == 0 { break }
                    matches.append(InDocumentMatch(
                        blockId: block.id,
                        utf16Location: found.location,
                        utf16Length: found.length,
                        preview: text
                    ))
                    searchLocation = found.location + found.length
                }
            }
        }
        return matches
    }

    // MARK: - Inverted Index Mechanics

    private func insertRecord(_ rec: IndexedRecord) {
        if records[rec.id] != nil { removeRecord(id: rec.id) }
        records[rec.id] = rec
        idsByOwner[rec.ownerDocumentId, default: []].insert(rec.id)
        for token in rec.tokens {
            invertedIndex[token, default: []].insert(rec.id)
        }
    }

    private func removeRecord(id: String, skipOwnerCleanup: Bool = false) {
        guard let existing = records.removeValue(forKey: id) else { return }
        idsByOwner[existing.ownerDocumentId]?.remove(id)
        if idsByOwner[existing.ownerDocumentId]?.isEmpty == true { idsByOwner.removeValue(forKey: existing.ownerDocumentId) }
        if let target = sharedTargetByRecord.removeValue(forKey: id) {
            sharedRecordsByTarget[target]?.remove(id)
            if sharedRecordsByTarget[target]?.isEmpty == true { sharedRecordsByTarget.removeValue(forKey: target) }
        }
        for token in existing.tokens {
            invertedIndex[token]?.remove(id)
            if invertedIndex[token]?.isEmpty == true {
                invertedIndex.removeValue(forKey: token)
            }
        }
    }

    /// Uses inverted token intersection (longest/most-selective terms first, prefix-only for 1-char terms,
    /// single substring test without redundant `hasPrefix || contains`).
    private func candidateRecordIDs(for rawTerms: [String]) -> Set<String> {
        let terms = rawTerms.sorted { $0.utf8.count > $1.utf8.count }
        guard !terms.isEmpty else { return Set(records.keys) }

        var intersection: Set<String>?
        for term in terms {
            var termMatches = Set<String>()
            let singleChar = term.utf8.count <= 1
            for (indexedToken, ids) in invertedIndex {
                if singleChar ? indexedToken.hasPrefix(term) : indexedToken.contains(term) {
                    if let current = intersection {
                        for id in ids where current.contains(id) {
                            termMatches.insert(id)
                        }
                    } else {
                        termMatches.formUnion(ids)
                    }
                }
            }
            intersection = termMatches
            if termMatches.isEmpty { return [] }
        }
        return intersection ?? []
    }

    private func matchesTier(_ rec: IndexedRecord, tier: SearchMaxDepth, context: WorkspaceDestination) -> Bool {
        switch tier {
        case .currentView:
            switch context {
            case .document(let docId):
                return rec.ownerDocumentId == docId
            case .calendar, .tasks:
                if case .task = rec.kind { return true }
                if case .habit = rec.kind { return true }
                return false
            case .folder(let folderId):
                return rec.folderId == folderId
            case .tag(let tagName):
                return rec.tags.contains(tagName)
            case .connections:
                if case .connection = rec.kind { return true }
                return false
            case .sharedWithMe:
                if case .sharedDocument = rec.kind { return true }
                return false
            case .settings:
                if case .settingsSection = rec.kind { return true }
                return false
            case .classes:
                return rec.isClassDocument
            case .pinboard:
                if case .pin = rec.kind { return true }
                return false
            case .allDocs, .trash:
                if case .document = rec.kind { return true }
                if case .folder = rec.kind { return true }
                return false
            }
        case .relatedScope:
            if case .document(let currentId) = context, rec.parentDocumentId == currentId {
                return true
            }
            return !rec.isDeepBlockBody
        case .everything:
            return true
        }
    }

    private func scoreMatch(_ rec: IndexedRecord, fullQuery: String, tier: SearchMaxDepth) -> Int {
        let foldedTitle = rec.foldedTitle
        var score = 20
        if foldedTitle == fullQuery { score += 120 }
        else if foldedTitle.hasPrefix(fullQuery) { score += 80 }
        else if foldedTitle.contains(fullQuery) { score += 50 }
        if tier == .currentView { score += 100 }
        return score
    }

    private func scopeLabel(for rec: IndexedRecord, tier: SearchMaxDepth) -> String {
        if tier == .currentView { return "Current View" }
        switch rec.kind {
        case .task: return "Task"
        case .habit: return "Habit"
        case .document: return "Document"
        case .pin: return "Pin"
        case .block: return "In Document"
        case .folder: return "Folder"
        case .tag: return "Tag"
        case .connection: return "Connection"
        case .sharedDocument: return "Shared"
        case .settingsSection: return "Settings"
        }
    }

    // MARK: - Record Builders

    private func makeDocumentRecords(_ doc: RoweDocument) -> [IndexedRecord] {
        if doc.isHiddenPreferencesDocument || doc.isLocked || doc.encryptedPayload != nil || privacyExcludedIDs.contains(doc.id) { return [] }
        var result: [IndexedRecord] = []
        if doc.isHabitCard, let habit = doc.habitMetadata {
            let todayContent = habit.resolvedContent(for: Date())
            let searchRaw = "\(habit.displayTitle) \(habit.allSearchableText) habit routine daily"
            let folded = fold(searchRaw)
            let subtitle = todayContent.isEmpty ? "Daily Habit" : String(todayContent.replacingOccurrences(of: "\n", with: " · ").prefix(100))
            let habitTitle = habit.displayTitle
            result.append(IndexedRecord(
                id: "habit:\(doc.id)",
                kind: .habit(habitDocumentId: doc.id),
                title: habitTitle,
                foldedTitle: fold(habitTitle),
                subtitle: subtitle,
                tokens: Set(tokenize(folded)),
                ownerDocumentId: doc.id,
                folderId: nil,
                tags: [],
                isClassDocument: false,
                isDeepBlockBody: false
            ))
            return result
        }

        if doc.isPinboardItem, let pin = doc.pinMetadata {
            let tags = pin.effectiveTags
            let tagPrefix = tags.map { "#\($0)" }.joined(separator: " ")
            let ocrText = pin.extractedOCRText ?? ""
            let linkTitle = pin.link?.title ?? ""
            let linkSummary = pin.link?.summary ?? ""
            let linkSite = pin.link?.siteName ?? ""
            let linkAuthor = [pin.link?.authorName ?? "", pin.link?.authorHandle ?? ""].joined(separator: " ")
            let linkQuoted = pin.link?.quotedText ?? ""
            let linkMetrics = pin.link?.metricsLabel ?? ""
            let linkDomain = pin.link?.domain ?? ""
            let linkURL = pin.link?.urlString ?? ""
            let kindKeywords: String = {
                switch pin.kind {
                case .media: return "pin pinboard photo image"
                case .link: return "pin pinboard link bookmark url \(pin.link?.cardType?.rawValue ?? "")"
                case .text: return "pin pinboard note thought"
                }
            }()
            let pinTitle = pin.displayTitle
            let searchRaw = "\(pinTitle) \(pin.text) \(tags.joined(separator: " ")) \(tagPrefix) \(ocrText) \(linkTitle) \(linkSummary) \(linkSite) \(linkAuthor) \(linkQuoted) \(linkMetrics) \(linkDomain) \(linkURL) \(kindKeywords)"
            let folded = fold(searchRaw)
            let snippet = !ocrText.isEmpty
                ? String(ocrText.prefix(90))
                : (pin.link?.summary.map { String($0.prefix(90)) } ?? pin.link?.urlString ?? (pin.text.count > 90 ? String(pin.text.prefix(90)) : ""))
            let subtitleParts = [tagPrefix, snippet].filter { !$0.isEmpty }
            result.append(IndexedRecord(
                id: "pin:\(doc.id)",
                kind: .pin(pinDocumentId: doc.id),
                title: pinTitle,
                foldedTitle: fold(pinTitle),
                subtitle: subtitleParts.isEmpty ? "Pinboard" : subtitleParts.joined(separator: " · "),
                tokens: Set(tokenize(folded)),
                ownerDocumentId: doc.id,
                folderId: nil,
                tags: Set(tags),
                isClassDocument: false,
                isDeepBlockBody: false
            ))
            return result
        }

        let docTitle = doc.displayTitle
        let foldedDocTitle = fold(docTitle)
        let docTags = Set(doc.tags)

        if !doc.isHiddenTaskDocument {
            let courseCode = doc.classCardStyle?.courseCode ?? ""
            let classSub = doc.classCardStyle?.subtitle ?? ""
            let classKeywords = doc.isClassDocument ? "class course \(courseCode) \(classSub)" : ""
            let subKeywords = doc.isSubdocument ? "subpage nested" : ""
            let snippet = doc.previewSnippet
            let docText = fold("\(docTitle) \(classKeywords) \(subKeywords) \(doc.tags.joined(separator: " ")) \(snippet)")
            let displaySub = doc.isClassDocument && !courseCode.isEmpty
                ? "Class · \(courseCode) · \(snippet)"
                : (doc.isClassDocument ? "Class · \(snippet)" : (doc.isSubdocument ? "Subpage · \(snippet)" : snippet))
            result.append(IndexedRecord(
                id: "doc:\(doc.id)",
                kind: .document(documentId: doc.id),
                title: docTitle,
                foldedTitle: foldedDocTitle,
                subtitle: displaySub,
                tokens: Set(tokenize(docText)),
                ownerDocumentId: doc.id,
                parentDocumentId: doc.parentDocumentId,
                folderId: doc.folderId,
                tags: docTags,
                isClassDocument: doc.isClassDocument,
                isDeepBlockBody: false
            ))
        }

        func walk(_ blocks: [Block]) {
            for b in blocks {
                if b.deletedAt != nil { continue }
                if b.isTask {
                    let taskMeta = b.task
                    let notes = taskMeta?.notes ?? ""
                    let course = taskMeta?.courseName ?? ""
                    let isPinned = taskMeta?.isEffectivelyPinned() ?? false
                    let isTeams = taskMeta?.isTeamsTask ?? false
                    let isCraft = taskMeta?.source == .craft
                    let stateKeyword: String = switch taskMeta?.state ?? .pending {
                    case .pending: "pending open"
                    case .completed: "completed done"
                    case .canceled: "canceled cancelled crossed"
                    }
                    let originTitle = taskMeta?.originDocumentTitle ?? ""
                    let dateStr = taskMeta?.scheduleDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Unscheduled"
                    let deadlineStr = taskMeta?.deadlineCountdownLabel() ?? ""
                    let keywords = [
                        isPinned ? "pinned" : "",
                        isTeams ? "teams microsoft assignment" : "",
                        isCraft ? "craft" : "",
                        stateKeyword,
                        originTitle,
                        course,
                        deadlineStr
                    ].filter { !$0.isEmpty }.joined(separator: " ")
                    let raw = "\(b.content) \(notes) \(docTitle) \(dateStr) \(keywords)"
                    let folded = fold(raw)
                    var subParts: [String] = []
                    if isPinned { subParts.append("Pinned") }
                    if isTeams { subParts.append(course.isEmpty ? "Teams" : "Teams · \(course)") }
                    else { subParts.append(taskMeta?.isInbox == true ? "Inbox" : docTitle) }
                    if !deadlineStr.isEmpty { subParts.append(deadlineStr) }
                    else { subParts.append(dateStr) }
                    let taskTitle = b.content.isEmpty ? "Untitled Task" : b.content
                    result.append(IndexedRecord(
                        id: "task:\(b.id)",
                        kind: .task(documentId: doc.id, blockId: b.id),
                        title: taskTitle,
                        foldedTitle: fold(taskTitle),
                        subtitle: subParts.joined(separator: " · "),
                        tokens: Set(tokenize(folded)),
                        ownerDocumentId: doc.id,
                        folderId: doc.folderId,
                        tags: docTags,
                        isClassDocument: doc.isClassDocument,
                        isDeepBlockBody: false
                    ))
                } else {
                    var bodyParts = [b.content]
                    if b.kind == .image {
                        bodyParts.append("photo image")
                    } else if b.kind == .audio {
                        bodyParts.append("voice note audio recording")
                    } else if b.isSubdocumentBlock {
                        bodyParts.append("page card subpage")
                    }
                    if let table = b.tableData {
                        bodyParts.append(contentsOf: table.cells.flatMap { $0.map(\.rawContent) })
                    }
                    if let col = b.collectionData {
                        bodyParts.append(col.title)
                        bodyParts.append(contentsOf: col.rows.flatMap { $0.values.values })
                    }
                    let joined = bodyParts.filter { !$0.isEmpty }.joined(separator: " ")
                    if !joined.isEmpty {
                        let folded = fold(joined)
                        let displayTitle: String = {
                            if b.kind == .audio {
                                return b.content.isEmpty ? "Voice Note" : "Voice Note: \(b.content)"
                            } else if b.kind == .image {
                                return b.content.isEmpty ? "Photo" : "Photo: \(b.content)"
                            }
                            return String(joined.prefix(90))
                        }()
                        result.append(IndexedRecord(
                            id: "blk:\(b.id)",
                            kind: .block(documentId: doc.id, blockId: b.id),
                            title: displayTitle,
                            foldedTitle: fold(displayTitle),
                            subtitle: docTitle,
                            tokens: Set(tokenize(folded)),
                            ownerDocumentId: doc.id,
                            folderId: doc.folderId,
                            tags: docTags,
                            isClassDocument: doc.isClassDocument,
                            isDeepBlockBody: true
                        ))
                    }
                }
                if !b.subblocks.isEmpty { walk(b.subblocks) }
            }
        }
        walk(doc.blocks)
        return result
    }

    private func makeFolderRecord(_ folder: Folder) -> IndexedRecord {
        let folded = fold(folder.name)
        return IndexedRecord(
            id: "folder:\(folder.id)",
            kind: .folder(folderId: folder.id),
            title: folder.name,
            foldedTitle: folded,
            subtitle: "Folder",
            tokens: Set(tokenize(folded)),
            ownerDocumentId: nil,
            folderId: folder.id,
            tags: [],
            isClassDocument: false,
            isDeepBlockBody: false
        )
    }

    private func makeTagRecord(_ tag: TagItem) -> IndexedRecord {
        let folded = fold(tag.name)
        let title = "#\(tag.name)"
        return IndexedRecord(
            id: "tag:\(tag.id)",
            kind: .tag(name: tag.name),
            title: title,
            foldedTitle: fold(title),
            subtitle: tag.isPinned ? "Pinned Tag" : "Tag",
            tokens: Set(tokenize(folded)),
            ownerDocumentId: nil,
            folderId: nil,
            tags: [tag.name],
            isClassDocument: false,
            isDeepBlockBody: false
        )
    }

    private func makeConnectionRecord(_ conn: ConnectionItem) -> IndexedRecord {
        let folded = fold("\(conn.name) \(conn.kind.rawValue) \(conn.endpointURL) \(conn.documentScope.rawValue)")
        return IndexedRecord(
            id: "conn:\(conn.id)",
            kind: .connection(connectionId: conn.id),
            title: conn.name,
            foldedTitle: fold(conn.name),
            subtitle: "\(conn.kind.rawValue) · \(conn.documentScope.rawValue)",
            tokens: Set(tokenize(folded)),
            ownerDocumentId: nil,
            folderId: nil,
            tags: [],
            isClassDocument: false,
            isDeepBlockBody: false
        )
    }

    private func makeSharedRecord(_ item: SharedDocumentItem) -> IndexedRecord {
        let folded = fold("\(item.title) \(item.sharedByName) \(item.preview)")
        return IndexedRecord(
            id: "shared:\(item.id)",
            kind: .sharedDocument(sharedId: item.id),
            title: item.title,
            foldedTitle: fold(item.title),
            subtitle: "Shared by \(item.sharedByName)",
            tokens: Set(tokenize(folded)),
            ownerDocumentId: nil,
            folderId: nil,
            tags: [],
            isClassDocument: false,
            isDeepBlockBody: false
        )
    }

    private func makeSettingsRecords() -> [IndexedRecord] {
        let specs: [(id: String, subtitle: String, keywords: String)] = [
            ("Stats", "Settings · Storage, Documents, Blocks, Words, Reading Time", "stats storage documents blocks pages words characters reading time metrics"),
            ("Achievements", "Settings · Badges, Milestones & Progress", "achievements badges awards trophy milestones progress podium leaderboard " + RoweAchievementLedger().achievements.map { $0.title.lowercased() }.joined(separator: " ")),
            ("Space Settings", "Settings · Space Name & Profile Picture", "space settings name avatar picture photo icon"),
            ("Appearance & Sound", "Settings · Theme, Accent Color, Haptics, App Icon", "appearance sound haptics light dark clear tinted icon accent color animations"),
            ("Advanced", "Settings · Global Search Depth, Cache, Calendar, Tasks", "advanced search depth cache index calendar completed tasks date links week start"),
            ("Account Settings", "Settings · Local Profile, Display Name, Email, Bio", "account profile display name email bio photo avatar cloud sync"),
            ("Notifications", "Settings · Push, Email, Daily Digest", "notifications push email daily reminders"),
            ("Diagnostics", "Settings · Sync Status, Sync Now, Sync History", "diagnostics sync status history reset upload"),
            ("About", "Settings · App Version & Architecture", "about version rowe swiftui architecture")
        ]
        return specs.map { spec in
            let folded = fold("\(spec.id) \(spec.subtitle) \(spec.keywords)")
            return IndexedRecord(
                id: "settings:\(spec.id)",
                kind: .settingsSection(sectionId: spec.id),
                title: spec.id,
                foldedTitle: fold(spec.id),
                subtitle: spec.subtitle,
                tokens: Set(tokenize(folded)),
                ownerDocumentId: nil,
                folderId: nil,
                tags: [],
                isClassDocument: false,
                isDeepBlockBody: false
            )
        }
    }

    // MARK: - LRU Cache & Tokenization

    private func touchCacheKey(_ key: CacheKey) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        }
        cacheOrder.append(key)
    }

    private func storeInCache(_ key: CacheKey, response: ContextualSearchResponse) {
        queryCache[key] = response
        touchCacheKey(key)
        trimCacheIfNeeded()
    }

    private func trimCacheIfNeeded() {
        guard cacheLimit >= 0 else { return }
        while cacheOrder.count > cacheLimit {
            let evicted = cacheOrder.removeFirst()
            queryCache.removeValue(forKey: evicted)
        }
    }

    private func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private func tokenize(_ foldedText: String) -> [String] {
        var tokens: [String] = []
        var tokenStart: String.Index? = nil
        var idx = foldedText.startIndex
        while idx < foldedText.endIndex {
            let ch = foldedText[idx]
            if ch.isLetter || ch.isNumber {
                if tokenStart == nil { tokenStart = idx }
            } else if let start = tokenStart {
                tokens.append(String(foldedText[start..<idx]))
                tokenStart = nil
            }
            idx = foldedText.index(after: idx)
        }
        if let start = tokenStart {
            tokens.append(String(foldedText[start..<foldedText.endIndex]))
        }
        return tokens
    }
}
