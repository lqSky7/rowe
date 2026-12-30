import CryptoKit
import Foundation
import Observation

public enum PinPromptRequest: Identifiable, Hashable, Sendable {
    case setupPin(lockDocumentId: String?)
    case unlockDocument(docId: String)
    case changePin

    public var id: String {
        switch self {
        case .setupPin(let docId): return "setup-\(docId ?? "none")"
        case .unlockDocument(let docId): return "unlock-\(docId)"
        case .changePin: return "change-pin"
        }
    }
}

public enum TaskEditorRequest: Identifiable, Hashable, Sendable {
    case create(defaultDate: Date?)
    case edit(ResolvedTaskItem)

    public var id: String {
        switch self {
        case .create(let d): return "create-\(d?.timeIntervalSince1970 ?? 0)"
        case .edit(let item): return "edit-\(item.id)"
        }
    }
}

public enum HabitEditorRequest: Identifiable, Hashable, Sendable {
    case create
    case edit(String)

    public var id: String {
        switch self {
        case .create: return "create-habit"
        case .edit(let habitId): return "edit-habit-\(habitId)"
        }
    }
}

public enum WorkspaceDestination: Hashable, Codable, Sendable {
    case allDocs
    case classes
    case pinboard
    case tasks
    case calendar
    case connections
    case sharedWithMe
    case folder(String)
    case tag(String)
    case trash
    case document(String)
    case settings
}

public struct BrowserTab: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var destination: WorkspaceDestination
    /// Only the source route, not title, contents, unlocked state or a card snapshot.
    /// Optional for backwards compatibility with already persisted tabs.
    public var documentReturnDestination: WorkspaceDestination?

    public init(id: String = UUID().uuidString, destination: WorkspaceDestination) {
        self.id = id
        self.destination = destination
    }

    private enum CodingKeys: String, CodingKey {
        case id, destination, documentReturnDestination
    }

    /// Window history is disposable navigation metadata, not workspace content.
    /// A future route or a malformed tab must not make the user's notes unreadable.
    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init(destination: .allDocs)
            return
        }
        let savedID = try? c.decode(String.self, forKey: .id)
        self.init(id: savedID.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString,
                  destination: (try? c.decode(WorkspaceDestination.self, forKey: .destination)) ?? .allDocs)
        documentReturnDestination = try? c.decodeIfPresent(WorkspaceDestination.self, forKey: .documentReturnDestination)
    }
}

public enum AllDocsViewStyle: String, CaseIterable, Sendable {
    case gallery
    case grid
    case list
}

public enum AllDocsSortOrder: String, CaseIterable, Sendable {
    case updatedDesc = "Updated"
    case createdDesc = "Created"
    case lastViewedDesc = "Last Viewed"
    case titleAsc = "Name"
    case manual = "Custom"
}

public enum SyncPulseDirection: String, Sendable {
    case sent
    case received
}

/// Mirrors Craft's v2BlockDetailsViewController_SelectionState.
public enum EditorSelectionMode: Equatable, Sendable {
    case noSelection
    case titleInlineSelection
    case inlineSelection
    case blockSelection
}

/// Imperative focus & caret placement directive consumed by RoweBlockTextView / Title.
public struct BlockCaretRequest: Equatable, Sendable {
    public let id: UUID
    public let blockId: String? // nil targets Page Title
    public let utf16Offset: Int?
    public let desiredX: Double?
    public let fromBottom: Bool
    public let selectAll: Bool

    public init(
        id: UUID = UUID(),
        blockId: String?,
        utf16Offset: Int? = nil,
        desiredX: Double? = nil,
        fromBottom: Bool = false,
        selectAll: Bool = false
    ) {
        self.id = id
        self.blockId = blockId
        self.utf16Offset = utf16Offset
        self.desiredX = desiredX
        self.fromBottom = fromBottom
        self.selectAll = selectAll
    }
}

/// Central @MainActor coordinator bridging SwiftUI views to background persistence,
/// search indexing, formula evaluation, export, and sync actors.
@MainActor
@Observable
public final class WorkspaceStore {
    public var space: Space
    public var folders: [Folder] {
        didSet { _foldersVersion &+= 1; searchMetadataDirty = true }
    }
    @ObservationIgnored private var _foldersVersion: UInt64 = 0
    @ObservationIgnored private var _cachedSortedFolders: (version: UInt64, value: [Folder])? = nil
    public var sortedFolders: [Folder] {
        let current = self.folders
        let ver = _foldersVersion
        if let cached = _cachedSortedFolders, cached.version == ver {
            return cached.value
        }
        let sorted = current.sorted { $0.sortOrder < $1.sortOrder }
        _cachedSortedFolders = (ver, sorted)
        return sorted
    }
    public var tags: [TagItem] { didSet { searchMetadataDirty = true } }
    public var sidebarSections: [SidebarSectionState]
    public var documents: [RoweDocument] {
        didSet { _documentsVersion &+= 1 }
    }
    @ObservationIgnored private var _documentsVersion: UInt64 = 0
    @ObservationIgnored private var _cachedDocumentIndexById: (version: UInt64, value: [String: Int])? = nil
    @ObservationIgnored private var _cachedCardDocs: (version: UInt64, excluded: Set<String>, value: [RoweDocument])?
    @ObservationIgnored private var _cachedVisibleDocs: (version: UInt64, value: [RoweDocument])? = nil
    @ObservationIgnored private var _cachedClassDocs: (version: UInt64, value: [RoweDocument])? = nil
    @ObservationIgnored private var _cachedAllPins: (version: UInt64, value: [RoweDocument])? = nil
    @ObservationIgnored private var _cachedAllPinTags: (version: UInt64, value: [(tag: String, count: Int)])? = nil
    @ObservationIgnored private var _cachedAllTasks: (version: UInt64, value: [ResolvedTaskItem])? = nil
    @ObservationIgnored private var _cachedDocTasks: [String: (revision: DocumentCountRevision, isHiddenTaskDoc: Bool, isClassDoc: Bool, tasks: [ResolvedTaskItem])] = [:]
    @ObservationIgnored private var _cachedAllHabits: (version: UInt64, value: [RoweDocument])? = nil
    @ObservationIgnored private var _cachedSubdocCounts: (version: UInt64, value: [String: Int])? = nil
    @ObservationIgnored private var _cachedVisibleBlocks: [String: (version: UInt64, value: [Block])] = [:]
    @ObservationIgnored public var pendingTextFlushHandler: (() -> Void)? = nil
    @ObservationIgnored private var isFlushingPendingText: Bool = false

    public func flushPendingTextEdit() {
        guard !isFlushingPendingText, let handler = pendingTextFlushHandler else { return }
        isFlushingPendingText = true
        defer { isFlushingPendingText = false }
        handler()
    }

    private func documentIndex(for id: String) -> Int? {
        let docs = self.documents
        let ver = _documentsVersion
        if let cached = _cachedDocumentIndexById, cached.version == ver {
            return cached.value[id]
        }
        var map: [String: Int] = [:]
        map.reserveCapacity(docs.count)
        for (i, d) in docs.enumerated() {
            if map[d.id] == nil { map[d.id] = i }
        }
        _cachedDocumentIndexById = (ver, map)
        return map[id]
    }

    public func document(for id: String) -> RoweDocument? {
        guard let idx = documentIndex(for: id) else { return nil }
        return documents[idx]
    }
    public var sharedDocuments: [SharedDocumentItem] { didSet { searchMetadataDirty = true } }
    public var connections: [ConnectionItem] { didSet { searchMetadataDirty = true } }
    public var settings: AppSettings

    public var tabs: [BrowserTab] = []
    public var activeTabId: String = ""
    public var navigationHistory: [WorkspaceDestination] = []
    public var navigationHistoryIndex: Int = -1
    @ObservationIgnored private var inactiveTabHistory: [String: ([WorkspaceDestination], Int)] = [:]

    public var isLeftSidebarVisible: Bool = true
    public var leftSidebarWidth: Double = 240.0
    public var isRightInspectorVisible: Bool = false
    public var isTabBarVisible: Bool = true
    public var isFocusMode: Bool = false
    public var isQuickOpenPresented: Bool = false
    public var isStyleGalleryPresented: Bool = false
    public var isLoginSheetPresented: Bool = false
    public var pinPromptRequest: PinPromptRequest?
    public var offlineLockRequest: OfflineLockRequest?
    public var activeTaskEditor: TaskEditorRequest?
    public var activeHabitEditor: HabitEditorRequest?
    public var isPinComposerPresented: Bool = false
    public var selectedSettingsSectionId: String = "Appearance & Sound"
    public var highlightedPinId: String? = nil
    public var highlightedHabitId: String? = nil

    // Auth & Coalesced Delta Cloud Sync
    public static let defaultServerURL = "https://rowe.traverses.dpdns.org"
    /// Invalidates an in-flight capture even if an account or endpoint changes away and back.
    public private(set) var voiceOwnerGeneration: UInt64 = 0
    public var serverURL: String = WorkspaceStore.defaultServerURL {
        didSet { if oldValue != serverURL { voiceOwnerGeneration &+= 1; offlineOwnerChanged() } }
    }
    public var authSession: AuthSession? {
        didSet {
            if oldValue?.user.id != authSession?.user.id || oldValue?.serverURL != authSession?.serverURL {
                voiceOwnerGeneration &+= 1
                offlineOwnerChanged()
            }
            if Self.achievementScope(oldValue) != Self.achievementScope(authSession) {
                achievementSyncTask?.cancel()
                latestAchievementUnlock = nil
                achievementSyncError = nil
                // Sign-out keeps local files. They are not creations of the next account.
                knownAchievementDocumentIDs = Set(documents.map(\.id))
                if hasLoadedFromDisk && achievementLedgers[achievementScope] == nil {
                    // Existing local documents are not evidence of this new identity's work.
                    achievementLedgers[achievementScope] = RoweAchievementLedger()
                }
            }
        }
    }
    public var authErrorMessage: String?
    public var isAuthBusy: Bool = false
    public var lastSyncStatusMessage: String?
    public var lastSuccessfulSyncAt: Date?
    public var syncPulseId: UUID = UUID()
    public var syncPulseDirection: SyncPulseDirection? = nil
    public var manualSyncWaveId: UUID = UUID()
    public var downsyncWaveId: UUID = UUID()
    public var downsyncedTaskIds: Set<String> = []
    public var downsyncedAddedTaskIds: Set<String> = []
    public var downsyncedStateChangedTaskIds: Set<String> = []
    public var downsyncedDeletedTaskIds: Set<String> = []
    public var downsyncedDocIds: Set<String> = []
    public var downsyncedAddedDocIds: Set<String> = []
    public var downsyncedPinIds: Set<String> = []
    public var downsyncedHabitIds: Set<String> = []
    public private(set) var hasLoadedFromDisk = false
    public private(set) var workspaceLoadFailed = false
    public var isSyncing: Bool = false
    public var isRealtimeSyncConnected: Bool = false
    public var hasPendingCloudSync: Bool { !dirtyDocumentIds.isEmpty || !pendingRemoteDeleteIds.isEmpty }
    public var onTaskMutatedForLiveSync: ((String) -> Void)?
    private var dirtyDocumentIds: Set<String> = []
    private var dirtyDocumentVersions: [String: UInt64] = [:]
    private var pendingRemoteDeleteIds: Set<String> = []
    private var lastServerUpdatedAtByDoc: [String: Date] = [:]
    private var lastServerVersionByDoc: [String: Int64] = [:]
    private var lastSyncServerTimeMs: Int64 = 0
    private var lastPullETag: String? = nil
    @ObservationIgnored private var serverSupportsETag: Bool = false
    @ObservationIgnored private var lastProfileETag: String? = nil
    private var inFlightRefreshTask: Task<AuthSession, Error>? = nil
    @ObservationIgnored private let delayedCloudSync = DelayedCloudSync()
    private var focusSyncDebounceTask: Task<Void, Never>?
    private var sseStreamTask: Task<Void, Never>?
    private var fallbackPollTask: Task<Void, Never>?
    private var lastSSEActivityAt: Date = .distantPast
    private var needsFollowUpSync: Bool = false
    private var needsFollowUpForceFullPull: Bool = false
    private var needsFollowUpPull: Bool = false
    private var firstDirtyAt: Date?
    private var consecutiveSyncFailures: Int = 0

    // Adaptive Focus & Behavioral Nudge System (Zero Blocking, Cross-Device)
    public var focusBehavior: FocusBehaviorState = FocusBehaviorState()
    public var activeFocusSuggestion: FocusSuggestion? = nil
    public let deviceId: String = {
        let key = "rowe.stableDeviceId"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()
    private let focusEngine = FocusNudgeEngine()
    private let focusEstimator = FocusIntelligenceEstimator()

    // Personal achievement progress is independent of document sync watermarks.
    // In particular, a previous user's badges must never leak into a new session.
    private var achievementLedgers: [String: RoweAchievementLedger] = [:]
    @ObservationIgnored private var achievementSyncTask: Task<Void, Never>?
    public private(set) var latestAchievementUnlock: RoweAchievementProgress?
    public private(set) var achievementSyncError: String?
    nonisolated private static func achievementScope(_ session: AuthSession?) -> String {
        guard let session else { return "local" }
        return session.serverURL + "|" + session.user.id
    }
    private var achievementScope: String { Self.achievementScope(authSession) }
    private var achievementLedger: RoweAchievementLedger { achievementLedgers[achievementScope] ?? .init() }
    public var achievements: [RoweAchievementProgress] { achievementLedger.achievements }
    public var wornAchievementID: String? { achievementLedger.wornAchievementID }

    public func setWornAchievement(_ id: String?) {
        var ledger = achievementLedger
        guard ledger.setWorn(id) else { return }
        achievementLedgers[achievementScope] = ledger
        schedulePersistence()
        scheduleAchievementSync()
    }

    @discardableResult
    private func incorporateAchievements(_ evidence: RoweAchievementLedger, scope: String, announce: Bool) -> Bool {
        guard scope == achievementScope else { return false }
        let before = achievementLedger
        var after = before
        after.merge(evidence)
        guard before != after else { return false }
        achievementLedgers[scope] = after
        if announce {
            let known = Set(before.achievements.filter { $0.isUnlocked }.map { $0.id })
            if let earned = after.achievements.first(where: { $0.isUnlocked && !known.contains($0.id) }) {
                latestAchievementUnlock = earned
            }
        }
        return true
    }

    // Capture one compact positive event at the user's action, not just a later snapshot.
    // Never retain the source document/text. The normal save persists the updated journal.
    private func captureAchievement(_ metric: String, identity: String, at date: Date) {
        guard hasLoadedFromDisk else { return }
        var fact = RoweAchievementLedger()
        fact.record(metric, identity: identity, at: date, now: Date())
        if incorporateAchievements(fact, scope: achievementScope, announce: true) { scheduleAchievementSync() }
    }

    private func collectAchievements(from docs: [RoweDocument], scope: String, announce: Bool) async {
        guard !docs.isEmpty else { return }
        let fresh = await Task.detached(priority: .utility) {
            RoweAchievementLedger.collected(from: docs)
        }.value
        if incorporateAchievements(fresh, scope: scope, announce: announce) {
            scheduleAchievementSync()
        }
    }

    private func scheduleAchievementSync() {
        guard isSignedIn else { return }
        achievementSyncTask?.cancel()
        let scope = achievementScope
        achievementSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self, self.achievementScope == scope else { return }
            await self.syncAchievementJournal(scope: scope)
        }
    }

    // Never send a queued mutation or an authorization retry with another account's token.
    private func onBoardAccount<T: Sendable>(_ scope: RoweBoardScope, _ operation: @Sendable (AuthSession) async throws -> T) async throws -> T {
        guard isSignedIn, authSession.map(RoweBoardScope.init) == scope else { throw CancellationError() }
        let result = try await withAuthorizedSession { session in
            try Task.checkCancellation()
            guard RoweBoardScope(session) == scope else { throw CancellationError() }
            return try await operation(session)
        }
        guard authSession.map(RoweBoardScope.init) == scope else { throw CancellationError() }
        return result
    }

    public func communityBoard(scope: RoweBoardScope, period: RoweBoardPeriod, offset: Int) async throws -> RoweBoardPage {
        try await onBoardAccount(scope) { session in
            try await self.backendClient.communityBoard(serverURL: session.serverURL, accessToken: session.accessToken, period: period, offset: offset)
        }
    }

    public func joinCommunityBoard(scope: RoweBoardScope, alias: String) async throws {
        try await onBoardAccount(scope) { session in
            try await self.backendClient.joinCommunityBoard(serverURL: session.serverURL, accessToken: session.accessToken, alias: alias)
        }
    }

    public func setBoardBadgeSharing(scope: RoweBoardScope, share: Bool) async throws {
        try await onBoardAccount(scope) { session in
            try await self.backendClient.setBoardBadgeSharing(serverURL: session.serverURL, accessToken: session.accessToken, share: share)
        }
    }

    public func leaveCommunityBoard(scope: RoweBoardScope) async throws {
        try await onBoardAccount(scope) { session in
            try await self.backendClient.leaveCommunityBoard(serverURL: session.serverURL, accessToken: session.accessToken)
        }
    }

    /// Explicit retry from the shelf, without starting a full document sync.
    public func refreshAchievements() async {
        achievementSyncTask?.cancel()
        await syncAchievementJournal(scope: achievementScope)
    }

    private func syncAchievementJournal(scope: String) async {
        guard isSignedIn, scope == achievementScope else { return }
        let local = achievementLedger
        let device = deviceId
        do {
            let remote = try await withAuthorizedSession { session in
                guard Self.achievementScope(session) == scope else { throw CancellationError() }
                if local.evidence.isEmpty && local.wear == nil {
                    return try await self.backendClient.getAchievements(serverURL: session.serverURL, accessToken: session.accessToken)
                }
                return try await self.backendClient.mergeAchievements(serverURL: session.serverURL, accessToken: session.accessToken, ledger: local, deviceId: device)
            }
            guard scope == achievementScope, !Task.isCancelled else { return }
            achievementSyncError = nil
            if incorporateAchievements(remote, scope: scope, announce: false) { schedulePersistence() }
        } catch {
            guard scope == achievementScope, !Task.isCancelled else { return }
            // An older/offline server must never break ordinary document sync.
            achievementSyncError = "Achievements are saved on this device. Cloud sync will retry."
        }
    }

    // Zero-Knowledge PIN-Locked Notes (vaultKey & unlockedDocumentIds stay strictly in RAM)
    private var offlineRecords: [String: OfflineDocumentRecord] = [:]
    private var retiredOfflineIDs: [String: String] = [:]
    private var offlineCleanup: Set<UUID> = []
    private var privacyGeneration: UInt64 = 0
    private var neverCloudIDs: Set<String> = []
    private var cloudOwnerByID: [String: String] = [:]
    private var offlineUnlockEpoch: UInt64 = 0
    @ObservationIgnored private var privateLinkedIDsCache: (version: UInt64, ids: Set<String>)?
    private var offlineTransition = false
    private var offlineEditVersion: [String: UInt64] = [:]
    private var offlineUnsaved: Set<String> = []
    private var stagedOfflineIDs: Set<String> = []
    @ObservationIgnored private var offlineOpenKeys: [String: Data] = [:]
    public var vaultEnvelope: VaultKeyEnvelope?
    public var unlockedDocumentIds: Set<String> = []
    public var failedPinAttempts: Int = 0
    public var pinLockoutUntil: Date?
    private var unlockedVaultKey: Data?

    public var editorSelectionMode: EditorSelectionMode = .noSelection
    public var selectedBlockIds: Set<String> = []
    public var selectionAnchorBlockId: String?
    public var activeBlockId: String?
    @ObservationIgnored public var activeCaretUTF16Offset: Int?
    @ObservationIgnored public var activeSelectionLength: Int = 0
    public var caretRequest: BlockCaretRequest?

    public var stats: WorkspaceStats = WorkspaceStats()
    public var syncDiagnostics: SyncDiagnostics = SyncDiagnostics()
    public var contextualSearchResponse: ContextualSearchResponse = ContextualSearchResponse()
    public var searchIndexStats: SearchIndexStats = SearchIndexStats()
    public var inDocumentMatches: [InDocumentMatch] = []

    /// In-memory one-time secret tokens returned by RoweServer when creating or rotating
    /// a `Token Required` connection (never persisted to SQLite in plaintext).
    @ObservationIgnored public var lastIssuedConnectionSecrets: [String: String] = [:]
    public var lastConnectionSecretRevision: Int = 0
    public var connectionOperationError: String? = nil

    private let database: RoweDatabaseActor
    private let searchIndex: SearchIndexActor
    private let syncScheduler: SyncSchedulerActor
    private let exportService: ExportServiceActor
    private let backendClient = RoweBackendClient()
    private let pinIntelligence = PinIntelligenceActor()
    private var linkPreviewAttemptedPinIds: Set<String> = []
    private var linkPreviewBackfillInFlight: Bool = false
    private var docUndoStacks: [String: UndoCoordinator<EditorUndoSnapshot>] = [:]
    @ObservationIgnored private var docUndoLRU: [String] = []
    private static let maxRetainedUndoDocuments = 8
    private var persistenceFlushTask: Task<Void, Never>?
    @ObservationIgnored private var localFlushGeneration: UInt64 = 0
    @ObservationIgnored private var hasPendingLocalWorkspaceWrite: Bool = false
    @ObservationIgnored private var hasPendingNavigationWrite: Bool = false
    private var pendingReindexDocIds: Set<String> = []
    @ObservationIgnored private var knownAchievementDocumentIDs: Set<String> = []
    @ObservationIgnored private var sealedVaultCiphertextCache: [String: (revision: DocumentCountRevision, ciphertext: String)] = [:]

    private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var searchRebuildTask: Task<Void, Never>?
    private var inDocFindTask: Task<Void, Never>?
    private var lastSidebarToggleUptime: TimeInterval = 0

    public init(directoryURL: URL? = nil) {
        self.database = RoweDatabaseActor(directoryURL: directoryURL)
        self.searchIndex = SearchIndexActor()
        self.syncScheduler = SyncSchedulerActor()
        self.exportService = ExportServiceActor()

        let seed = SeedDataFactory.makeInitialWorkspace()
        self.space = seed.space
        self.folders = seed.folders
        self.tags = seed.tags
        self.sidebarSections = seed.sidebarSections
        self.documents = seed.documents
        self.sharedDocuments = seed.sharedDocuments
        self.connections = seed.connections
        var initialSettings = seed.settings
        if UserDefaults.standard.bool(forKey: "rowe.hasCompletedOnboarding") {
            initialSettings.hasCompletedOnboarding = true
        }
        if let rawAppearance = UserDefaults.standard.string(forKey: "rowe.appearanceMode"),
           let savedAppearance = AppearanceMode(rawValue: rawAppearance) {
            initialSettings.appearanceMode = savedAppearance
        }
        if UserDefaults.standard.object(forKey: "rowe.hideClassesTab") != nil {
            initialSettings.hideClassesTab = UserDefaults.standard.bool(forKey: "rowe.hideClassesTab")
        }
        if UserDefaults.standard.object(forKey: "rowe.hideCalendarTab") != nil {
            initialSettings.hideCalendarTab = UserDefaults.standard.bool(forKey: "rowe.hideCalendarTab")
        }
        self.settings = initialSettings

        let initialTab = BrowserTab(destination: .allDocs)
        self.tabs = [initialTab]
        self.activeTabId = initialTab.id
        self.navigationHistory = [.allDocs]
        self.navigationHistoryIndex = 0

        Task {
            await bootstrapFromDisk()
        }
    }

    public var currentDestination: WorkspaceDestination {
        tabs.first(where: { $0.id == activeTabId })?.destination ?? .allDocs
    }

    public var activeDocument: RoweDocument? {
        guard case .document(let id) = currentDestination else { return nil }
        return document(for: id)
    }

    public var canGoBack: Bool { navigationHistoryIndex > 0 }
    public var canGoForward: Bool { navigationHistoryIndex + 1 < navigationHistory.count }

    public func retryWorkspaceLoad() {
        guard workspaceLoadFailed, !hasLoadedFromDisk else { return }
        workspaceLoadFailed = false
        Task { await bootstrapFromDisk() }
    }

    private func bootstrapFromDisk() async {
        await syncScheduler.setDiagnosticsHandler { [weak self] diag in
            Task { @MainActor in
                self?.syncDiagnostics = diag
            }
        }
        await syncScheduler.setTransport(CallbackSyncTransport { [weak self] _ in
            guard let self else { return }
            try await self.pushBackendSyncIfSignedIn()
        })

        let localSnapshot: WorkspaceSnapshot?
        do {
            localSnapshot = try await database.loadIfPresent()
        } catch {
            workspaceLoadFailed = true
            return
        }
        if let loaded = localSnapshot {
            navigationRevision = loaded.navigationRevision ?? 0
            self.space = loaded.space
            self.folders = loaded.folders
            self.tags = loaded.tags
            self.sidebarSections = loaded.sidebarSections
            offlineRecords = loaded.offlineRecords
            retiredOfflineIDs = loaded.retiredOfflineIDs
            offlineCleanup = loaded.offlineCleanup
            privacyGeneration = loaded.privacyGeneration
            cloudOwnerByID = loaded.cloudOwnerByID
            neverCloudIDs = loaded.neverCloudIDs
            self.documents = ordinaryDocuments(loaded.documents)
            self.stripBloatedTombstonesInMemory()
            self.deduplicateInboxAndSeedDocuments()
            self.rolloverOverduePendingTasksToToday()
            self.sharedDocuments = loaded.sharedDocuments.filter {
                !($0.title == "Shared Feature Roadmap" && $0.sharedByName == "Collaborator")
            }
            self.connections = loaded.connections
            self.settings = loaded.settings
            if loaded.settings.enableSyncDiagnostics {
                SyncDiagnosticLogger.shared.setEnabled(true)
            }
            UserDefaults.standard.set(loaded.settings.hasCompletedOnboarding, forKey: "rowe.hasCompletedOnboarding")
            UserDefaults.standard.set(loaded.settings.appearanceMode.rawValue, forKey: "rowe.appearanceMode")
            UserDefaults.standard.set(loaded.settings.hideClassesTab, forKey: "rowe.hideClassesTab")
            UserDefaults.standard.set(loaded.settings.hideCalendarTab, forKey: "rowe.hideCalendarTab")
            self.vaultEnvelope = loaded.vaultEnvelope
            self.authSession = loaded.authSession
            self.lastSyncServerTimeMs = loaded.lastSyncServerTimeMs
            self.lastPullETag = loaded.lastPullETag
            self.serverSupportsETag = (loaded.lastPullETag != nil)
            self.lastServerUpdatedAtByDoc = loaded.lastServerUpdatedAtByDoc
            self.lastServerVersionByDoc = loaded.lastServerVersionByDoc
            self.dirtyDocumentIds = Set(loaded.dirtyDocumentIds)
            self.pendingRemoteDeleteIds = Set(loaded.pendingRemoteDeleteIds)
            self.achievementLedgers = loaded.achievementLedgers
            self.focusBehavior = loaded.focusBehavior
            let focusBetaKey = "rowe.focusBetaDefaultOffV1"
            if !UserDefaults.standard.bool(forKey: focusBetaKey) {
                self.focusBehavior.isEnabled = false
                UserDefaults.standard.set(true, forKey: focusBetaKey)
            }
            if let savedURL = loaded.serverURL,
               !savedURL.isEmpty,
               savedURL != "http://localhost:8080" || loaded.authSession?.serverURL == "http://localhost:8080" {
                self.serverURL = RoweBackendClient.normalizeServerURL(savedURL)
            }
            restoreOfflinePlaceholders()
            await searchIndex.setPrivacyExcludedIDs(privacyExcludedDocumentIDs)
            dirtyDocumentIds.subtract(privacyExcludedDocumentIDs)
            pendingRemoteDeleteIds.subtract(privacyExcludedDocumentIDs)
            // Restore exact tabs, active destination, and sidebar visibility from last session
            if let savedTabs = loaded.savedTabs, !savedTabs.isEmpty {
                let validDocIds = Set(self.documents.lazy.filter { !$0.isTrashed && !$0.isHiddenPreferencesDocument }.map(\.id))
                let validFolderIds = Set(self.folders.map(\.id))
                var seen = Set<String>()
                let restoredTabs = savedTabs.map { tab -> BrowserTab in
                    var copy = tab
                    switch tab.destination {
                    case .document(let docId) where !validDocIds.contains(docId):
                        copy.destination = .allDocs
                    case .folder(let folderId) where !validFolderIds.contains(folderId):
                        copy.destination = .allDocs
                    default:
                        break
                    }
                    if !seen.insert(copy.id).inserted {
                        var repaired = BrowserTab(destination: copy.destination)
                        repaired.documentReturnDestination = copy.documentReturnDestination
                        return repaired
                    }
                    return copy
                }
                self.tabs = restoredTabs
                if let savedActive = loaded.savedActiveTabId,
                   restoredTabs.contains(where: { $0.id == savedActive }) {
                    self.activeTabId = savedActive
                } else {
                    self.activeTabId = restoredTabs[0].id
                }
                resetNavigationHistory(for: currentDestination)
            }
            if let savedSidebar = loaded.savedLeftSidebarVisible {
                self.isLeftSidebarVisible = savedSidebar
            }
        } else {
            await database.flushNow(makeSnapshot())
        }

        let docs = self.documents
        let cacheLimit = self.settings.searchCacheLimit
        let signedIn = self.isSignedIn
        let avatarB64 = self.space.avatarImageBase64

        knownAchievementDocumentIDs = Set(docs.map(\.id))
        self.hasLoadedFromDisk = true
        // Seed once when upgrading this workspace, never on account switch. No historical toasts.
        if achievementLedgers[achievementScope] == nil {
            let scope = achievementScope
            achievementLedgers[scope] = RoweAchievementLedger()
            await collectAchievements(from: docs, scope: scope, announce: false)
            schedulePersistence()
        }
        scheduleAchievementSync()

        if self.authSession != nil {
            startRealtimeSyncStream()
            Task {
                await self.refreshSessionAndSync()
            }
        }

        // Hydrate full-text search index and workspace stats asynchronously so cold launch never stalls.
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            async let statsResult = self.database.computeStats(for: docs, isSignedIn: signedIn, avatarBase64: avatarB64)
            await self.searchIndex.setCacheLimit(cacheLimit)
            await self.refreshFullSearchIndex()
            let computedStats = await statsResult
            await MainActor.run {
                self.stats = computedStats
            }
        }
    }

    // MARK: - Navigation & Tabs

    private func isRestorable(_ route: WorkspaceDestination) -> Bool {
        switch route {
        case .folder(let id): return folders.contains { $0.id == id }
        case .document(let id):
            guard let doc = document(for: id) else { return false }
            return !doc.isTrashed && !doc.isHiddenPreferencesDocument
        default: return true
        }
    }

    private func rememberActiveTabHistory() {
        inactiveTabHistory[activeTabId] = (navigationHistory, navigationHistoryIndex)
    }

    private func restoreActiveTabHistory() {
        if let (history, cursor) = inactiveTabHistory.removeValue(forKey: activeTabId),
           history.indices.contains(cursor), history[cursor] == currentDestination {
            navigationHistory = history
            navigationHistoryIndex = cursor
        } else {
            resetNavigationHistory(for: currentDestination)
        }
    }

    /// A restored/deep-linked document has no live source tile or Back stack.
    /// Give it a real library parent without replacing the saved tab or unlocking it.
    private func resetNavigationHistory(for destination: WorkspaceDestination) {
        navigationHistory = []
        if case .document(let id) = destination {
            let library: WorkspaceDestination
            let doc = document(for: id)
            let source = tabs.first { $0.id == activeTabId }?.documentReturnDestination
            if let source, case .document = source { library = .allDocs }
            else if let source, isRestorable(source) { library = source }
            else if doc?.isClassDocument == true { library = .classes }
            else if doc?.isPinboardItem == true { library = .pinboard }
            else if let folder = doc?.folderId, folders.contains(where: { $0.id == folder }) {
                library = .folder(folder)
            } else { library = .allDocs }
            navigationHistory.append(library)
        }
        navigationHistory.append(destination)
        navigationHistoryIndex = navigationHistory.count - 1
    }

    public func navigate(to destination: WorkspaceDestination, recordHistory: Bool = true) {
        if case .document(let previousDocId) = currentDestination,
           destination != .document(previousDocId) {
            pruneEmptyDocumentIfNeeded(docId: previousDocId)
        }

        if let idx = tabs.firstIndex(where: { $0.id == activeTabId }) {
            if case .document = destination {
                if case .document = tabs[idx].destination { /* Keep the original library for nested notes. */ }
                else { tabs[idx].documentReturnDestination = tabs[idx].destination }
            } else {
                tabs[idx].documentReturnDestination = nil
            }
            tabs[idx].destination = destination
        } else {
            let tab = BrowserTab(destination: destination)
            tabs.append(tab)
            activeTabId = tab.id
        }

        if case .document(let docId) = destination,
           let docIdx = documentIndex(for: docId) {
            documents[docIdx].lastViewedAt = Date()
            recentViews[docId] = documents[docIdx].lastViewedAt
            if documents[docIdx].isClassDocument {
                ensureDailyClassPageIfNeeded(docId: docId)
            }
        }

        if recordHistory {
            if navigationHistoryIndex + 1 < navigationHistory.count {
                navigationHistory.removeSubrange((navigationHistoryIndex + 1)...)
            }
            if navigationHistory.last != destination {
                navigationHistory.append(destination)
                navigationHistoryIndex = navigationHistory.count - 1
            }
        }
        persistNavigationStateLocally()
    }

    public func goBack() {
        // External callers can replace the current tab/route without recording history.
        if case .document = currentDestination,
           !canGoBack || !navigationHistory.indices.contains(navigationHistoryIndex) || navigationHistory[navigationHistoryIndex] != currentDestination {
            resetNavigationHistory(for: currentDestination)
        }
        guard canGoBack else { return }
        while navigationHistoryIndex > 0 {
            navigationHistoryIndex -= 1
            let previous = navigationHistory[navigationHistoryIndex]
            if isRestorable(previous), previous != currentDestination {
                navigate(to: previous, recordHistory: false)
                return
            }
        }
        if case .document = currentDestination {
            resetNavigationHistory(for: currentDestination)
            navigationHistoryIndex = 0
            navigate(to: navigationHistory[0], recordHistory: false)
        }
    }

    public func goForward() {
        guard canGoForward else { return }
        for index in (navigationHistoryIndex + 1)..<navigationHistory.count {
            if isRestorable(navigationHistory[index]), navigationHistory[index] != currentDestination {
                navigationHistoryIndex = index
                navigate(to: navigationHistory[index], recordHistory: false)
                return
            }
        }
        navigationHistory.removeSubrange((navigationHistoryIndex + 1)..<navigationHistory.count)
    }

    /// Debounced toggle preventing double-fires between AppKit menu equivalents and local key monitors.
    public func toggleLeftSidebar() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSidebarToggleUptime > 0.18 else { return }
        lastSidebarToggleUptime = now
        isLeftSidebarVisible.toggle()
        persistNavigationStateLocally()
    }

    public func openNewTab(destination: WorkspaceDestination = .allDocs) {
        rememberActiveTabHistory()
        let tab = BrowserTab(destination: destination)
        tabs.append(tab)
        activeTabId = tab.id
        resetNavigationHistory(for: destination)
        persistNavigationStateLocally()
    }

    public func closeTab(id: String) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        inactiveTabHistory.removeValue(forKey: id)
        tabs.remove(at: idx)
        if activeTabId == id {
            activeTabId = tabs[max(0, idx - 1)].id
            restoreActiveTabHistory()
        }
        persistNavigationStateLocally()
    }

    public func switchToTab(index: Int) {
        guard index >= 0, index < tabs.count else { return }
        guard activeTabId != tabs[index].id else { return }
        rememberActiveTabHistory()
        activeTabId = tabs[index].id
        restoreActiveTabHistory()
        persistNavigationStateLocally()
    }

    @ObservationIgnored private var navigationRevision: UInt64 = 0
    @ObservationIgnored private var recentViews: [String: Date] = [:]
    @ObservationIgnored private var navigationWrite: Task<Void, Never>?

    private func currentNavigationState() -> WorkspaceNavigation {
        WorkspaceNavigation(
            spaceID: space.id,
            revision: navigationRevision,
            tabs: tabs,
            activeTabID: activeTabId,
            sidebar: isLeftSidebarVisible,
            style: settings.allDocsViewStyleRaw,
            stacked: settings.crazyAllDocsView,
            sortOrder: settings.allDocsSortOrderRaw,
            viewed: recentViews
        )
    }

    private func flushNavigationNow() async {
        navigationWrite?.cancel()
        navigationWrite = nil
        guard hasLoadedFromDisk, hasPendingNavigationWrite else { return }
        let state = currentNavigationState()
        do {
            try await database.saveNavigation(state)
            if state.revision == navigationRevision {
                hasPendingNavigationWrite = false
            }
        } catch {
            schedulePersistence()
        }
    }

    private func persistNavigationStateLocally() {
        guard hasLoadedFromDisk else { return }
        navigationRevision &+= 1
        hasPendingNavigationWrite = true
        let state = currentNavigationState()
        navigationWrite?.cancel()
        navigationWrite = Task { [weak self, database] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            do {
                try await database.saveNavigation(state)
                await MainActor.run {
                    guard let self else { return }
                    if state.revision == self.navigationRevision {
                        self.hasPendingNavigationWrite = false
                    }
                }
            } catch {
                await MainActor.run { self?.schedulePersistence() }
            }
        }
    }

    public func tabTitle(for destination: WorkspaceDestination) -> String {
        switch destination {
        case .allDocs: return "All Docs"
        case .classes: return "Classes"
        case .pinboard: return "Pinboard"
        case .tasks: return "Tasks"
        case .calendar: return "Calendar"
        case .connections: return "Connections"
        case .sharedWithMe: return "Shared with Me"
        case .folder(let id): return folders.first(where: { $0.id == id })?.name ?? "Folder"
        case .tag(let name): return "#\(name)"
        case .trash: return "Trash"
        case .settings: return "Settings"
        case .document(let id):
            if !documentAllowsPreview(id) { return "Locked Document" }
            let doc = document(for: id)
            let title = doc?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return title.isEmpty ? "Untitled" : title
        }
    }

    // MARK: - Document CRUD

    public func isDocumentEmpty(_ doc: RoweDocument) -> Bool {
        guard !doc.isLocked, doc.encryptedPayload == nil, !doc.isTrashed, !doc.isClassDocument, !doc.isPinboardItem, !doc.isHabitCard, !doc.isHiddenPreferencesDocument else { return false }
        if !doc.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return doc.blocks.allSatisfy { block in
            block.kind == .text &&
            block.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            block.subblocks.isEmpty &&
            block.tableData == nil &&
            block.collectionData == nil &&
            block.imageBase64 == nil &&
            block.audioBase64 == nil
        }
    }

    /// Discards completely blank untitled notes so empty drafts are never saved or synced.
    public func pruneEmptyDocumentIfNeeded(docId: String) {
        // The native editor may still own the first 140ms of text in an untitled note.
        // Both navigation and iOS onDisappear can arrive before its debounce timer.
        flushPendingTextEdit()
        guard let doc = document(for: docId), isDocumentEmpty(doc) else { return }
        dirtyDocumentIds.remove(docId)
        pendingReindexDocIds.remove(docId)
        evictDocumentRuntimeCaches(docIds: [docId])
        documents.removeAll(where: { $0.id == docId })
        schedulePersistence()
        scheduleSearchRefresh(for: [docId])
    }

    @discardableResult
    public func createDocument(title: String = "", folderId: String? = nil, style: DocumentStyle = DocumentStyle(), openImmediately: Bool = true) -> RoweDocument {
        let docId = UUID().uuidString
        let initialBlock = Block(documentId: docId, content: "")
        let doc = RoweDocument(
            id: docId,
            spaceId: space.id,
            folderId: folderId,
            title: title,
            blocks: [initialBlock],
            style: style,
            authorName: space.authorName
        )
        documents.insert(doc, at: 0)
        cloudOwnerByID[doc.id] = offlineOwner
        if authSession == nil { neverCloudIDs.insert(doc.id) }
        // Only persist/sync non-empty documents immediately; blank notes stay transient until edited.
        if !isDocumentEmpty(doc) {
            persistAndReindex(doc)
        }
        if openImmediately {
            navigate(to: .document(doc.id))
            activeBlockId = initialBlock.id
        }
        return doc
    }

    // MARK: - Nested Documents (Pages & Cards)

    public var topLevelDocuments: [RoweDocument] {
        visibleDocuments.filter { !$0.isSubdocument }
    }

    public func subdocuments(of parentId: String, includeTrashed: Bool = false) -> [RoweDocument] {
        documents.filter {
            $0.parentDocumentId == parentId
                && !$0.isHiddenTaskDocument
                && !$0.isHiddenPreferencesDocument
                && (includeTrashed || !$0.isTrashed)
        }
    }

    public func subdocumentCount(for parentId: String) -> Int {
        let ver = _documentsVersion
        if let cached = _cachedSubdocCounts, cached.version == ver {
            return cached.value[parentId] ?? 0
        }
        var childrenByParent: [String: [String]] = [:]
        for doc in documents where !doc.isTrashed && !doc.isHiddenTaskDocument && !doc.isHiddenPreferencesDocument {
            if let pid = doc.parentDocumentId {
                childrenByParent[pid, default: []].append(doc.id)
            }
        }
        var counts: [String: Int] = [:]
        counts.reserveCapacity(childrenByParent.count)
        for rootParent in childrenByParent.keys {
            var visited: Set<String> = [rootParent]
            var queue: [String] = [rootParent]
            var head = 0
            var total = 0
            while head < queue.count {
                let current = queue[head]
                head += 1
                if let kids = childrenByParent[current] {
                    for kid in kids where visited.insert(kid).inserted {
                        total += 1
                        queue.append(kid)
                    }
                }
            }
            counts[rootParent] = total
        }
        _cachedSubdocCounts = (ver, counts)
        return counts[parentId] ?? 0
    }

    public func ancestorChain(for docId: String) -> [RoweDocument] {
        var chain: [RoweDocument] = []
        var visited: Set<String> = []
        var currentId: String? = docId
        while let cid = currentId, visited.insert(cid).inserted, chain.count < 32 {
            guard let doc = document(for: cid) else { break }
            chain.append(doc)
            currentId = doc.parentDocumentId
        }
        return chain.reversed()
    }

    private func descendantIds(of rootId: String) -> [String] {
        var visited: Set<String> = [rootId]
        var queue: [String] = [rootId]
        var result: [String] = []
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for child in documents where child.parentDocumentId == current {
                if visited.insert(child.id).inserted {
                    result.append(child.id)
                    queue.append(child.id)
                }
            }
        }
        return result
    }

    @discardableResult
    public func convertBlockToSubdocument(
        docId: String,
        blockId: String,
        style: BlockTextStyle,
        openImmediately: Bool = false
    ) -> RoweDocument? {
        guard !isPrivateID(docId), let parentIdx = documentIndex(for: docId),
              let blockIdx = documents[parentIdx].blocks.firstIndex(where: { $0.id == blockId }) else {
            return nil
        }
        let targetStyle: BlockTextStyle = (style == .pageCard) ? .pageCard : .pageRegular
        let layout: PageCardLayout = (targetStyle == .pageCard) ? .card : .regular
        let now = Date()

        if let existingChildId = documents[parentIdx].blocks[blockIdx].subdocumentId,
           let childIdx = documentIndex(for: existingChildId) {
            documents[parentIdx].blocks[blockIdx].textStyle = targetStyle
            if documents[parentIdx].blocks[blockIdx].pageCardStyle == nil {
                documents[parentIdx].blocks[blockIdx].pageCardStyle = PageCardStyle(layout: layout)
            } else {
                documents[parentIdx].blocks[blockIdx].pageCardStyle?.layout = layout
            }
            documents[parentIdx].blocks[blockIdx].updatedAt = now
            documents[parentIdx].updatedAt = max(now, documents[parentIdx].updatedAt.addingTimeInterval(0.005))
            persistAndReindex(documents[parentIdx], fastSync: true)
            let childDoc = documents[childIdx]
            if openImmediately {
                navigate(to: .document(childDoc.id))
            }
            return childDoc
        }

        let parentDoc = documents[parentIdx]
        let block = documents[parentIdx].blocks[blockIdx]
        let trimmedTitle = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let childId = UUID().uuidString

        var childBlocks: [Block] = block.subblocks.map { sub in
            var copy = sub
            copy.documentId = childId
            return copy
        }
        if childBlocks.isEmpty {
            childBlocks = [Block(documentId: childId, content: "")]
        }

        let childDoc = RoweDocument(
            id: childId,
            spaceId: parentDoc.spaceId,
            folderId: parentDoc.folderId,
            title: trimmedTitle,
            blocks: childBlocks,
            style: parentDoc.style,
            authorName: space.authorName,
            createdAt: now,
            updatedAt: now,
            lastViewedAt: now,
            parentDocumentId: parentDoc.id,
            parentBlockId: block.id
        )

        documents[parentIdx].blocks[blockIdx].textStyle = targetStyle
        documents[parentIdx].blocks[blockIdx].subdocumentId = childId
        documents[parentIdx].blocks[blockIdx].pageCardStyle = PageCardStyle(layout: layout)
        documents[parentIdx].blocks[blockIdx].subblocks = []
        documents[parentIdx].blocks[blockIdx].updatedAt = now
        documents[parentIdx].updatedAt = max(now, documents[parentIdx].updatedAt.addingTimeInterval(0.005))

        documents.insert(childDoc, at: 0)
        persistAndReindex(documents[parentIdx], fastSync: true)
        persistAndReindex(childDoc, fastSync: true)

        if openImmediately {
            navigate(to: .document(childId))
            activeBlockId = childBlocks.first?.id
        }
        return childDoc
    }

    @discardableResult
    public func createSubdocument(
        in parentDocId: String,
        afterBlockId: String?,
        style: BlockTextStyle,
        title: String = "",
        openImmediately: Bool = true
    ) -> RoweDocument? {
        guard !isPrivateID(parentDocId), let parentIdx = documentIndex(for: parentDocId) else { return nil }
        let targetStyle: BlockTextStyle = (style == .pageCard) ? .pageCard : .pageRegular
        let now = Date()
        let block = Block(
            documentId: parentDocId,
            content: title,
            textStyle: targetStyle,
            updatedAt: now
        )
        if let afterBlockId,
           let anchorIdx = documents[parentIdx].blocks.firstIndex(where: { $0.id == afterBlockId }) {
            documents[parentIdx].blocks.insert(block, at: anchorIdx + 1)
        } else {
            documents[parentIdx].blocks.append(block)
        }
        return convertBlockToSubdocument(docId: parentDocId, blockId: block.id, style: targetStyle, openImmediately: openImmediately)
    }

    // MARK: - Classes (Regular Documents with Daily Auto Page-Break & Date Stamp)

    public var classDocuments: [RoweDocument] {
        let docs = self.documents
        let ver = _documentsVersion
        if let cached = _cachedClassDocs, cached.version == ver {
            return cached.value
        }
        let computed = docs.filter { !$0.isHiddenTaskDocument && !$0.isPinboardItem && !$0.isHabitCard && !$0.isHiddenPreferencesDocument && $0.isClassDocument && !$0.isTrashed }
        _cachedClassDocs = (ver, computed)
        return computed
    }

    nonisolated private static let dateFormatterLock = NSLock()
    nonisolated private static let classPageDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d, yyyy"
        return f
    }()
    nonisolated private static let taskDayTitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    nonisolated public static func classPageDateLabel(for date: Date) -> String {
        dateFormatterLock.lock()
        defer { dateFormatterLock.unlock() }
        return classPageDateFormatter.string(from: date)
    }

    @discardableResult
    public func createClassDocument(
        title: String,
        courseCode: String = "",
        subtitle: String = "",
        cardStyle: ClassCardStyle? = nil,
        openImmediately: Bool = true,
        now: Date = Date()
    ) -> RoweDocument {
        let docId = UUID().uuidString
        let todayKey = Self.taskDayDateKey(for: now)
        let dateStampBlock = Block(
            documentId: docId,
            kind: .text,
            content: Self.classPageDateLabel(for: now),
            textStyle: .caption,
            color: .gray
        )
        let bodyBlock = Block(documentId: docId, content: "")
        var resolvedCard = cardStyle ?? ClassCardStyle(
            courseCode: courseCode.trimmingCharacters(in: .whitespacesAndNewlines),
            subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
            pattern: ClassCardPattern.allCases[classDocuments.count % ClassCardPattern.allCases.count]
        )
        if !courseCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && resolvedCard.courseCode.isEmpty {
            resolvedCard.courseCode = courseCode.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && resolvedCard.subtitle.isEmpty {
            resolvedCard.subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let doc = RoweDocument(
            id: docId,
            spaceId: space.id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            blocks: [dateStampBlock, bodyBlock],
            isClassDocument: true,
            lastClassPageDateKey: todayKey,
            classCardStyle: resolvedCard,
            authorName: space.authorName,
            createdAt: now,
            updatedAt: now,
            lastViewedAt: now
        )
        documents.insert(doc, at: 0)
        persistAndReindex(doc, fastSync: true)
        if openImmediately {
            navigate(to: .document(doc.id))
            activeBlockId = bodyBlock.id
        }
        return doc
    }

    nonisolated private static func blockHasSubstantiveContent(_ block: Block) -> Bool {
        if block.deletedAt != nil { return false }
        switch block.kind {
        case .text:
            return !block.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !block.subblocks.isEmpty
                || block.tableData != nil
                || block.collectionData != nil
                || block.imageBase64 != nil
                || block.audioBase64 != nil
        case .line:
            return block.separatorStyle != .pageBreak
        default:
            return true
        }
    }

    nonisolated private static func isClassDateCaptionBlock(_ block: Block) -> Bool {
        block.kind == .text && block.textStyle == .caption && block.color == .gray
    }

    /// Automatically appends a Page Break + small date stamp + fresh body block when a Class
    /// document is opened on a new calendar day — ONLY when the latest page actually has content.
    /// If the latest page is still empty (only an older date stamp / blank lines), it rolls the
    /// date stamp forward in place instead of inserting an empty page break.
    @discardableResult
    public func ensureDailyClassPageIfNeeded(docId: String, now: Date = Date()) -> Bool {
        guard let idx = documentIndex(for: docId),
              documents[idx].isClassDocument,
              !documents[idx].isTrashed,
              !documents[idx].isLocked else {
            return false
        }
        let todayKey = Self.taskDayDateKey(for: now)
        let todayLabel = Self.classPageDateLabel(for: now)
        guard documents[idx].lastClassPageDateKey != todayKey else { return false }

        let liveBlocks = documents[idx].blocks.filter { $0.deletedAt == nil }
        let lastBreakIdx = liveBlocks.lastIndex(where: { $0.kind == .line && $0.separatorStyle == .pageBreak })
        let latestPageStart = lastBreakIdx.map { liveBlocks.index(after: $0) } ?? liveBlocks.startIndex
        let latestPageSlice = Array(liveBlocks[latestPageStart..<liveBlocks.endIndex])

        let leadingDateCaption = latestPageSlice.first.flatMap { Self.isClassDateCaptionBlock($0) ? $0 : nil }
        if let caption = leadingDateCaption, caption.content == todayLabel {
            documents[idx].lastClassPageDateKey = todayKey
            schedulePersistence()
            return false
        }

        let contentBlocks = leadingDateCaption != nil ? Array(latestPageSlice.dropFirst()) : latestPageSlice
        let latestPageHasContent = contentBlocks.contains(where: Self.blockHasSubstantiveContent)

        if !latestPageHasContent {
            // No need for an empty page break — refresh the empty page's date caption in place.
            if let caption = leadingDateCaption,
               let captionBlockIdx = documents[idx].blocks.firstIndex(where: { $0.id == caption.id }) {
                documents[idx].blocks[captionBlockIdx].content = todayLabel
                documents[idx].blocks[captionBlockIdx].updatedAt = now
                if contentBlocks.isEmpty {
                    let bodyBlock = Block(documentId: docId, kind: .text, content: "", updatedAt: now)
                    documents[idx].blocks.append(bodyBlock)
                    activeBlockId = bodyBlock.id
                }
            } else {
                let dateStamp = Block(documentId: docId, kind: .text, content: todayLabel, textStyle: .caption, color: .gray, updatedAt: now)
                let bodyBlock = Block(documentId: docId, kind: .text, content: "", updatedAt: now)
                documents[idx].blocks.append(dateStamp)
                documents[idx].blocks.append(bodyBlock)
                activeBlockId = bodyBlock.id
            }
            documents[idx].lastClassPageDateKey = todayKey
            documents[idx].updatedAt = now
            persistAndReindex(documents[idx])
            return false
        }

        let pageBreak = Block(documentId: docId, kind: .line, content: "---", separatorStyle: .pageBreak, updatedAt: now)
        let dateStamp = Block(documentId: docId, kind: .text, content: todayLabel, textStyle: .caption, color: .gray, updatedAt: now)
        let bodyBlock = Block(documentId: docId, kind: .text, content: "", updatedAt: now)

        documents[idx].blocks.append(pageBreak)
        documents[idx].blocks.append(dateStamp)
        documents[idx].blocks.append(bodyBlock)
        documents[idx].lastClassPageDateKey = todayKey
        documents[idx].updatedAt = now
        activeBlockId = bodyBlock.id
        persistAndReindex(documents[idx])
        return true
    }

    public func updateClassCardStyle(docId: String, _ mutate: (inout ClassCardStyle) -> Void) {
        guard let idx = documentIndex(for: docId) else { return }
        var style = documents[idx].classCardStyle ?? ClassCardStyle()
        mutate(&style)
        documents[idx].classCardStyle = style
        documents[idx].isClassDocument = true
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx])
    }

    // MARK: - Media Blocks (Image & Voice Recording)

    @discardableResult
    public func insertImageBlock(in docId: String, after targetId: String?, imageBase64: String, caption: String = "") -> Block {
        let blk = Block(
            documentId: docId,
            kind: .image,
            content: caption,
            imageBase64: imageBase64
        )
        return insertStructuredBlock(in: docId, after: targetId, block: blk, focusTrailingBody: true)
    }

    @discardableResult
    public func insertVoiceBlock(
        in docId: String,
        after targetId: String?,
        audioBase64: String,
        durationSeconds: Double,
        waveformSamples: [Double],
        title: String = ""
    ) -> Block {
        let blk = Block(
            documentId: docId,
            kind: .audio,
            content: title,
            audioBase64: audioBase64,
            audioDurationSeconds: durationSeconds,
            audioWaveformSamples: waveformSamples
        )
        return insertStructuredBlock(in: docId, after: targetId, block: blk, focusTrailingBody: true)
    }

    public func updateDocumentTitle(docId: String, title: String) {
        guard !isPrivateID(docId) || (offlineOpenKeys[docId] != nil && !offlineTransition) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let now = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        documents[idx].title = title
        documents[idx].updatedAt = now
        let parentDocId = documents[idx].parentDocumentId
        let parentBlockId = documents[idx].parentBlockId
        persistAndReindex(documents[idx])

        // Two-way title sync: reflect subdocument title back to its parent block
        if let parentDocId, let pIdx = documentIndex(for: parentDocId) {
            if let bIdx = documents[pIdx].blocks.firstIndex(where: { $0.id == parentBlockId || $0.subdocumentId == docId }) {
                if documents[pIdx].blocks[bIdx].content != title {
                    documents[pIdx].blocks[bIdx].content = title
                    documents[pIdx].blocks[bIdx].updatedAt = now
                    documents[pIdx].updatedAt = max(now, documents[pIdx].updatedAt.addingTimeInterval(0.005))
                    persistAndReindex(documents[pIdx])
                }
            }
        }
    }

    public func updateDocumentStyle(docId: String, _ mutate: (inout DocumentStyle) -> Void) {
        guard !isPrivateID(docId) || (offlineOpenKeys[docId] != nil && !offlineTransition) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        mutate(&documents[idx].style)
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx])
    }

    public func toggleStarDocument(docId: String) {
        guard !isPrivateID(docId) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        documents[idx].isStarred.toggle()
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx])
    }

    public func duplicateDocument(docId: String) {
        guard !isPrivateID(docId) else { return }
        guard let source = document(for: docId) else { return }
        let newDocId = UUID().uuidString
        let clonedBlocks = source.blocks.map { cloneBlock($0, newDocumentId: newDocId) }
        let copy = RoweDocument(
            id: newDocId,
            spaceId: source.spaceId,
            folderId: source.folderId,
            title: source.displayTitle + " Copy",
            blocks: clonedBlocks,
            style: source.style,
            tags: source.tags,
            authorName: space.authorName
        )
        documents.insert(copy, at: 0)
        persistAndReindex(copy)
        navigate(to: .document(copy.id))
    }

    public func moveDocumentToTrash(docId: String) {
        guard !isPrivateID(docId) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let now = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        documents[idx].isTrashed = true
        documents[idx].updatedAt = now
        persistAndReindex(documents[idx], fastSync: true)

        let childIds = descendantIds(of: docId)
        for childId in childIds {
            if let cIdx = documentIndex(for: childId) {
                documents[cIdx].isTrashed = true
                documents[cIdx].updatedAt = max(now, documents[cIdx].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[cIdx], fastSync: true)
            }
        }

        if case .document(let currentId) = currentDestination, currentId == docId || childIds.contains(currentId) {
            navigate(to: .allDocs)
        }
    }

    public func restoreDocument(docId: String) {
        guard let idx = documentIndex(for: docId) else { return }
        let now = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        documents[idx].isTrashed = false
        documents[idx].updatedAt = now
        persistAndReindex(documents[idx], fastSync: true)

        for childId in descendantIds(of: docId) {
            if let cIdx = documentIndex(for: childId) {
                documents[cIdx].isTrashed = false
                documents[cIdx].updatedAt = max(now, documents[cIdx].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[cIdx], fastSync: true)
            }
        }
    }

    public func permanentlyDeleteDocument(docId: String) {
        guard !isPrivateID(docId) else { return }
        let allIds = [docId] + descendantIds(of: docId)
        let idSet = Set(allIds)
        for id in allIds {
            dirtyDocumentIds.remove(id)
            pendingReindexDocIds.remove(id)
            if authSession != nil {
                pendingRemoteDeleteIds.insert(id)
            }
        }
        evictDocumentRuntimeCaches(docIds: idSet)
        documents.removeAll(where: { idSet.contains($0.id) })
        if case .document(let currentId) = currentDestination, idSet.contains(currentId) {
            navigate(to: .allDocs)
        }
        schedulePersistence()
        scheduleSearchRefresh(for: idSet)
        if authSession != nil {
            Task {
                for id in allIds {
                    await deleteRemoteDocument(docId: id)
                }
            }
        }
    }

    public func moveDocument(docId: String, toFolderId folderId: String?) {
        guard !isPrivateID(docId) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let now = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        documents[idx].folderId = folderId
        documents[idx].updatedAt = now
        persistAndReindex(documents[idx])

        for childId in descendantIds(of: docId) {
            if let cIdx = documentIndex(for: childId) {
                documents[cIdx].folderId = folderId
                documents[cIdx].updatedAt = max(now, documents[cIdx].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[cIdx])
            }
        }
    }

    // MARK: - Batch Document Operations & Custom Ordering

    public static func sortedDocuments(_ list: [RoweDocument], by order: AllDocsSortOrder) -> [RoweDocument] {
        var copy = list
        switch order {
        case .updatedDesc:
            copy.sort { $0.updatedAt > $1.updatedAt }
        case .createdDesc:
            copy.sort { $0.createdAt > $1.createdAt }
        case .lastViewedDesc:
            copy.sort { $0.lastViewedAt > $1.lastViewedAt }
        case .titleAsc:
            copy.sort { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .manual:
            copy.sort { a, b in
                switch (a.sortOrder, b.sortOrder) {
                case let (sa?, sb?) where abs(sa - sb) > 1e-9:
                    return sa < sb
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                    return a.id < b.id
                }
            }
        }
        return copy
    }

    /// Rearranges one or more documents relative to `targetId` within the currently displayed list,
    /// seeding monotonic `sortOrder` values and switching sort order to `.manual` ("Custom").
    public func reorderDocuments(
        movingIds: [String],
        targetId: String,
        placeAfter: Bool = false,
        inOrderedList currentList: [RoweDocument]? = nil
    ) {
        let movingSet = Set(movingIds)
        guard !movingSet.isEmpty, !movingSet.contains(targetId) else { return }

        let currentOrder = AllDocsSortOrder(rawValue: settings.allDocsSortOrderRaw) ?? .updatedDesc
        let baseline = currentList ?? Self.sortedDocuments(visibleDocuments.filter { !$0.isTrashed }, by: currentOrder)
        let movingOrdered = baseline.filter { movingSet.contains($0.id) }
        guard !movingOrdered.isEmpty else { return }

        var remaining = baseline.filter { !movingSet.contains($0.id) }
        guard let targetIdx = remaining.firstIndex(where: { $0.id == targetId }) else { return }
        let insertIdx = placeAfter ? min(remaining.count, targetIdx + 1) : targetIdx
        remaining.insert(contentsOf: movingOrdered, at: insertIdx)

        var orderMap: [String: Double] = [:]
        orderMap.reserveCapacity(remaining.count)
        for (i, doc) in remaining.enumerated() {
            orderMap[doc.id] = Double((i + 1) * 1000)
        }

        for idx in documents.indices {
            if let newOrder = orderMap[documents[idx].id] {
                documents[idx].sortOrder = newOrder
            }
        }

        if settings.allDocsSortOrderRaw != AllDocsSortOrder.manual.rawValue {
            settings.allDocsSortOrderRaw = AllDocsSortOrder.manual.rawValue
        }
        schedulePersistence()
    }

    public func moveDocumentByOffset(docId: String, delta: Int, in currentList: [RoweDocument]) {
        guard delta != 0,
              let curIdx = currentList.firstIndex(where: { $0.id == docId }) else { return }
        let targetIdx = curIdx + delta
        guard currentList.indices.contains(targetIdx) else { return }
        let targetId = currentList[targetIdx].id
        reorderDocuments(movingIds: [docId], targetId: targetId, placeAfter: delta > 0, inOrderedList: currentList)
    }

    public func moveDocumentsToTrash(docIds: Set<String>) {
        let docIds = docIds.subtracting(privacyExcludedDocumentIDs)
        guard !docIds.isEmpty else { return }
        let now = Date()
        var mutatedAny = false
        for idx in documents.indices where docIds.contains(documents[idx].id) && !documents[idx].isTrashed {
            documents[idx].isTrashed = true
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutatedAny = true
        }
        if case .document(let currentId) = currentDestination, docIds.contains(currentId) {
            navigate(to: .allDocs)
        }
        guard mutatedAny else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.15)
        schedulePersistence(debounceMs: 120)
    }

    public func restoreDocuments(docIds: Set<String>) {
        let docIds = docIds.subtracting(privacyExcludedDocumentIDs)
        guard !docIds.isEmpty else { return }
        let now = Date()
        var mutatedAny = false
        for idx in documents.indices where docIds.contains(documents[idx].id) && documents[idx].isTrashed {
            documents[idx].isTrashed = false
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutatedAny = true
        }
        guard mutatedAny else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.15)
        schedulePersistence(debounceMs: 120)
    }

    public func permanentlyDeleteDocuments(docIds: Set<String>) {
        let docIds = docIds.subtracting(privacyExcludedDocumentIDs)
        guard !docIds.isEmpty else { return }
        dirtyDocumentIds.subtract(docIds)
        pendingReindexDocIds.subtract(docIds)
        evictDocumentRuntimeCaches(docIds: docIds)
        documents.removeAll(where: { docIds.contains($0.id) })
        if authSession != nil {
            pendingRemoteDeleteIds.formUnion(docIds)
        }
        if case .document(let currentId) = currentDestination, docIds.contains(currentId) {
            navigate(to: .allDocs)
        }
        schedulePersistence(debounceMs: 80)
        scheduleSearchRefresh(for: docIds)
        if authSession != nil {
            Task {
                for id in docIds {
                    await deleteRemoteDocument(docId: id)
                }
            }
        }
    }

    public func emptyTrash() {
        let trashedIds = Set(visibleDocuments.filter(\.isTrashed).map(\.id))
        permanentlyDeleteDocuments(docIds: trashedIds)
    }

    public func moveDocuments(docIds: Set<String>, toFolderId folderId: String?) {
        let docIds = docIds.subtracting(privacyExcludedDocumentIDs)
        guard !docIds.isEmpty else { return }
        let now = Date()
        var mutatedAny = false
        for idx in documents.indices where docIds.contains(documents[idx].id) {
            guard documents[idx].folderId != folderId else { continue }
            documents[idx].folderId = folderId
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutatedAny = true
        }
        guard mutatedAny else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.25)
        schedulePersistence(debounceMs: 120)
    }

    public func setDocumentsStarred(docIds: Set<String>, starred: Bool) {
        let docIds = docIds.subtracting(privacyExcludedDocumentIDs)
        guard !docIds.isEmpty else { return }
        let now = Date()
        var mutatedAny = false
        for idx in documents.indices where docIds.contains(documents[idx].id) {
            guard documents[idx].isStarred != starred else { continue }
            documents[idx].isStarred = starred
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutatedAny = true
        }
        guard mutatedAny else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.25)
        schedulePersistence(debounceMs: 120)
    }

    @discardableResult
    public func duplicateDocuments(docIds: [String], navigateToSingleCopy: Bool = false) -> [RoweDocument] {
        let docIds = docIds.filter { !isPrivateID($0) }
        var created: [RoweDocument] = []
        for id in docIds {
            guard let source = document(for: id) else { continue }
            let newDocId = UUID().uuidString
            let clonedBlocks = source.blocks.map { cloneBlock($0, newDocumentId: newDocId) }
            let copy = RoweDocument(
                id: newDocId,
                spaceId: source.spaceId,
                folderId: source.folderId,
                title: source.displayTitle + " Copy",
                blocks: clonedBlocks,
                style: source.style,
                tags: source.tags,
                authorName: space.authorName
            )
            documents.insert(copy, at: 0)
            captureCreatedAchievement(for: copy)
            dirtyDocumentIds.insert(copy.id)
            dirtyDocumentVersions[copy.id, default: 0] &+= 1
            pendingReindexDocIds.insert(copy.id)
            created.append(copy)
        }
        guard !created.isEmpty else { return [] }
        scheduleDebouncedCloudSync(delayOverride: 0.3)
        schedulePersistence(debounceMs: 120)
        if navigateToSingleCopy, created.count == 1, let first = created.first {
            navigate(to: .document(first.id))
        }
        return created
    }

    // MARK: - Block Operations, Selection State & Undo

    private func evictDocumentRuntimeCaches(docIds: Set<String>) {
        guard !docIds.isEmpty else { return }
        for docId in docIds {
            docUndoStacks.removeValue(forKey: docId)
            sealedVaultCiphertextCache.removeValue(forKey: docId)
            _cachedVisibleBlocks.removeValue(forKey: docId)
        }
        docUndoLRU.removeAll { docIds.contains($0) }
    }

    private static func undoDepthCap(forBlockCount count: Int) -> Int {
        if count > 2_000 { return 15 }
        if count > 500 { return 35 }
        return 80
    }

    private func undoStack(for docId: String, blockCountHint: Int? = nil) -> UndoCoordinator<EditorUndoSnapshot> {
        let cap = blockCountHint.map(Self.undoDepthCap(forBlockCount:))
        if let existing = docUndoStacks[docId] {
            if let cap { existing.setMaxDepth(cap) }
            if docUndoLRU.last != docId {
                docUndoLRU.removeAll { $0 == docId }
                docUndoLRU.append(docId)
            }
            return existing
        }
        let created = UndoCoordinator<EditorUndoSnapshot>(maxDepth: cap ?? 80)
        docUndoStacks[docId] = created
        docUndoLRU.append(docId)
        while docUndoLRU.count > Self.maxRetainedUndoDocuments {
            let evicted = docUndoLRU.removeFirst()
            if evicted != docId {
                docUndoStacks.removeValue(forKey: evicted)
            }
        }
        return created
    }

    public func breakUndoGrouping(in docId: String) {
        docUndoStacks[docId]?.breakGrouping()
    }

    /// Returns flat visible blocks respecting Craft's flat-indentation toggle folding.
    public func visibleBlocks(in docId: String) -> [Block] {
        guard let doc = document(for: docId) else { return [] }
        let ver = _documentsVersion
        if let cached = _cachedVisibleBlocks[docId], cached.version == ver {
            return cached.value
        }
        var visible: [Block] = []
        visible.reserveCapacity(doc.blocks.count)
        var collapsedIndentFloor: Int? = nil

        for block in doc.blocks where block.deletedAt == nil {
            if let floor = collapsedIndentFloor {
                if block.indentLevel > floor {
                    continue
                } else {
                    collapsedIndentFloor = nil
                }
            }
            visible.append(block)
            if block.listStyle == .toggle && !block.isToggleExpanded {
                collapsedIndentFloor = block.indentLevel
            }
        }
        if _cachedVisibleBlocks.count > 12 {
            _cachedVisibleBlocks.removeAll(keepingCapacity: true)
        }
        _cachedVisibleBlocks[docId] = (ver, visible)
        return visible
    }

    public func mutateBlocks(
        in docId: String,
        coalesceUndo: Bool = false,
        _ transform: (inout [Block]) -> Void
    ) {
        if !isFlushingPendingText {
            flushPendingTextEdit()
        }
        guard !isPrivateID(docId) || (offlineOpenKeys[docId] != nil && !offlineTransition) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let stack = undoStack(for: docId, blockCountHint: documents[idx].blocks.count)
        let window: TimeInterval = coalesceUndo ? 1.0 : 0.0
        if !stack.shouldCoalesce(window: window) {
            let revision = documents[idx].countRevision
            if !stack.lastSnapshotMatchesRevision(revision) {
                let beforeSnapshot = EditorUndoSnapshot(
                    blocks: documents[idx].blocks,
                    activeBlockId: activeBlockId,
                    selectedBlockIds: selectedBlockIds,
                    caretUTF16Offset: activeCaretUTF16Offset,
                    blockRevision: revision
                )
                stack.record(before: beforeSnapshot, coalesceWindow: window, assumeChanged: true)
            }
        } else {
            // Refresh coalesce timestamp & clear redo stack in O(1) without cloning/comparing blocks
            stack.record(before: EditorUndoSnapshot(blocks: [], activeBlockId: nil, selectedBlockIds: []), coalesceWindow: window)
        }
        transform(&documents[idx].blocks)
        if documents[idx].blocks.isEmpty {
            let fresh = Block(documentId: docId, content: "")
            documents[idx].blocks.append(fresh)
            activeBlockId = fresh.id
        }
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx])
    }

    public func undo(in docId: String) {
        flushPendingTextEdit()
        guard !isPrivateID(docId) || (offlineOpenKeys[docId] != nil && !offlineTransition) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let currentSnapshot = EditorUndoSnapshot(
            blocks: documents[idx].blocks,
            activeBlockId: activeBlockId,
            selectedBlockIds: selectedBlockIds,
            caretUTF16Offset: activeCaretUTF16Offset
        )
        guard let restored = undoStack(for: docId).undo(current: currentSnapshot) else { return }
        applyUndoSnapshot(restored, docIndex: idx)
    }

    public func redo(in docId: String) {
        flushPendingTextEdit()
        guard !isPrivateID(docId) || (offlineOpenKeys[docId] != nil && !offlineTransition) else { return }
        guard let idx = documentIndex(for: docId) else { return }
        let currentSnapshot = EditorUndoSnapshot(
            blocks: documents[idx].blocks,
            activeBlockId: activeBlockId,
            selectedBlockIds: selectedBlockIds,
            caretUTF16Offset: activeCaretUTF16Offset
        )
        guard let restored = undoStack(for: docId).redo(current: currentSnapshot) else { return }
        applyUndoSnapshot(restored, docIndex: idx)
    }

    private func applyUndoSnapshot(_ snapshot: EditorUndoSnapshot, docIndex: Int) {
        documents[docIndex].blocks = snapshot.blocks
        documents[docIndex].updatedAt = Date()
        activeBlockId = snapshot.activeBlockId
        selectedBlockIds = snapshot.selectedBlockIds
        if !snapshot.selectedBlockIds.isEmpty {
            editorSelectionMode = .blockSelection
        } else if let blockId = snapshot.activeBlockId {
            editorSelectionMode = .inlineSelection
            caretRequest = BlockCaretRequest(blockId: blockId, utf16Offset: snapshot.caretUTF16Offset)
        } else {
            editorSelectionMode = .noSelection
        }
        persistAndReindex(documents[docIndex])
    }

    // MARK: - Selection & Navigation State Machine

    public func enterInlineEditing(blockId: String, utf16Offset: Int? = nil, desiredX: Double? = nil, fromBottom: Bool = false) {
        if activeBlockId != nil && activeBlockId != blockId {
            flushPendingTextEdit()
        }
        activeBlockId = blockId
        selectedBlockIds.removeAll()
        selectionAnchorBlockId = blockId
        editorSelectionMode = .inlineSelection
        if let utf16Offset { activeCaretUTF16Offset = utf16Offset }
        caretRequest = BlockCaretRequest(blockId: blockId, utf16Offset: utf16Offset, desiredX: desiredX, fromBottom: fromBottom)
    }

    public func focusTitle(desiredX: Double? = nil) {
        selectedBlockIds.removeAll()
        editorSelectionMode = .titleInlineSelection
        caretRequest = BlockCaretRequest(blockId: nil, desiredX: desiredX, fromBottom: true)
    }

    public func selectSingleBlock(_ blockId: String) {
        activeBlockId = blockId
        selectedBlockIds = [blockId]
        selectionAnchorBlockId = blockId
        editorSelectionMode = .blockSelection
    }

    public func toggleBlockSelection(_ blockId: String) {
        if selectedBlockIds.contains(blockId) {
            selectedBlockIds.remove(blockId)
            if selectedBlockIds.isEmpty {
                editorSelectionMode = .noSelection
            }
        } else {
            selectedBlockIds.insert(blockId)
            activeBlockId = blockId
            if selectionAnchorBlockId == nil { selectionAnchorBlockId = blockId }
            editorSelectionMode = .blockSelection
        }
    }

    public func extendBlockSelection(in docId: String, to targetBlockId: String) {
        let visible = visibleBlocks(in: docId)
        let anchorId = selectionAnchorBlockId ?? activeBlockId ?? targetBlockId
        guard let anchorIdx = visible.firstIndex(where: { $0.id == anchorId }),
              let targetIdx = visible.firstIndex(where: { $0.id == targetBlockId }) else {
            selectSingleBlock(targetBlockId)
            return
        }
        let range = min(anchorIdx, targetIdx)...max(anchorIdx, targetIdx)
        selectedBlockIds = Set(visible[range].map(\.id))
        activeBlockId = targetBlockId
        selectionAnchorBlockId = anchorId
        editorSelectionMode = .blockSelection
    }

    public func selectAllBlocks(in docId: String) {
        let visible = visibleBlocks(in: docId)
        selectedBlockIds = Set(visible.map(\.id))
        if activeBlockId == nil { activeBlockId = visible.first?.id }
        editorSelectionMode = .blockSelection
    }

    public func clearBlockSelection() {
        selectedBlockIds.removeAll()
        selectionAnchorBlockId = nil
        if editorSelectionMode == .blockSelection {
            editorSelectionMode = .noSelection
        }
    }

    /// Jumps vertically between visible blocks preserving horizontal X coordinate (or extending block selection).
    public func focusAdjacentBlock(in docId: String, from blockId: String, direction: Int, desiredX: Double?, extendSelection: Bool = false) {
        let visible = visibleBlocks(in: docId)
        guard let currentIdx = visible.firstIndex(where: { $0.id == blockId }) else { return }
        let nextIdx = currentIdx + direction

        if nextIdx < 0 {
            if !extendSelection {
                focusTitle(desiredX: desiredX)
            }
            return
        }
        guard nextIdx < visible.count else { return }
        let target = visible[nextIdx]

        if extendSelection {
            if selectionAnchorBlockId == nil { selectionAnchorBlockId = blockId }
            extendBlockSelection(in: docId, to: target.id)
            return
        }

        if target.isEditableTextBlock {
            enterInlineEditing(blockId: target.id, desiredX: desiredX, fromBottom: direction < 0)
        } else {
            selectSingleBlock(target.id)
        }
    }

    // MARK: - v2 Smart Block Insertion, Split, Backspace & Forward Delete

    @discardableResult
    public func insertBlock(in docId: String, after blockId: String?, block newBlock: Block? = nil) -> Block {
        let created = newBlock ?? Block(documentId: docId, content: "")
        mutateBlocks(in: docId) { blocks in
            if let afterId = blockId, let idx = blocks.firstIndex(where: { $0.id == afterId }) {
                blocks.insert(created, at: idx + 1)
            } else {
                blocks.append(created)
            }
        }
        if created.isEditableTextBlock {
            enterInlineEditing(blockId: created.id, utf16Offset: 0)
        } else {
            selectSingleBlock(created.id)
        }
        return created
    }

    /// Inserts a non-text/structured block cleanly: replaces an empty plain body block instead of leaving
    /// blank ghost lines, and guarantees an editable body block right below when requested.
    @discardableResult
    public func insertStructuredBlock(in docId: String, after targetId: String?, block newBlock: Block, focusTrailingBody: Bool = false) -> Block {
        var trailingBodyId: String?
        mutateBlocks(in: docId) { blocks in
            let insertIndex: Int
            if let targetId, let idx = blocks.firstIndex(where: { $0.id == targetId }) {
                if blocks[idx].isEmptyPlainBody {
                    blocks[idx] = newBlock
                    insertIndex = idx
                } else {
                    blocks.insert(newBlock, at: idx + 1)
                    insertIndex = idx + 1
                }
            } else {
                blocks.append(newBlock)
                insertIndex = blocks.count - 1
            }

            if focusTrailingBody {
                let nextIdx = insertIndex + 1
                if nextIdx < blocks.count && blocks[nextIdx].isEditableTextBlock {
                    trailingBodyId = blocks[nextIdx].id
                } else {
                    let body = Block(documentId: docId, content: "")
                    blocks.insert(body, at: nextIdx)
                    trailingBodyId = body.id
                }
            }
        }

        if let trailingBodyId {
            enterInlineEditing(blockId: trailingBodyId, utf16Offset: 0)
        } else {
            selectSingleBlock(newBlock.id)
        }
        return newBlock
    }

    /// Updates the selected separator in place if one is selected; otherwise inserts a separator cleanly
    /// after the active block and focuses a fresh body block below it.
    public func insertOrUpdateSeparator(in docId: String, after targetId: String?, style: SeparatorStyle) {
        if let doc = document(for: docId),
           let activeId = targetId ?? activeBlockId,
           let activeBlock = doc.blocks.first(where: { $0.id == activeId }),
           activeBlock.kind == .line {
            updateBlock(in: docId, blockId: activeId) { $0.separatorStyle = style }
            selectSingleBlock(activeId)
            return
        }
        let sep = Block(documentId: docId, kind: .line, content: "---", separatorStyle: style)
        _ = insertStructuredBlock(in: docId, after: targetId ?? activeBlockId, block: sep, focusTrailingBody: true)
    }

    /// Craft Spec 02 §2.1 Return handler: handles empty-list outdent/exit, decoration exit, and mid-text UTF-16 split.
    public func splitBlock(in docId: String, blockId: String, atUTF16Offset offset: Int) {
        flushPendingTextEdit()
        guard let doc = document(for: docId),
              let idx = doc.blocks.firstIndex(where: { $0.id == blockId }) else { return }
        let block = doc.blocks[idx]
        let utf16Len = block.content.utf16.count
        let clampedOffset = max(0, min(offset, utf16Len))

        // Empty list item: outdent first, then exit list (and reset custom block color)
        if utf16Len == 0 && block.listStyle != .none {
            mutateBlocks(in: docId) { blocks in
                guard let i = blocks.firstIndex(where: { $0.id == blockId }) else { return }
                if blocks[i].indentLevel > 0 {
                    blocks[i].indentLevel -= 1
                } else {
                    blocks[i].listStyle = .none
                    blocks[i].userDefinedListNumber = nil
                    blocks[i].task = nil
                    blocks[i].color = .primary
                }
            }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }

        // Empty callout/focus decoration: exit decoration
        if utf16Len == 0 && block.decoration != .none {
            mutateBlocks(in: docId) { blocks in
                guard let i = blocks.firstIndex(where: { $0.id == blockId }) else { return }
                blocks[i].decoration = .none
                blocks[i].color = .primary
            }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }

        let nsContent = block.content as NSString
        let leadingText = nsContent.substring(to: clampedOffset)
        let trailingText = nsContent.substring(from: clampedOffset)
        let (leadingRuns, trailingRuns) = TextRunAttributes.split(block.runs, at: clampedOffset, totalLength: utf16Len)

        let nextStyle: BlockTextStyle = {
            if clampedOffset == utf16Len && block.textStyle != .body {
                return .body
            }
            return trailingText.isEmpty ? .body : block.textStyle
        }()

        let nextListStyle: BlockListStyle = (block.listStyle == .toggle && clampedOffset == utf16Len) ? .none : block.listStyle
        // Block color stays scoped to the current block when starting a fresh paragraph,
        // while continuing naturally across items in the same list (bullets/numbered/todos).
        let nextColor: BlockColor = (nextListStyle != .none || !trailingText.isEmpty) ? block.color : .primary

        var newBlock = Block(
            documentId: docId,
            kind: .text,
            content: trailingText,
            runs: trailingRuns,
            textStyle: nextStyle,
            listStyle: nextListStyle,
            indentLevel: block.indentLevel,
            alignment: block.alignment,
            decoration: block.decoration,
            color: nextColor,
            fontOverride: block.fontOverride
        )
        if newBlock.listStyle == .todo {
            newBlock.task = TaskMetadata(state: .pending)
        }

        mutateBlocks(in: docId) { blocks in
            guard let i = blocks.firstIndex(where: { $0.id == blockId }) else { return }
            blocks[i].content = leadingText
            blocks[i].runs = leadingRuns
            blocks.insert(newBlock, at: i + 1)
        }
        enterInlineEditing(blockId: newBlock.id, utf16Offset: 0)
    }

    /// Craft Spec 02 §2.2 Backspace at offset 0 strict 5-step precedence.
    public func backspaceAtStart(in docId: String, blockId: String) {
        flushPendingTextEdit()
        guard let doc = document(for: docId),
              let idx = doc.blocks.firstIndex(where: { $0.id == blockId }) else { return }
        let block = doc.blocks[idx]

        // 1. Clear list style
        if block.listStyle != .none {
            updateBlock(in: docId, blockId: blockId) { blk in
                blk.listStyle = .none
                blk.userDefinedListNumber = nil
                blk.task = nil
            }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }
        // 2. Clear decoration
        if block.decoration != .none {
            updateBlock(in: docId, blockId: blockId) { $0.decoration = .none }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }
        // 3. Decrease indentation
        if block.indentLevel > 0 {
            updateBlock(in: docId, blockId: blockId) { $0.indentLevel -= 1 }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }
        // 4. Reset heading/caption style when empty
        if block.textStyle != .body && block.textStyle != .pageRegular && block.textStyle != .pageCard && block.content.isEmpty {
            updateBlock(in: docId, blockId: blockId) { $0.textStyle = .body }
            enterInlineEditing(blockId: blockId, utf16Offset: 0)
            return
        }

        // 5. Merge with previous visible block (or delete empty first block / select non-text previous block)
        let visible = visibleBlocks(in: docId)
        guard let visIdx = visible.firstIndex(where: { $0.id == blockId }) else { return }
        if visIdx == 0 {
            if block.content.isEmpty && visible.count > 1 {
                let next = visible[1]
                mutateBlocks(in: docId) { blocks in
                    blocks.removeAll(where: { $0.id == blockId })
                }
                if next.isEditableTextBlock {
                    enterInlineEditing(blockId: next.id, utf16Offset: 0)
                } else {
                    selectSingleBlock(next.id)
                }
            }
            return
        }
        let prev = visible[visIdx - 1]

        if prev.isEditableTextBlock {
            let joinOffset = prev.content.utf16.count
            let shiftedRuns = TextRunAttributes.shifted(block.runs, by: joinOffset)
            mutateBlocks(in: docId) { blocks in
                guard let prevIdx = blocks.firstIndex(where: { $0.id == prev.id }),
                      let curIdx = blocks.firstIndex(where: { $0.id == blockId }) else { return }
                blocks[prevIdx].content += block.content
                blocks[prevIdx].runs = TextRunAttributes.normalize(blocks[prevIdx].runs + shiftedRuns, utf16Length: blocks[prevIdx].content.utf16.count)
                blocks.remove(at: curIdx)
            }
            enterInlineEditing(blockId: prev.id, utf16Offset: joinOffset)
        } else if block.content.isEmpty {
            mutateBlocks(in: docId) { blocks in
                blocks.removeAll(where: { $0.id == blockId })
            }
            selectSingleBlock(prev.id)
        } else {
            selectSingleBlock(prev.id)
        }
    }

    /// Craft Spec 02 §2.2 Forward Delete at end of block.
    public func forwardDeleteAtEnd(in docId: String, blockId: String) {
        flushPendingTextEdit()
        let visible = visibleBlocks(in: docId)
        guard let visIdx = visible.firstIndex(where: { $0.id == blockId }), visIdx + 1 < visible.count else { return }
        let current = visible[visIdx]
        let next = visible[visIdx + 1]

        if next.isEditableTextBlock {
            let joinOffset = current.content.utf16.count
            let shiftedRuns = TextRunAttributes.shifted(next.runs, by: joinOffset)
            mutateBlocks(in: docId) { blocks in
                guard let curIdx = blocks.firstIndex(where: { $0.id == blockId }),
                      let nextIdx = blocks.firstIndex(where: { $0.id == next.id }) else { return }
                blocks[curIdx].content += next.content
                blocks[curIdx].runs = TextRunAttributes.normalize(blocks[curIdx].runs + shiftedRuns, utf16Length: blocks[curIdx].content.utf16.count)
                blocks.remove(at: nextIdx)
            }
            enterInlineEditing(blockId: blockId, utf16Offset: joinOffset)
        } else if next.kind == .line || next.content.isEmpty {
            mutateBlocks(in: docId) { blocks in
                blocks.removeAll(where: { $0.id == next.id })
            }
            enterInlineEditing(blockId: blockId, utf16Offset: current.content.utf16.count)
        } else {
            selectSingleBlock(next.id)
        }
    }

    public func updateBlock(in docId: String, blockId: String, coalesceUndo: Bool = false, _ mutate: (inout Block) -> Void) {
        var mutatedTaskTitle: String? = nil
        var completedTaskAt: Date?
        var updatedScheduleDate: Date? = nil
        mutateBlocks(in: docId, coalesceUndo: coalesceUndo) { blocks in
            _ = Self.mutateBlockRecursive(in: &blocks, id: blockId) { block in
                let wasCompleted = block.task?.state == .completed
                mutate(&block)
                if !wasCompleted, block.isTask, block.task?.state == .completed {
                    completedTaskAt = block.task?.checkedDate ?? Date()
                }
                if block.isTask {
                    mutatedTaskTitle = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    updatedScheduleDate = block.task?.scheduleDate
                }
            }
        }
        if let completedTaskAt, let doc = document(for: docId), !doc.isTrashed, !doc.isLocked, !doc.isHiddenPreferencesDocument {
            captureAchievement("tasks", identity: blockId, at: completedTaskAt)
        }
        if let newDate = updatedScheduleDate,
           let doc = document(for: docId),
           doc.isHiddenTaskDocument {
            let targetDocId = Self.taskDayDocumentId(for: newDate)
            if targetDocId != docId {
                moveTaskBlock(blockId: blockId, fromDocId: docId, toDay: newDate)
            }
        }
        if let title = mutatedTaskTitle, !isPrivateID(docId) {
            scheduleDebouncedCloudSync(delayOverride: 0.25)
            if documentAllowsPreview(docId) { onTaskMutatedForLiveSync?(title.isEmpty ? "Task updated" : title) }
        }
    }

    public func deleteBlock(in docId: String, blockId: String) {
        deleteBlocks(in: docId, blockIds: [blockId])
    }

    public func deleteBlocks(in docId: String, blockIds: Set<String>) {
        guard !blockIds.isEmpty else { return }
        var fallbackBlock: Block?
        var deletedAnyTask = false
        let now = Date()
        mutateBlocks(in: docId) { blocks in
            let firstRemovedIdx = blocks.firstIndex(where: { blockIds.contains($0.id) }) ?? 0
            var remainingIds = blockIds
            // Single-pass top-level tombstone/removal so deleting K blocks in an N-block doc is O(N) instead of O(K*N).
            for idx in blocks.indices where remainingIds.contains(blocks[idx].id) {
                let id = blocks[idx].id
                if blocks[idx].isTaskOrTombstone {
                    blocks[idx].stripPayloadForTombstone(deletedAt: now)
                    deletedAnyTask = true
                }
                remainingIds.remove(id)
            }
            blocks.removeAll(where: { blockIds.contains($0.id) && !$0.isTaskOrTombstone })
            if !remainingIds.isEmpty {
                Self.tombstoneOrRemoveBlocksRecursive(in: &blocks, ids: &remainingIds, now: now, deletedTask: &deletedAnyTask)
            }
            let liveBlocks = blocks.filter { $0.deletedAt == nil }
            if liveBlocks.isEmpty {
                let fresh = Block(documentId: docId, content: "")
                blocks.append(fresh)
                fallbackBlock = fresh
            } else {
                let safeIdx = max(0, min(firstRemovedIdx - 1, liveBlocks.count - 1))
                fallbackBlock = liveBlocks[safeIdx]
            }
        }
        if deletedAnyTask, !isPrivateID(docId) {
            scheduleDebouncedCloudSync(delayOverride: 0.05)
            if documentAllowsPreview(docId) { onTaskMutatedForLiveSync?("Task deleted") }
        }
        selectedBlockIds.removeAll()
        if let fb = fallbackBlock {
            if fb.isEditableTextBlock {
                enterInlineEditing(blockId: fb.id, utf16Offset: fb.content.utf16.count)
            } else {
                selectSingleBlock(fb.id)
            }
        }
    }

    public func duplicateBlock(in docId: String, blockId: String) {
        duplicateBlocks(in: docId, blockIds: [blockId])
    }

    public func duplicateBlocks(in docId: String, blockIds: Set<String>) {
        guard !blockIds.isEmpty else { return }
        var newIds: Set<String> = []
        mutateBlocks(in: docId) { blocks in
            let indices = blocks.indices.filter { blockIds.contains(blocks[$0].id) }
            guard let lastIdx = indices.last else { return }
            let clones = indices.map { idx -> Block in
                return cloneBlock(blocks[idx], newDocumentId: docId)
            }
            newIds = Set(clones.map(\.id))
            blocks.insert(contentsOf: clones, at: lastIdx + 1)
        }
        if newIds.count == 1, let onlyId = newIds.first {
            enterInlineEditing(blockId: onlyId, utf16Offset: 0)
        } else if !newIds.isEmpty {
            selectedBlockIds = newIds
            activeBlockId = newIds.first
            editorSelectionMode = .blockSelection
        }
    }

    public func indentBlocks(in docId: String, blockIds: Set<String>, delta: Int) {
        guard !blockIds.isEmpty else { return }
        mutateBlocks(in: docId) { blocks in
            for idx in blocks.indices where blockIds.contains(blocks[idx].id) {
                blocks[idx].indentLevel = max(0, min(8, blocks[idx].indentLevel + delta))
            }
        }
    }

    public func moveBlock(in docId: String, blockId: String, offset: Int) {
        moveBlocks(in: docId, blockIds: [blockId], offset: offset)
    }

    public func moveBlocks(in docId: String, blockIds: Set<String>, offset: Int) {
        guard !blockIds.isEmpty, offset != 0 else { return }
        mutateBlocks(in: docId) { blocks in
            let indices = blocks.indices.filter { blockIds.contains(blocks[$0].id) }
            guard let first = indices.first, let last = indices.last else { return }
            if offset < 0 && first == 0 { return }
            if offset > 0 && last == blocks.count - 1 { return }
            let extracted = indices.map { blocks[$0] }
            for i in indices.reversed() { blocks.remove(at: i) }
            let insertAt = max(0, min(blocks.count, first + offset))
            blocks.insert(contentsOf: extracted, at: insertAt)
        }
    }

    public func reorderBlock(in docId: String, sourceId: String, targetId: String, placeAfter: Bool) {
        guard sourceId != targetId else { return }
        mutateBlocks(in: docId) { blocks in
            guard let fromIdx = blocks.firstIndex(where: { $0.id == sourceId }) else { return }
            let item = blocks.remove(at: fromIdx)
            guard let targetIdx = blocks.firstIndex(where: { $0.id == targetId }) else {
                blocks.append(item)
                return
            }
            let dest = placeAfter ? min(blocks.count, targetIdx + 1) : targetIdx
            blocks.insert(item, at: dest)
        }
    }

    public func moveBlockToEdge(in docId: String, blockId: String, top: Bool) {
        mutateBlocks(in: docId) { blocks in
            guard let idx = blocks.firstIndex(where: { $0.id == blockId }) else { return }
            let item = blocks.remove(at: idx)
            blocks.insert(item, at: top ? 0 : blocks.count)
        }
    }

    /// Applies a color to the active inline text selection if text is selected, otherwise to the whole active/selected block(s).
    public func applyColorToSelectionOrBlocks(in docId: String, color: BlockColor) {
        flushPendingTextEdit()
        if editorSelectionMode == .inlineSelection,
           let blockId = activeBlockId,
           let loc = activeCaretUTF16Offset,
           activeSelectionLength > 0 {
            let selLen = activeSelectionLength
            updateBlock(in: docId, blockId: blockId) { blk in
                var runs = blk.runs
                let hex: String? = (color == .primary) ? nil : color.hex
                if let hex {
                    runs.append(TextRunAttributes(location: loc, length: selLen, textColorHex: hex))
                } else {
                    runs = runs.map { r in
                        var c = r
                        if r.location < loc + selLen && r.upperBound > loc { c.textColorHex = nil }
                        return c
                    }
                }
                blk.runs = TextRunAttributes.normalize(runs, utf16Length: blk.content.utf16.count)
            }
            return
        }
        let targets: Set<String> = selectedBlockIds.isEmpty ? (activeBlockId.map { [$0] } ?? []) : selectedBlockIds
        guard !targets.isEmpty else { return }
        mutateBlocks(in: docId) { blocks in
            for i in blocks.indices where targets.contains(blocks[i].id) {
                blocks[i].color = color
                blocks[i].runs = TextRunAttributes.normalize(blocks[i].runs.map { var r = $0; r.textColorHex = nil; return r }, utf16Length: blocks[i].content.utf16.count)
            }
        }
    }

    /// Toggles bold/italic/strikethrough/code on selected UTF-16 range if non-empty, else on whole active/selected block(s).
    public func toggleStyleFlagOnSelectionOrBlocks(in docId: String, flag: String) {
        flushPendingTextEdit()
        if editorSelectionMode == .inlineSelection,
           let blockId = activeBlockId,
           let loc = activeCaretUTF16Offset,
           activeSelectionLength > 0 {
            let selLen = activeSelectionLength
            updateBlock(in: docId, blockId: blockId) { blk in
                var runs = blk.runs
                let hasFlag = runs.contains { r in
                    r.location <= loc && r.upperBound >= loc + selLen && {
                        switch flag {
                        case "bold": r.isBold
                        case "italic": r.isItalic
                        case "strike": r.isStrikethrough
                        case "code": r.isCode
                        default: false
                        }
                    }()
                }
                if !hasFlag {
                    var added = TextRunAttributes(location: loc, length: selLen)
                    switch flag {
                    case "bold": added.isBold = true
                    case "italic": added.isItalic = true
                    case "strike": added.isStrikethrough = true
                    case "code": added.isCode = true
                    default: break
                    }
                    runs.append(added)
                } else {
                    runs = runs.map { r in
                        var c = r
                        if r.location < loc + selLen && r.upperBound > loc {
                            switch flag {
                            case "bold": c.isBold = false
                            case "italic": c.isItalic = false
                            case "strike": c.isStrikethrough = false
                            case "code": c.isCode = false
                            default: break
                            }
                        }
                        return c
                    }
                }
                blk.runs = TextRunAttributes.normalize(runs, utf16Length: blk.content.utf16.count)
            }
            return
        }
        let targets: Set<String> = selectedBlockIds.isEmpty ? (activeBlockId.map { [$0] } ?? []) : selectedBlockIds
        guard !targets.isEmpty else { return }
        mutateBlocks(in: docId) { blocks in
            for i in blocks.indices where targets.contains(blocks[i].id) {
                switch flag {
                case "bold": blocks[i].isBold.toggle()
                case "italic": blocks[i].isItalic.toggle()
                case "strike": blocks[i].isStrikethrough.toggle()
                case "code": blocks[i].isInlineCode.toggle()
                default: break
                }
            }
        }
    }

    /// Multi-line or rich Markdown/HTML paste helper: converts clipboard HTML (when available)
    /// into canonical Markdown, parses headings, code blocks, lists, quotes, tables, and inline
    /// formatting (**bold**, *italic*, `code`, ~~strike~~, [link](url)) into structured blocks in
    /// a single undo step without creating blank-line gaps.
    public func pasteContent(
        in docId: String,
        blockId: String,
        atUTF16Offset offset: Int,
        selectionLength: Int = 0,
        text: String,
        html: String? = nil
    ) {
        flushPendingTextEdit()
        let convertedHTML = html.flatMap { HTMLToMarkdownConverter.convert($0) }
        let sourceText = (convertedHTML?.isEmpty == false ? convertedHTML! : text)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !sourceText.isEmpty else { return }
        guard let doc = document(for: docId),
              let idx = doc.blocks.firstIndex(where: { $0.id == blockId }) else { return }

        let parsed = MarkdownBlockParser.parseBlocks(
            from: sourceText,
            documentId: docId,
            extractFirstH1AsTitle: false
        )
        var parsedBlocks = parsed.blocks
        guard !parsedBlocks.isEmpty else { return }

        let block = doc.blocks[idx]
        let nsContent = block.content as NSString
        let clampedStart = max(0, min(offset, nsContent.length))
        let clampedEnd = max(clampedStart, min(offset + max(0, selectionLength), nsContent.length))
        let head = nsContent.substring(to: clampedStart)
        let tail = nsContent.substring(from: clampedEnd)
        let (headRuns, _) = TextRunAttributes.split(block.runs, at: clampedStart, totalLength: nsContent.length)
        let (_, tailRuns) = TextRunAttributes.split(block.runs, at: clampedEnd, totalLength: nsContent.length)

        var lastBlockId = blockId
        var lastCaretOffset = 0
        var lastIsEditable = true

        mutateBlocks(in: docId) { blocks in
            guard let i = blocks.firstIndex(where: { $0.id == blockId }) else { return }

            let canReplaceCurrent = head.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                blocks[i].listStyle == .none &&
                blocks[i].textStyle == .body &&
                blocks[i].decoration == .none

            if canReplaceCurrent {
                if !tail.isEmpty {
                    if parsedBlocks[parsedBlocks.count - 1].isEditableTextBlock {
                        let tailShift = parsedBlocks[parsedBlocks.count - 1].content.utf16.count
                        let shiftedTail = TextRunAttributes.shifted(tailRuns, by: tailShift)
                        parsedBlocks[parsedBlocks.count - 1].content += tail
                        parsedBlocks[parsedBlocks.count - 1].runs = TextRunAttributes.normalize(
                            parsedBlocks[parsedBlocks.count - 1].runs + shiftedTail,
                            utf16Length: parsedBlocks[parsedBlocks.count - 1].content.utf16.count
                        )
                        lastCaretOffset = tailShift
                    } else {
                        let tailBlk = Block(
                            documentId: docId,
                            content: tail,
                            runs: tailRuns,
                            indentLevel: block.indentLevel
                        )
                        parsedBlocks.append(tailBlk)
                        lastCaretOffset = 0
                    }
                } else {
                    lastCaretOffset = parsedBlocks[parsedBlocks.count - 1].content.utf16.count
                }
                let last = parsedBlocks[parsedBlocks.count - 1]
                lastBlockId = last.id
                lastIsEditable = last.isEditableTextBlock
                blocks.replaceSubrange(i...i, with: parsedBlocks)
            } else {
                // Pasting mid-block: merge first parsed plain paragraph into head.
                if parsedBlocks[0].kind == .text &&
                    parsedBlocks[0].textStyle == .body &&
                    parsedBlocks[0].listStyle == .none &&
                    parsedBlocks[0].decoration == .none {
                    let first = parsedBlocks.removeFirst()
                    let firstShiftedRuns = TextRunAttributes.shifted(first.runs, by: head.utf16.count)
                    blocks[i].content = head + first.content
                    blocks[i].runs = TextRunAttributes.normalize(
                        headRuns + firstShiftedRuns,
                        utf16Length: blocks[i].content.utf16.count
                    )
                } else {
                    blocks[i].content = head
                    blocks[i].runs = TextRunAttributes.normalize(headRuns, utf16Length: head.utf16.count)
                }

                if !tail.isEmpty {
                    if let lastIdx = parsedBlocks.indices.last, parsedBlocks[lastIdx].isEditableTextBlock {
                        let tailShift = parsedBlocks[lastIdx].content.utf16.count
                        let shiftedTail = TextRunAttributes.shifted(tailRuns, by: tailShift)
                        parsedBlocks[lastIdx].content += tail
                        parsedBlocks[lastIdx].runs = TextRunAttributes.normalize(
                            parsedBlocks[lastIdx].runs + shiftedTail,
                            utf16Length: parsedBlocks[lastIdx].content.utf16.count
                        )
                        lastCaretOffset = tailShift
                    } else if parsedBlocks.isEmpty {
                        let tailShift = blocks[i].content.utf16.count
                        let shiftedTail = TextRunAttributes.shifted(tailRuns, by: tailShift)
                        blocks[i].content += tail
                        blocks[i].runs = TextRunAttributes.normalize(
                            blocks[i].runs + shiftedTail,
                            utf16Length: blocks[i].content.utf16.count
                        )
                        lastCaretOffset = tailShift
                    } else {
                        parsedBlocks.append(Block(documentId: docId, content: tail, runs: tailRuns, indentLevel: block.indentLevel))
                        lastCaretOffset = 0
                    }
                } else if let last = parsedBlocks.last {
                    lastCaretOffset = last.content.utf16.count
                } else {
                    lastCaretOffset = blocks[i].content.utf16.count
                }

                if let last = parsedBlocks.last {
                    lastBlockId = last.id
                    lastIsEditable = last.isEditableTextBlock
                    blocks.insert(contentsOf: parsedBlocks, at: i + 1)
                } else {
                    lastBlockId = blocks[i].id
                    lastIsEditable = blocks[i].isEditableTextBlock
                }
            }
        }

        if lastIsEditable {
            enterInlineEditing(blockId: lastBlockId, utf16Offset: lastCaretOffset)
        } else {
            selectSingleBlock(lastBlockId)
        }
    }

    /// Backwards-compatible wrapper for multi-line plain/Markdown paste.
    public func pasteMultilineText(in docId: String, blockId: String, atUTF16Offset offset: Int, text: String) {
        pasteContent(in: docId, blockId: blockId, atUTF16Offset: offset, selectionLength: 0, text: text, html: nil)
    }

    // MARK: - Tasks & Calendar (Per-Day Hidden Documents)

    // MARK: - Pinboard (Per-Pin Hidden Document Envelopes)

    public func allPins() -> [RoweDocument] {
        let docs = self.documents
        let ver = _documentsVersion
        if let cached = _cachedAllPins, cached.version == ver {
            return cached.value
        }
        let computed = docs
            .filter { $0.isPinboardItem && !$0.isTrashed && $0.pinMetadata != nil }
            .sorted { lhs, rhs in
                let lo = lhs.pinMetadata?.sortOrder ?? lhs.createdAt.timeIntervalSince1970
                let ro = rhs.pinMetadata?.sortOrder ?? rhs.createdAt.timeIntervalSince1970
                if abs(lo - ro) > 1e-6 { return lo > ro }
                return lhs.createdAt > rhs.createdAt
            }
        _cachedAllPins = (ver, computed)
        return computed
    }

    public func allPinTags() -> [(tag: String, count: Int)] {
        let pins = allPins()
        let ver = _documentsVersion
        if let cached = _cachedAllPinTags, cached.version == ver {
            return cached.value
        }
        var counts: [String: Int] = [:]
        for doc in pins {
            for tag in doc.pinMetadata?.effectiveTags ?? [] {
                counts[tag, default: 0] += 1
            }
        }
        let computed = counts
            .map { (tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag < rhs.tag
            }
        _cachedAllPinTags = (ver, computed)
        return computed
    }

    @discardableResult
    public func createPin(
        text: String = "",
        attachments: [PinMediaAttachment] = [],
        linkURL: String? = nil,
        manualTags: [String] = [],
        now: Date = Date()
    ) -> RoweDocument {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedURLString: String? = {
            if let explicit = linkURL?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit
            }
            return PinMetadata.extractFirstURL(from: trimmedText)?.absoluteString
        }()
        let linkMeta: PinLinkMetadata? = resolvedURLString.map { PinLinkMetadata(urlString: $0) }
        let kind: PinContentKind = {
            if !attachments.isEmpty { return .media }
            if linkMeta != nil { return .link }
            return .text
        }()

        let docId = "\(RoweDocument.pinboardDocumentIdPrefix)\(UUID().uuidString.lowercased())"
        let maxSort = allPins().compactMap { $0.pinMetadata?.sortOrder }.max() ?? now.timeIntervalSince1970
        let pinMeta = PinMetadata(
            kind: kind,
            text: trimmedText,
            attachments: attachments,
            link: linkMeta,
            autoTags: [],
            manualTags: PinMetadata.normalizeTagList(manualTags),
            dismissedAutoTags: [],
            extractedOCRText: nil,
            isTaggingInFlight: true,
            sortOrder: max(now.timeIntervalSince1970, maxSort + 1.0),
            createdAt: now
        )
        let doc = RoweDocument(
            id: docId,
            spaceId: space.id,
            title: pinMeta.displayTitle,
            blocks: [],
            isPinboardItem: true,
            pinMetadata: pinMeta,
            authorName: space.authorName,
            createdAt: now,
            updatedAt: now,
            lastViewedAt: now
        )
        documents.insert(doc, at: 0)
        persistAndReindex(doc, fastSync: true)

        let existingBoardTags = allPinTags().map(\.tag)
        let engine = self.pinIntelligence
        Task { @MainActor [weak self] in
            let enriched = await engine.enrich(pin: pinMeta, existingBoardTags: existingBoardTags)
            guard let self, let idx = self.documentIndex(for: docId),
                  var current = self.documents[idx].pinMetadata else { return }
            current.autoTags = enriched.autoTags
            if let ocr = enriched.extractedOCRText, !ocr.isEmpty {
                current.extractedOCRText = ocr
            }
            if let link = enriched.linkMetadata {
                if let existingLink = current.link {
                    current.link = PinLinkMetadata.merged(local: existingLink, remote: link, preferRemote: true)
                } else {
                    current.link = link
                }
            }
            current.isTaggingInFlight = false
            self.documents[idx].pinMetadata = current
            self.documents[idx].title = current.displayTitle
            self.documents[idx].updatedAt = Date()
            self.persistAndReindex(self.documents[idx], fastSync: false)
        }
        return doc
    }

    /// Manually refreshes (or re-fetches) the rich link preview for a Pinboard link item.
    public func refreshPinLinkPreview(id: String) {
        guard let idx = documentIndex(for: id),
              documents[idx].isPinboardItem,
              var meta = documents[idx].pinMetadata else { return }
        let rawURL = meta.link?.urlString
            ?? PinMetadata.extractFirstURL(from: meta.text)?.absoluteString
        guard let urlString = rawURL, !urlString.isEmpty else { return }

        if meta.link == nil {
            meta.link = PinLinkMetadata(urlString: urlString)
        }
        meta.isTaggingInFlight = true
        documents[idx].pinMetadata = meta
        linkPreviewAttemptedPinIds.insert(id)

        let existingLink = meta.link
        let engine = self.pinIntelligence
        let existingBoardTags = allPinTags().map(\.tag)

        Task { @MainActor [weak self] in
            let fetched = await PinLinkPreviewFetcher.shared.fetchPreview(for: urlString, existing: existingLink)
            guard let self, let currentIdx = self.documentIndex(for: id),
                  var current = self.documents[currentIdx].pinMetadata else { return }
            if let fetched {
                current.link = fetched
            }
            // Re-run light tagging if the pin had zero tags and now has rich preview text
            if current.effectiveTags.isEmpty && current.link?.hasRichPreview == true {
                let enriched = await engine.enrich(pin: current, existingBoardTags: existingBoardTags)
                if !enriched.autoTags.isEmpty {
                    current.autoTags = enriched.autoTags
                }
            }
            current.isTaggingInFlight = false
            self.documents[currentIdx].pinMetadata = current
            self.documents[currentIdx].title = current.displayTitle
            self.documents[currentIdx].updatedAt = max(Date(), self.documents[currentIdx].updatedAt.addingTimeInterval(0.005))
            self.persistAndReindex(self.documents[currentIdx], fastSync: false)
        }
    }

    /// Lazily upgrades legacy/incomplete Pinboard link previews (e.g. Twitter/X pins saved before rich previews).
    public func backfillIncompleteLinkPreviewsIfNeeded(limit: Int = 8) {
        guard !linkPreviewBackfillInFlight else { return }
        let candidates = allPins().compactMap { doc -> (String, String, PinLinkMetadata)? in
            guard let pin = doc.pinMetadata, !pin.isTaggingInFlight,
                  !linkPreviewAttemptedPinIds.contains(doc.id) else { return nil }
            if let link = pin.link, link.isLegacyOrIncomplete {
                return (doc.id, link.urlString, link)
            }
            if pin.link == nil, let url = PinMetadata.extractFirstURL(from: pin.text) {
                return (doc.id, url.absoluteString, PinLinkMetadata(urlString: url.absoluteString))
            }
            return nil
        }.prefix(limit)

        guard !candidates.isEmpty else { return }
        linkPreviewBackfillInFlight = true
        for item in candidates {
            linkPreviewAttemptedPinIds.insert(item.0)
        }

        let items = Array(candidates)
        Task { @MainActor [weak self] in
            defer { self?.linkPreviewBackfillInFlight = false }
            let chunkSize = 3
            for start in stride(from: 0, to: items.count, by: chunkSize) {
                let slice = Array(items[start..<min(start + chunkSize, items.count)])
                let results = await withTaskGroup(of: (String, PinLinkMetadata?).self) { group in
                    for entry in slice {
                        group.addTask {
                            let preview = await PinLinkPreviewFetcher.shared.fetchPreview(
                                for: entry.1,
                                existing: entry.2
                            )
                            return (entry.0, preview)
                        }
                    }
                    var collected: [(String, PinLinkMetadata?)] = []
                    for await pair in group {
                        collected.append(pair)
                    }
                    return collected
                }
                guard let self else { return }
                var anyChanged = false
                for (pinId, preview) in results {
                    guard let preview,
                          let idx = self.documentIndex(for: pinId),
                          var current = self.documents[idx].pinMetadata else { continue }
                    let merged = current.link.map { PinLinkMetadata.merged(local: $0, remote: preview, preferRemote: true) } ?? preview
                    if merged != current.link {
                        current.link = merged
                        if current.kind == .text && current.attachments.isEmpty {
                            current.kind = .link
                        }
                        self.documents[idx].pinMetadata = current
                        self.documents[idx].title = current.displayTitle
                        self.documents[idx].updatedAt = max(Date(), self.documents[idx].updatedAt.addingTimeInterval(0.005))
                        self.persistAndReindex(self.documents[idx], fastSync: false)
                        anyChanged = true
                    }
                }
                if anyChanged {
                    self.schedulePersistence(debounceMs: 250)
                }
            }
        }
    }

    public func updatePin(id: String, _ mutate: (inout PinMetadata) -> Void) {
        guard let idx = documentIndex(for: id), documents[idx].isPinboardItem,
              var meta = documents[idx].pinMetadata else { return }
        mutate(&meta)
        documents[idx].pinMetadata = meta
        documents[idx].title = meta.displayTitle
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx], fastSync: true)
    }

    public func deletePin(id: String) {
        guard let idx = documentIndex(for: id), documents[idx].isPinboardItem else { return }
        documents[idx].isTrashed = true
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        if highlightedPinId == id { highlightedPinId = nil }
        persistAndReindex(documents[idx], fastSync: true)
    }

    public func deletePins(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var mutated = false
        for idx in documents.indices where ids.contains(documents[idx].id) && documents[idx].isPinboardItem && !documents[idx].isTrashed {
            documents[idx].isTrashed = true
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutated = true
        }
        if let h = highlightedPinId, ids.contains(h) { highlightedPinId = nil }
        guard mutated else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.12)
        schedulePersistence(debounceMs: 120)
    }

    public func restorePin(id: String) {
        guard let idx = documentIndex(for: id), documents[idx].isPinboardItem else { return }
        documents[idx].isTrashed = false
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        persistAndReindex(documents[idx], fastSync: true)
    }

    public func restorePins(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var mutated = false
        for idx in documents.indices where ids.contains(documents[idx].id) && documents[idx].isPinboardItem && documents[idx].isTrashed {
            documents[idx].isTrashed = false
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutated = true
        }
        guard mutated else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.12)
        schedulePersistence(debounceMs: 120)
    }

    public func addPinTag(id: String, tag: String) {
        let norm = PinMetadata.normalizeTag(tag)
        guard !norm.isEmpty else { return }
        updatePin(id: id) { meta in
            meta.dismissedAutoTags.removeAll { $0 == norm }
            if !meta.manualTags.contains(norm) {
                meta.manualTags.append(norm)
            }
        }
    }

    public func addPinTag(ids: Set<String>, tag: String) {
        let norm = PinMetadata.normalizeTag(tag)
        guard !norm.isEmpty, !ids.isEmpty else { return }
        let now = Date()
        var mutated = false
        for idx in documents.indices where ids.contains(documents[idx].id) && documents[idx].isPinboardItem {
            guard var meta = documents[idx].pinMetadata else { continue }
            meta.dismissedAutoTags.removeAll { $0 == norm }
            if !meta.manualTags.contains(norm) {
                meta.manualTags.append(norm)
            }
            documents[idx].pinMetadata = meta
            documents[idx].updatedAt = now
            dirtyDocumentIds.insert(documents[idx].id)
            dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            pendingReindexDocIds.insert(documents[idx].id)
            mutated = true
        }
        guard mutated else { return }
        scheduleDebouncedCloudSync(delayOverride: 0.20)
        schedulePersistence(debounceMs: 120)
    }

    public func removePinTag(id: String, tag: String) {
        let norm = PinMetadata.normalizeTag(tag)
        guard !norm.isEmpty else { return }
        updatePin(id: id) { meta in
            meta.manualTags.removeAll { $0 == norm }
            if meta.autoTags.contains(norm) {
                meta.autoTags.removeAll { $0 == norm }
                if !meta.dismissedAutoTags.contains(norm) {
                    meta.dismissedAutoTags.append(norm)
                }
            }
        }
    }

    @discardableResult
    public func convertPinToDocument(pinId: String, openImmediately: Bool = true) -> RoweDocument? {
        convertPinsToDocument(pinIds: [pinId], openImmediately: openImmediately)
    }

    @discardableResult
    public func convertPinsToDocument(pinIds: [String], openImmediately: Bool = true) -> RoweDocument? {
        let matched = pinIds.compactMap { id -> (RoweDocument, PinMetadata)? in
            guard let doc = document(for: id), doc.isPinboardItem,
                  let meta = doc.pinMetadata else { return nil }
            return (doc, meta)
        }
        guard !matched.isEmpty else { return nil }

        let newDocId = UUID().uuidString
        var blocks: [Block] = []
        var allTags: [String] = []
        for (idx, entry) in matched.enumerated() {
            let pin = entry.1
            if idx > 0 {
                blocks.append(Block(documentId: newDocId, kind: .line, content: "---", separatorStyle: .regular))
            }
            if let link = pin.link {
                blocks.append(Block(documentId: newDocId, kind: .text, content: link.urlString, textStyle: .caption, color: .gray))
            }
            if !pin.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(Block(documentId: newDocId, kind: .text, content: pin.text))
            }
            for att in pin.attachments {
                blocks.append(Block(documentId: newDocId, kind: .image, content: "", imageBase64: att.imageBase64))
            }
            allTags.append(contentsOf: pin.effectiveTags)
        }
        if blocks.isEmpty {
            blocks.append(Block(documentId: newDocId, content: ""))
        }
        let title: String = matched.count == 1
            ? matched[0].1.displayTitle
            : "Pinboard Collection (\(matched.count))"
        let created = RoweDocument(
            id: newDocId,
            spaceId: space.id,
            title: title,
            blocks: blocks,
            tags: PinMetadata.normalizeTagList(allTags),
            authorName: space.authorName
        )
        documents.insert(created, at: 0)
        persistAndReindex(created, fastSync: true)
        if openImmediately {
            navigate(to: .document(created.id))
        }
        return created
    }

    // MARK: - Habit Cards (Daily Rotating Habits with Zero Carry-Over)

    public func allHabits() -> [RoweDocument] {
        let ver = _documentsVersion
        if let cached = _cachedAllHabits, cached.version == ver {
            return cached.value
        }
        let sorted = documents
            .filter { $0.isHabitCard && !$0.isTrashed && $0.habitMetadata != nil }
            .sorted { lhs, rhs in
                let lo = lhs.habitMetadata?.sortOrder ?? lhs.createdAt.timeIntervalSince1970
                let ro = rhs.habitMetadata?.sortOrder ?? rhs.createdAt.timeIntervalSince1970
                if lo != ro { return lo < ro }
                return lhs.id < rhs.id
            }
        _cachedAllHabits = (ver, sorted)
        return sorted
    }

    public func habitDocument(for id: String) -> RoweDocument? {
        guard let doc = document(for: id), doc.isHabitCard && !doc.isTrashed else { return nil }
        return doc
    }

    @discardableResult
    public func createHabit(
        title: String,
        rotationMode: HabitRotationMode = .daily,
        dailyContent: String = "",
        weekdayEntries: [String: String] = [:],
        cycleEntries: [String] = [],
        cycleAnchorDateKey: String? = nil
    ) -> RoweDocument {
        let now = Date()
        let nextSort = (allHabits().compactMap { $0.habitMetadata?.sortOrder }.max() ?? now.timeIntervalSince1970) + 1.0
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let meta = HabitMetadata(
            title: cleanTitle.isEmpty ? "Untitled Habit" : cleanTitle,
            rotationMode: rotationMode,
            dailyContent: dailyContent,
            weekdayEntries: weekdayEntries,
            cycleEntries: cycleEntries,
            cycleAnchorDateKey: cycleAnchorDateKey ?? HabitMetadata.dateKey(for: now),
            logs: [:],
            sortOrder: nextSort,
            createdAt: now
        )
        let id = "\(RoweDocument.habitDocumentIdPrefix)\(UUID().uuidString.lowercased())"
        let doc = RoweDocument(
            id: id,
            spaceId: space.id,
            title: meta.displayTitle,
            blocks: [],
            isHabitCard: true,
            habitMetadata: meta,
            authorName: space.authorName,
            createdAt: now,
            updatedAt: now,
            lastViewedAt: now
        )
        documents.append(doc)
        persistAndReindex(doc, fastSync: true)
        return doc
    }

    public func updateHabit(id: String, mutate: (inout HabitMetadata) -> Void) {
        guard let idx = documentIndex(for: id),
              documents[idx].isHabitCard,
              var meta = documents[idx].habitMetadata else { return }
        let oldLogs = meta.logs
        mutate(&meta)
        if !documents[idx].isTrashed, !documents[idx].isLocked {
            for (day, entry) in meta.logs where entry.isCompleted && oldLogs[day]?.isCompleted != true {
                captureAchievement("habits", identity: id + ":" + day, at: entry.completedAt ?? entry.updatedAt)
            }
        }
        documents[idx].habitMetadata = meta
        documents[idx].title = meta.displayTitle
        documents[idx].updatedAt = Date()
        persistAndReindex(documents[idx], fastSync: true)
    }

    public func toggleHabitCompletion(id: String, on date: Date, calendar: Calendar = .current) {
        let key = HabitMetadata.dateKey(for: date, calendar: calendar)
        let now = Date()
        updateHabit(id: id) { meta in
            var entry = meta.logs[key] ?? HabitDayLog(isCompleted: false, completedAt: nil, note: "", updatedAt: now)
            entry.isCompleted.toggle()
            entry.completedAt = entry.isCompleted ? now : nil
            entry.updatedAt = now
            meta.logs[key] = entry
        }
    }

    public func setHabitLog(id: String, on date: Date, isCompleted: Bool, note: String? = nil, calendar: Calendar = .current) {
        let key = HabitMetadata.dateKey(for: date, calendar: calendar)
        let now = Date()
        updateHabit(id: id) { meta in
            var entry = meta.logs[key] ?? HabitDayLog(isCompleted: false, completedAt: nil, note: "", updatedAt: now)
            entry.isCompleted = isCompleted
            entry.completedAt = isCompleted ? (entry.completedAt ?? now) : nil
            if let note {
                entry.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            entry.updatedAt = now
            meta.logs[key] = entry
        }
    }

    public func deleteHabit(id: String) {
        guard let idx = documentIndex(for: id), documents[idx].isHabitCard else { return }
        documents[idx].isTrashed = true
        documents[idx].updatedAt = Date()
        persistAndReindex(documents[idx], fastSync: true)
    }

    /// User-visible documents excluding hidden per-day calendar task documents, Pinboard items, Habit Cards, and synced preferences.
    public var visibleDocuments: [RoweDocument] {
        let docs = self.documents
        let ver = _documentsVersion
        if let cached = _cachedVisibleDocs, cached.version == ver {
            return cached.value
        }
        let computed = docs.filter { !$0.isHiddenTaskDocument && !$0.isPinboardItem && !$0.isHabitCard && !$0.isHiddenPreferencesDocument }
        _cachedVisibleDocs = (ver, computed)
        return computed
    }

    /// Redacted cards are a separate cache from editor/domain models.
    public var documentCards: [RoweDocument] {
        let source = visibleDocuments // observe documents even when the cache is warm
        let excluded = privacyExcludedDocumentIDs
        if let cache = _cachedCardDocs, cache.version == _documentsVersion, cache.excluded == excluded { return cache.value }
        let cards = source.map { $0.isLocked || $0.encryptedPayload != nil || excluded.contains($0.id) ? $0.lockedPresentationCard : $0 }
        _cachedCardDocs = (_documentsVersion, excluded, cards)
        return cards
    }

    nonisolated public static func taskDayDateKey(for date: Date) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    nonisolated public static func taskDayDocumentId(for date: Date) -> String {
        "\(RoweDocument.taskDayDocumentIdPrefix)\(taskDayDateKey(for: date))"
    }

    nonisolated public static func taskDayDocumentTitle(for date: Date) -> String {
        dateFormatterLock.lock()
        defer { dateFormatterLock.unlock() }
        return "Tasks · \(taskDayTitleFormatter.string(from: date))"
    }

    /// Returns or creates the deterministic hidden document storing all calendar tasks for `date`.
    @discardableResult
    public func ensureTaskDayDocument(for date: Date) -> RoweDocument {
        let normalized = Calendar.current.startOfDay(for: date)
        let key = Self.taskDayDateKey(for: normalized)
        let docId = Self.taskDayDocumentId(for: normalized)
        if let existingIdx = documentIndex(for: docId) {
            if documents[existingIdx].isTrashed {
                documents[existingIdx].isTrashed = false
            }
            documents[existingIdx].isTaskDayDocument = true
            documents[existingIdx].taskDayDateKey = key
            return documents[existingIdx]
        }
        let doc = RoweDocument(
            id: docId,
            spaceId: space.id,
            folderId: nil,
            title: Self.taskDayDocumentTitle(for: normalized),
            blocks: [],
            isTaskDayDocument: true,
            taskDayDateKey: key,
            authorName: space.authorName
        )
        documents.append(doc)
        persistAndReindex(doc, fastSync: true)
        return doc
    }

    /// Moves a task block from one hidden day doc to another, leaving a CRDT tombstone in the old day doc
    /// so offline sync cleanly propagates cross-day reschedules without duplicating tasks.
    /// When `preserveTimestamp` is true (used by automatic overdue rollover), the block's original `updatedAt`
    /// is preserved so an offline device's automatic rollover NEVER overrides a real completion on another device.
    private func moveTaskBlock(
        blockId: String,
        fromDocId: String,
        toDay targetDay: Date,
        newSortOrder: Double? = nil,
        preserveTimestamp: Bool = false
    ) {
        guard !isPrivateID(fromDocId) else { return }
        guard let sourceIdx = documentIndex(for: fromDocId),
              let blockIdx = documents[sourceIdx].blocks.firstIndex(where: { $0.id == blockId }) else {
            return
        }
        let normalizedDay = Calendar.current.startOfDay(for: targetDay)
        let targetDoc = ensureTaskDayDocument(for: normalizedDay)
        guard targetDoc.id != fromDocId,
              let targetIdx = documentIndex(for: targetDoc.id) else {
            return
        }
        let now = Date()
        var moved = documents[sourceIdx].blocks[blockIdx]
        let effectiveStamp = preserveTimestamp ? moved.updatedAt : max(now, moved.updatedAt.addingTimeInterval(0.005))
        moved.documentId = targetDoc.id
        moved.deletedAt = nil
        if let newSortOrder { moved.sortOrder = newSortOrder }
        moved.updatedAt = effectiveStamp
        var meta = moved.task ?? TaskMetadata(state: .pending, isInbox: true)
        meta.scheduleDate = normalizedDay
        moved.task = meta

        // Tombstone in ALL other documents (not just sourceIdx) so a task never duplicates across days.
        // Always strip heavy media/notes from tombstones so rollovers never bloat past-day documents.
        for docIdx in documents.indices where documents[docIdx].id != targetDoc.id {
            var touched = false
            for bIdx in documents[docIdx].blocks.indices where documents[docIdx].blocks[bIdx].id == blockId && documents[docIdx].blocks[bIdx].deletedAt == nil {
                documents[docIdx].blocks[bIdx].stripPayloadForTombstone(deletedAt: effectiveStamp)
                touched = true
            }
            if touched {
                documents[docIdx].updatedAt = max(now, documents[docIdx].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[docIdx], fastSync: true)
            }
        }

        if let existingTargetIdx = documents[targetIdx].blocks.firstIndex(where: { $0.id == moved.id }) {
            let existing = documents[targetIdx].blocks[existingTargetIdx]
            // Never let a preserved-timestamp rollover overwrite a newer/completed state in the target day doc.
            if !preserveTimestamp || effectiveStamp > existing.updatedAt {
                documents[targetIdx].blocks[existingTargetIdx] = moved
            }
        } else {
            documents[targetIdx].blocks.append(moved)
        }
        documents[targetIdx].blocks.sort(by: Block.canonicalTaskOrderComparator)
        documents[targetIdx].updatedAt = max(now, documents[targetIdx].updatedAt.addingTimeInterval(0.005))

        persistAndReindex(documents[sourceIdx], fastSync: true)
        persistAndReindex(documents[targetIdx], fastSync: true)
    }

    /// Automatically carries over uncompleted (`.pending`) tasks scheduled on past days into Today.
    /// Completed and canceled tasks remain on their original days.
    public func rolloverOverduePendingTasksToToday(now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let todayDocId = Self.taskDayDocumentId(for: today)

        var moves: [(docId: String, blockId: String, isHiddenDoc: Bool)] = []
        for doc in documents where !doc.isTrashed {
            for blk in doc.blocks where blk.isTask {
                guard (blk.task?.state ?? .pending) == .pending,
                      let sched = blk.task?.scheduleDate,
                      cal.startOfDay(for: sched) < today else {
                    continue
                }
                moves.append((doc.id, blk.id, doc.isHiddenTaskDocument))
            }
        }
        guard !moves.isEmpty else { return }

        for entry in moves {
            if entry.isHiddenDoc {
                if entry.docId != todayDocId {
                    moveTaskBlock(blockId: entry.blockId, fromDocId: entry.docId, toDay: today, preserveTimestamp: true)
                } else if let idx = documentIndex(for: entry.docId),
                          let bIdx = documents[idx].blocks.firstIndex(where: { $0.id == entry.blockId }) {
                    documents[idx].blocks[bIdx].task?.scheduleDate = today
                    documents[idx].updatedAt = max(now, documents[idx].updatedAt.addingTimeInterval(0.005))
                    persistAndReindex(documents[idx], fastSync: true)
                }
            } else if let idx = documentIndex(for: entry.docId),
                      let bIdx = documents[idx].blocks.firstIndex(where: { $0.id == entry.blockId }) {
                documents[idx].blocks[bIdx].task?.scheduleDate = today
                documents[idx].updatedAt = max(now, documents[idx].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[idx], fastSync: true)
            }
        }
    }

    /// Post-merge task reconciliation across day documents:
    /// 1. If the same task `block.id` exists live in multiple hidden day docs (e.g. completed on Device A
    ///    while rolled over offline on Device B), keeps ONLY the single winner (newest `updatedAt`, tie-breaking
    ///    toward `.completed`/`.canceled` over `.pending`) and tombstones stale copies in other day docs.
    /// 2. If two distinct pending repeating tasks in the same day doc represent the same `(content, frequency)`
    ///    occurrence (e.g. legacy random-UUID double-spawns), keeps one canonical copy and tombstones duplicates.
    public func reconcileCrossDayTasks(now: Date = Date()) {
        // Pass 1: Same block ID live across multiple hidden task documents
        var occurrencesByBlockId: [String: [(docIdx: Int, blockIdx: Int, block: Block)]] = [:]
        for docIdx in documents.indices where !documents[docIdx].isTrashed && documents[docIdx].isHiddenTaskDocument {
            for bIdx in documents[docIdx].blocks.indices {
                let blk = documents[docIdx].blocks[bIdx]
                guard blk.isTask else { continue }
                occurrencesByBlockId[blk.id, default: []].append((docIdx, bIdx, blk))
            }
        }

        var touchedDocIndices: Set<Int> = []
        for (_, entries) in occurrencesByBlockId where entries.count > 1 {
            let winner = entries.max { a, b in
                let delta = a.block.updatedAt.timeIntervalSince(b.block.updatedAt)
                if abs(delta) > 0.002 {
                    return delta < 0
                }
                let aState = a.block.task?.state.rawValue ?? 0
                let bState = b.block.task?.state.rawValue ?? 0
                if aState != bState {
                    return aState < bState
                }
                return documents[a.docIdx].id < documents[b.docIdx].id
            }
            guard let winner else { continue }
            let stamp = max(now, winner.block.updatedAt.addingTimeInterval(0.005))
            for entry in entries where !(entry.docIdx == winner.docIdx && entry.blockIdx == winner.blockIdx) {
                documents[entry.docIdx].blocks[entry.blockIdx].stripPayloadForTombstone(deletedAt: stamp)
                touchedDocIndices.insert(entry.docIdx)
            }
        }

        // Pass 2: Duplicate pending repeating or externalId occurrences in the SAME hidden day document
        for docIdx in documents.indices where !documents[docIdx].isTrashed && documents[docIdx].isHiddenTaskDocument {
            var groups: [String: [Int]] = [:]
            for bIdx in documents[docIdx].blocks.indices {
                let blk = documents[docIdx].blocks[bIdx]
                guard blk.isTask,
                      let task = blk.task,
                      task.state == .pending else { continue }
                if let extId = task.externalId?.trimmingCharacters(in: .whitespacesAndNewlines), !extId.isEmpty {
                    groups["ext|\(extId)", default: []].append(bIdx)
                    continue
                }
                guard let freq = task.repeatRule?.frequency else { continue }
                let norm = blk.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !norm.isEmpty else { continue }
                let key = "\(norm)|\(freq.rawValue)"
                groups[key, default: []].append(bIdx)
            }
            for (_, indices) in groups where indices.count > 1 {
                let keeperIdx = indices.max { a, b in
                    let ba = documents[docIdx].blocks[a]
                    let bb = documents[docIdx].blocks[b]
                    let aDet = ba.id.hasPrefix("repeat-")
                    let bDet = bb.id.hasPrefix("repeat-")
                    if aDet != bDet { return !aDet && bDet }
                    let delta = ba.updatedAt.timeIntervalSince(bb.updatedAt)
                    if abs(delta) > 0.002 { return delta < 0 }
                    return ba.id < bb.id
                } ?? indices[0]
                for idx in indices where idx != keeperIdx {
                    let stamp = max(now, documents[docIdx].blocks[idx].updatedAt.addingTimeInterval(0.005))
                    documents[docIdx].blocks[idx].stripPayloadForTombstone(deletedAt: stamp)
                    touchedDocIndices.insert(docIdx)
                }
            }
        }

        for docIdx in touchedDocIndices {
            documents[docIdx].updatedAt = max(now, documents[docIdx].updatedAt.addingTimeInterval(0.005))
            persistAndReindex(documents[docIdx], fastSync: true)
        }
    }

    public static func deterministicRecurringBlockId(content: String, frequency: RepeatFrequency, targetDocId: String) -> String {
        let norm = content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let seed = "repeat|\(norm)|\(frequency.rawValue)|\(targetDocId)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return "repeat-\(hex)"
    }

    public func allTasks() -> [ResolvedTaskItem] {
        let docs = self.documents
        let ver = _documentsVersion
        if let cached = _cachedAllTasks, cached.version == ver {
            return cached.value
        }
        var activeDocIds: Set<String>? = _cachedDocTasks.count > docs.count + 16 ? Set(minimumCapacity: docs.count) : nil
        var nonEmptyLists: [[ResolvedTaskItem]] = []
        var totalCount = 0
        for doc in docs where !doc.isTrashed && !doc.isLocked {
            activeDocIds?.insert(doc.id)
            let isHidden = doc.isHiddenTaskDocument
            let isClass = doc.isClassDocument
            let docTasks: [ResolvedTaskItem]
            if let entry = _cachedDocTasks[doc.id],
               entry.revision === doc.countRevision,
               entry.isHiddenTaskDoc == isHidden,
               entry.isClassDoc == isClass {
                docTasks = entry.tasks
            } else {
                var collected: [ResolvedTaskItem] = []
                let title = doc.displayTitle
                let docId = doc.id
                func collect(_ blocks: [Block]) {
                    for idx in blocks.indices {
                        if blocks[idx].isTask {
                            let b = blocks[idx]
                            collected.append(ResolvedTaskItem(
                                block: b,
                                documentId: docId,
                                documentTitle: title,
                                isInbox: b.task?.isInbox ?? isHidden
                            ))
                        }
                        if !blocks[idx].subblocks.isEmpty {
                            collect(blocks[idx].subblocks)
                        }
                    }
                }
                collect(doc.blocks)
                _cachedDocTasks[docId] = (doc.countRevision, isHidden, isClass, collected)
                docTasks = collected
            }
            if !docTasks.isEmpty {
                nonEmptyLists.append(docTasks)
                totalCount += docTasks.count
            }
        }
        if let activeDocIds {
            _cachedDocTasks = _cachedDocTasks.filter { activeDocIds.contains($0.key) }
        }
        guard totalCount > 0 else {
            _cachedAllTasks = (ver, [])
            return []
        }
        var items: [ResolvedTaskItem] = []
        items.reserveCapacity(totalCount)
        var idToIndex: [String: Int] = [:]
        idToIndex.reserveCapacity(totalCount)
        for list in nonEmptyLists {
            for idx in list.indices {
                let id = list[idx].block.id
                if let existingIdx = idToIndex[id] {
                    if list[idx].block.updatedAt > items[existingIdx].block.updatedAt {
                        items[existingIdx] = list[idx]
                    }
                } else {
                    idToIndex[id] = items.count
                    items.append(list[idx])
                }
            }
        }
        // Canonical total order guarantees identical task ordering across macOS and iOS.
        // Sort lightweight keys instead of swapping full ResolvedTaskItem/Block structs.
        var sortKeys: [(order: Double, id: String, index: Int)] = []
        sortKeys.reserveCapacity(items.count)
        for idx in items.indices {
            sortKeys.append((items[idx].block.effectiveSortOrder, items[idx].block.id, idx))
        }
        sortKeys.sort { a, b in
            if abs(a.order - b.order) > 1e-9 {
                return a.order < b.order
            }
            return a.id < b.id
        }
        var computed: [ResolvedTaskItem] = []
        computed.reserveCapacity(sortKeys.count)
        for key in sortKeys {
            computed.append(items[key.index])
        }
        _cachedAllTasks = (ver, computed)
        return computed
    }

    public func setTaskState(docId: String, blockId: String, state: TaskCompletionState) {
        var previousState: TaskCompletionState = .pending
        var hasRepeatRule = false

        updateBlock(in: docId, blockId: blockId) { block in
            previousState = block.task?.state ?? .pending
            if block.task == nil {
                block.task = TaskMetadata(state: .pending)
            }
            block.listStyle = .todo
            block.task?.applyStateTransition(to: state)
            hasRepeatRule = block.task?.repeatRule != nil
        }
        if previousState != .completed && state == .completed && hasRepeatRule {
            spawnNextRecurringOccurrenceIfNeeded(docId: docId, blockId: blockId)
        }
        scheduleDebouncedCloudSync(delayOverride: 0.05)
    }

    public func setTaskPinned(docId: String, blockId: String, isPinned: Bool) {
        updateBlock(in: docId, blockId: blockId) { block in
            if block.task == nil {
                block.task = TaskMetadata(state: .pending)
            }
            block.listStyle = .todo
            block.task?.isPinned = isPinned
            if !isPinned {
                // Respect explicit unpin on tasks that were auto-pinned by approaching deadline.
                block.task?.autoPinWithinDays = nil
            }
        }
        scheduleDebouncedCloudSync(delayOverride: 0.05)
    }

    /// Spawns the next pending occurrence for a completed recurring task onto the target day document
    /// (for Inbox/Calendar tasks) or inside the same document (for document-embedded tasks), deduplicating
    /// so unchecking & rechecking the same task never creates duplicates.
    public func spawnNextRecurringOccurrenceIfNeeded(docId: String, blockId: String, now: Date = Date()) {
        guard let sourceDoc = document(for: docId),
              let sourceBlock = sourceDoc.blocks.first(where: { $0.id == blockId }),
              let task = sourceBlock.task,
              task.state == .completed,
              var rule = task.repeatRule else {
            return
        }

        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let schedStart = cal.startOfDay(for: task.scheduleDate ?? todayStart)
        if rule.startDate == nil {
            rule.startDate = schedStart
        }
        let anchorDay = max(todayStart, schedStart)
        let nextDay = rule.nextOccurrenceDate(after: anchorDay, calendar: cal)

        // Persistent/deadline-bound repeating tasks stop spawning once past their inclusive endDate.
        guard !rule.isPastEndDate(nextDay, calendar: cal) else {
            return
        }

        let shiftTimeDelta: (Date?) -> Date? = { original in
            guard let original else { return nil }
            let comps = cal.dateComponents([.hour, .minute, .second], from: original)
            return cal.date(bySettingHour: comps.hour ?? 9, minute: comps.minute ?? 0, second: comps.second ?? 0, of: nextDay) ?? nextDay
        }
        let nextDeadline: Date? = {
            guard let deadline = task.deadlineDate else { return nil }
            // When repeating toward a fixed endDate (e.g. Teams assignment due date), preserve the exact deadline.
            if rule.endDate != nil {
                return deadline
            }
            let dayOffset = cal.dateComponents([.day], from: schedStart, to: cal.startOfDay(for: deadline)).day ?? 0
            return cal.date(byAdding: .day, value: max(0, dayOffset), to: nextDay) ?? nextDay
        }()

        let targetDocId: String
        if !isPrivateID(docId) && (sourceDoc.isHiddenTaskDocument || task.isInbox) {
            targetDocId = ensureTaskDayDocument(for: nextDay).id
        } else {
            targetDocId = sourceDoc.id
        }
        guard let targetIdx = documentIndex(for: targetDocId) else { return }

        // Deduplicate: skip if an active pending copy of the same repeating task already exists on `nextDay`.
        let alreadyScheduled = documents[targetIdx].blocks.contains { candidate in
            guard candidate.deletedAt == nil,
                  candidate.id != sourceBlock.id,
                  let cTask = candidate.task,
                  cTask.state == .pending else {
                return false
            }
            if let srcExt = task.externalId, !srcExt.isEmpty, cTask.externalId == srcExt {
                return true
            }
            guard cTask.repeatRule?.frequency == rule.frequency,
                  candidate.content.trimmingCharacters(in: .whitespacesAndNewlines) == sourceBlock.content.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            if let cSched = cTask.scheduleDate {
                return cal.isDate(cSched, inSameDayAs: nextDay)
            }
            return false
        }
        guard !alreadyScheduled else { return }

        let nextMeta = TaskMetadata(
            state: .pending,
            scheduleDate: nextDay,
            deadlineDate: nextDeadline,
            reminderDate: shiftTimeDelta(task.reminderDate),
            repeatRule: rule,
            checkedDate: nil,
            notes: task.notes,
            isInbox: task.isInbox || sourceDoc.isHiddenTaskDocument,
            attachedImagesBase64: task.attachedImagesBase64,
            isPinned: task.isPinned,
            autoPinWithinDays: task.autoPinWithinDays,
            source: task.source,
            externalId: task.externalId,
            externalURL: task.externalURL,
            courseName: task.courseName
        )

        let maxExistingOrder = documents[targetIdx].blocks
            .filter(\.isTaskOrTombstone)
            .map(\.effectiveSortOrder)
            .max()
        let nextSortOrder = max(now.timeIntervalSince1970, (maxExistingOrder ?? (now.timeIntervalSince1970 - 1.0)) + 1.0)

        let nextBlockId: String = (sourceDoc.isHiddenTaskDocument || task.isInbox)
            ? Self.deterministicRecurringBlockId(content: sourceBlock.content, frequency: rule.frequency, targetDocId: targetDocId)
            : UUID().uuidString

        let nextBlock = Block(
            id: nextBlockId,
            documentId: targetDocId,
            content: sourceBlock.content,
            runs: sourceBlock.runs,
            listStyle: .todo,
            indentLevel: sourceBlock.indentLevel,
            task: nextMeta,
            updatedAt: now,
            sortOrder: nextSortOrder
        )

        mutateBlocks(in: targetDocId) { blocks in
            if sourceDoc.id == targetDocId, let srcPos = blocks.firstIndex(where: { $0.id == sourceBlock.id }) {
                blocks.insert(nextBlock, at: min(srcPos + 1, blocks.count))
            } else if let existingIdx = blocks.firstIndex(where: { $0.id == nextBlockId }) {
                // If an earlier tombstone with the deterministic ID existed, revive cleanly with newer timestamp
                var revived = nextBlock
                revived.updatedAt = max(now, blocks[existingIdx].updatedAt.addingTimeInterval(0.005))
                blocks[existingIdx] = revived
                blocks.sort(by: Block.canonicalTaskOrderComparator)
            } else {
                blocks.append(nextBlock)
                blocks.sort(by: Block.canonicalTaskOrderComparator)
            }
        }
    }

    @discardableResult
    public func addInboxTask(
        title: String,
        scheduleDate: Date? = nil,
        deadlineDate: Date? = nil,
        repeatRule: RepeatRule? = nil,
        notes: String = "",
        attachedImagesBase64: [String] = [],
        isPinned: Bool = false,
        autoPinWithinDays: Int? = nil,
        source: TaskSource? = nil,
        externalId: String? = nil,
        externalURL: String? = nil,
        courseName: String? = nil
    ) -> ResolvedTaskItem {
        let targetDay = Calendar.current.startOfDay(for: scheduleDate ?? Date())
        let dayDoc = ensureTaskDayDocument(for: targetDay)
        let now = Date()
        let maxExistingOrder = dayDoc.blocks.filter(\.isTaskOrTombstone).map(\.effectiveSortOrder).max()
        let nextSortOrder = max(now.timeIntervalSince1970, (maxExistingOrder ?? (now.timeIntervalSince1970 - 1.0)) + 1.0)
        let block = Block(
            documentId: dayDoc.id,
            content: title,
            listStyle: .todo,
            task: TaskMetadata(
                state: .pending,
                scheduleDate: targetDay,
                deadlineDate: deadlineDate,
                repeatRule: repeatRule,
                notes: notes,
                isInbox: true,
                attachedImagesBase64: attachedImagesBase64,
                isPinned: isPinned,
                autoPinWithinDays: autoPinWithinDays,
                source: source,
                externalId: externalId,
                externalURL: externalURL,
                courseName: courseName
            ),
            updatedAt: now,
            sortOrder: nextSortOrder
        )
        mutateBlocks(in: dayDoc.id) { blocks in
            blocks.append(block)
            blocks.sort(by: Block.canonicalTaskOrderComparator)
        }
        scheduleDebouncedCloudSync(delayOverride: 0.05)
        onTaskMutatedForLiveSync?(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "New task" : title)
        let item = ResolvedTaskItem(block: block, documentId: dayDoc.id, documentTitle: dayDoc.displayTitle, isInbox: true)
        if focusBehavior.isEnabled, !dayDoc.isLocked, let candidate = NudgeCandidateTask(from: item, in: dayDoc) {
            Task { await self.estimateAndCacheDuration(for: candidate) }
        }
        return item
    }

    // MARK: - Folders, Connections, Settings

    @discardableResult
    public func createFolder(name: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let created = Folder(spaceId: space.id, name: trimmed, sortOrder: folders.count)
        folders.append(created)
        schedulePersistence()
        syncFoldersToBackendInBackground()
        return created
    }

    public func renameFolder(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[idx].name = trimmed
        schedulePersistence()
        syncFoldersToBackendInBackground()
    }

    public func deleteFolder(id: String) {
        folders.removeAll(where: { $0.id == id })
        for idx in documents.indices where documents[idx].folderId == id {
            documents[idx].folderId = nil
        }
        if case .folder(let currentId) = currentDestination, currentId == id {
            navigate(to: .allDocs)
        }
        schedulePersistence()
        syncFoldersToBackendInBackground()
    }

    public func reorderFolder(sourceId: String, targetId: String) {
        guard sourceId != targetId else { return }
        var ordered = folders.sorted(by: { $0.sortOrder < $1.sortOrder })
        guard let fromIdx = ordered.firstIndex(where: { $0.id == sourceId }),
              let toIdx = ordered.firstIndex(where: { $0.id == targetId }) else { return }
        let moved = ordered.remove(at: fromIdx)
        ordered.insert(moved, at: toIdx)
        for i in ordered.indices { ordered[i].sortOrder = i }
        folders = ordered
        schedulePersistence()
        syncFoldersToBackendInBackground()
    }

    private func syncFoldersToBackendInBackground() {
        guard authSession != nil else { return }
        let snapshot = folders
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = try? await self.withAuthorizedSession { sess in
                try await self.backendClient.putFolders(serverURL: sess.serverURL, accessToken: sess.accessToken, folders: snapshot)
            }
        }
    }

    public func reorderStarredDocument(sourceId: String, targetId: String) {
        guard sourceId != targetId,
              let fromIdx = documentIndex(for: sourceId),
              let toIdx = documentIndex(for: targetId) else { return }
        let moved = documents.remove(at: fromIdx)
        documents.insert(moved, at: toIdx)
        schedulePersistence()
    }

    public func unpinTag(id: String) {
        guard let idx = tags.firstIndex(where: { $0.id == id }) else { return }
        tags[idx].isPinned = false
        schedulePersistence()
    }

    public func reorderTag(sourceId: String, targetId: String) {
        guard sourceId != targetId,
              let fromIdx = tags.firstIndex(where: { $0.id == sourceId }),
              let toIdx = tags.firstIndex(where: { $0.id == targetId }) else { return }
        let moved = tags.remove(at: fromIdx)
        tags.insert(moved, at: toIdx)
        schedulePersistence()
    }

    /// Hover is advisory and never writes. Commit revalidates against the latest synced state.
    public func canReorderOrRescheduleTask(sourceBlockId: String, targetBlockId: String?, targetDay: Date) -> Bool {
        taskDropPlan(sourceBlockId: sourceBlockId, targetBlockId: targetBlockId, targetDay: targetDay) != nil
    }

    private struct CalendarTaskDropPlan {
        let source: ResolvedTaskItem
        let docIndex: Int
        let day: Date
        let rank: Double
        let repairs: [(item: ResolvedTaskItem, rank: Double)]
    }

    private func taskDropPlan(sourceBlockId: String, targetBlockId: String?, targetDay: Date)
        -> CalendarTaskDropPlan? {
        guard !sourceBlockId.isEmpty, sourceBlockId != targetBlockId else { return nil }

        let cal = Calendar.current
        let normalizedDay = cal.startOfDay(for: targetDay)
        let today = cal.startOfDay(for: Date())
        let tasks = allTasks()
        guard let source = tasks.first(where: { $0.block.id == sourceBlockId }),
              let sourceDocIdx = documentIndex(for: source.documentId) else { return nil }
        // Work in the same visible partition as the day lists. Hidden completed or pinned
        // rows between two pending tasks must not turn a visually unchanged drop into a save.
        let pinned = source.block.task?.isEffectivelyPinned(on: normalizedDay) ?? false
        let pending = (source.block.task?.state ?? .pending) == .pending
        let peers = tasks.filter { item in
            let isPending = (item.block.task?.state ?? .pending) == .pending
            guard isPending == pending, (item.block.task?.isEffectivelyPinned(on: normalizedDay) ?? false) == pinned
            else { return false }
            let scheduled = item.block.task?.scheduleDate.map { cal.startOfDay(for: $0) } ?? today
            let displayedDay = isPending ? max(scheduled, today) : scheduled
            return displayedDay == normalizedDay
        }
        let sourceIndex = peers.firstIndex { $0.block.id == sourceBlockId }
        let dayPeers = peers.filter { $0.block.id != sourceBlockId }
        let insertion: Int
        if let targetBlockId {
            // Never turn a deleted target, or a drop into another group, into an append.
            guard let index = dayPeers.firstIndex(where: { $0.block.id == targetBlockId }) else { return nil }
            insertion = index
        } else {
            insertion = dayPeers.endIndex
        }
        guard sourceIndex != insertion else { return nil }

        let rank: Double
        var repairs: [(item: ResolvedTaskItem, rank: Double)] = []
        if insertion == dayPeers.endIndex {
            rank = dayPeers.last.map { $0.block.effectiveSortOrder + 1024 } ?? Date().timeIntervalSince1970
        } else if insertion == 0 {
            rank = dayPeers[0].block.effectiveSortOrder - 1024
        } else {
            let left = dayPeers[insertion - 1].block.effectiveSortOrder
            // Equal ranks from offline clients or exhausted fractional precision need space.
            // Spread only the smallest run to the right, keeping all IDs and visual order.
            // Match the canonical order comparator's tolerance, not merely Double equality.
            var end = insertion
            var step: Double = 1024
            while end < dayPeers.count {
                let right = dayPeers[end].block.effectiveSortOrder
                step = (right - left) / Double(end - insertion + 2)
                let lastMoved = left + step * Double(end - insertion + 1)
                if step.isFinite, left + step - left > 1e-9, right - lastMoved > 1e-9 { break }
                end += 1
            }
            if end == dayPeers.count { step = max(1024, left.ulp * 4) }
            rank = left + step
            for i in insertion..<end {
                let newRank = left + step * Double(i - insertion + 2)
                guard newRank.isFinite else { return nil }
                repairs.append((dayPeers[i], newRank))
            }
        }
        guard rank.isFinite else { return nil }
        return CalendarTaskDropPlan(source: source, docIndex: sourceDocIdx, day: normalizedDay, rank: rank, repairs: repairs)

    }

    /// True only when a drop changed the order or the day. UI feedback follows this result.
    /// A missing/deleted row is not the same operation as dropping at the end of a day.
    @discardableResult
    public func reorderOrRescheduleTask(sourceBlockId: String, targetBlockId: String?, targetDay: Date) -> Bool {
        guard let plan = taskDropPlan(sourceBlockId: sourceBlockId, targetBlockId: targetBlockId, targetDay: targetDay)
        else { return false }
        let (source, sourceDocIdx, normalizedDay, newSortOrder) = (plan.source, plan.docIndex, plan.day, plan.rank)
        let sourceIndex = documents[sourceDocIdx].blocks.firstIndex { $0.id == sourceBlockId && $0.isTask }
        if sourceIndex == nil && documents[sourceDocIdx].isHiddenTaskDocument { return false }
        if !plan.repairs.isEmpty {
            // Stage every touched block before publishing any change. One save per repaired document,
            // no completion/reschedule feedback for the stationary neighbours.
            var repairsByDoc: [Int: [Block]] = [:]
            for repair in plan.repairs {
                guard let index = documentIndex(for: repair.item.documentId) else { return false }
                var blocks = repairsByDoc.removeValue(forKey: index) ?? documents[index].blocks
                guard Self.mutateBlockRecursive(in: &blocks, id: repair.item.block.id, { $0.sortOrder = repair.rank })
                else { return false }
                repairsByDoc[index] = blocks
            }
            for (index, blocks) in repairsByDoc {
                documents[index].blocks = blocks
                documents[index].updatedAt = max(Date(), documents[index].updatedAt.addingTimeInterval(0.005))
                persistAndReindex(documents[index], fastSync: true)
            }
        }

        guard let sourceBlockIdx = sourceIndex else {
            // Inline nested document tasks keep their hierarchy; only their calendar rank/day changes.
            guard !documents[sourceDocIdx].isHiddenTaskDocument else { return false }
            updateBlock(in: source.documentId, blockId: sourceBlockId) { block in
                var metadata = block.task ?? TaskMetadata(isInbox: false)
                metadata.scheduleDate = normalizedDay
                block.task = metadata
                block.sortOrder = newSortOrder
            }
            return true
        }

        let now = Date()
        let sourceDoc = documents[sourceDocIdx]
        if sourceDoc.isHiddenTaskDocument {
            let targetDocId = Self.taskDayDocumentId(for: normalizedDay)
            if targetDocId != sourceDoc.id {
                let title = sourceDoc.blocks[sourceBlockIdx].content
                moveTaskBlock(blockId: sourceBlockId, fromDocId: sourceDoc.id, toDay: normalizedDay, newSortOrder: newSortOrder)
                onTaskMutatedForLiveSync?(title.isEmpty ? "Task rescheduled" : title)
                return true
            }
        }

        var block = documents[sourceDocIdx].blocks[sourceBlockIdx]
        var meta = block.task ?? TaskMetadata(state: .pending, isInbox: sourceDoc.isHiddenTaskDocument)
        meta.scheduleDate = normalizedDay
        block.task = meta
        block.sortOrder = newSortOrder
        block.updatedAt = max(now, block.updatedAt.addingTimeInterval(0.005))
        documents[sourceDocIdx].blocks[sourceBlockIdx] = block

        if documents[sourceDocIdx].isHiddenTaskDocument {
            documents[sourceDocIdx].blocks.sort(by: Block.canonicalTaskOrderComparator)
        } else if let targetBlockId, sourceBlockId != targetBlockId,
                  let targetBlockIdx = documents[sourceDocIdx].blocks.firstIndex(where: { $0.id == targetBlockId }) {
            let moved = documents[sourceDocIdx].blocks.remove(at: sourceBlockIdx)
            let destination = targetBlockIdx - (sourceBlockIdx < targetBlockIdx ? 1 : 0)
            documents[sourceDocIdx].blocks.insert(moved, at: destination)
        }

        documents[sourceDocIdx].updatedAt = max(now, block.updatedAt)
        persistAndReindex(documents[sourceDocIdx], fastSync: true)
        if documentAllowsPreview(sourceDoc.id) { onTaskMutatedForLiveSync?(block.content.isEmpty ? "Task rescheduled" : block.content) }
        return true
    }

    public func toggleSidebarSection(_ type: SidebarSectionType) {
        if let idx = sidebarSections.firstIndex(where: { $0.type == type }) {
            sidebarSections[idx].isCollapsed.toggle()
            schedulePersistence()
        }
    }

    public func makeDraftConnection(kind: ConnectionKind, name: String? = nil) -> ConnectionItem {
        let defaultName = kind == .mcp ? "Rowe MCP" : "Rowe Workspace API"
        let base = serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return ConnectionItem(
            kind: kind,
            name: name ?? defaultName,
            endpointURL: kind == .mcp ? "\(base)/mcp/c/pending" : "\(base)/api/v1/ext/c/pending",
            documentScope: kind == .mcp ? .allDocuments : .dailyNotesAndTasks,
            selectedFolderIds: [],
            permission: .readAndWrite,
            accessMode: kind == .mcp ? .oauthSignIn : .tokenRequired,
            tokenPrefix: nil,
            hasSecret: false,
            isSyncedWithServer: false
        )
    }

    public func saveConnection(_ item: ConnectionItem) {
        let existedSynced = connections.first(where: { $0.id == item.id })?.isSyncedWithServer ?? item.isSyncedWithServer
        var localCopy = item
        localCopy.endpointURL = resolvedPreviewEndpoint(for: localCopy)
        if let idx = connections.firstIndex(where: { $0.id == localCopy.id }) {
            connections[idx] = localCopy
        } else {
            connections.append(localCopy)
        }
        connectionOperationError = nil
        schedulePersistence()
        guard authSession != nil else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.pushConnectionToBackend(localCopy, isCreate: !existedSynced, rotateSecret: false)
        }
    }

    public func addConnection(kind: ConnectionKind, name: String? = nil) -> ConnectionItem {
        let item = makeDraftConnection(kind: kind, name: name)
        saveConnection(item)
        return item
    }

    public func updateConnection(_ updated: ConnectionItem) {
        saveConnection(updated)
    }

    public func rotateConnectionSecret(id: String) async {
        guard let existing = connections.first(where: { $0.id == id }) else { return }
        connectionOperationError = nil
        _ = await pushConnectionToBackend(existing, isCreate: !existing.isSyncedWithServer, rotateSecret: true)
    }

    public func deleteConnection(id: String) {
        connections.removeAll(where: { $0.id == id })
        lastIssuedConnectionSecrets.removeValue(forKey: id)
        lastConnectionSecretRevision &+= 1
        connectionOperationError = nil
        schedulePersistence()
        guard authSession != nil else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.withAuthorizedSession { sess in
                try await self.backendClient.deleteConnection(serverURL: sess.serverURL, accessToken: sess.accessToken, id: id)
            }
        }
    }

    private func resolvedPreviewEndpoint(for item: ConnectionItem) -> String {
        if item.isSyncedWithServer && !item.endpointURL.isEmpty && !item.endpointURL.hasSuffix("/pending") {
            return item.endpointURL
        }
        let base = (authSession?.serverURL ?? serverURL).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if item.accessMode == .publicAccess && !item.endpointURL.contains("/mcp/c/") && !item.endpointURL.contains("/api/v1/ext/c/") {
            return item.kind == .mcp ? "\(base)/mcp/c/pending" : "\(base)/api/v1/ext/c/pending"
        }
        if item.isSyncedWithServer {
            return item.endpointURL
        }
        return item.kind == .mcp ? "\(base)/mcp/c/pending" : "\(base)/api/v1/ext/c/pending"
    }

    @discardableResult
    public func pushConnectionToBackend(_ item: ConnectionItem, isCreate: Bool, rotateSecret: Bool) async -> ConnectionItem? {
        guard authSession != nil else { return nil }
        do {
            if item.documentScope == .selectedFolders && !folders.isEmpty {
                let localFolders = folders
                _ = try? await withAuthorizedSession { sess in
                    try await self.backendClient.putFolders(serverURL: sess.serverURL, accessToken: sess.accessToken, folders: localFolders)
                }
            }
            let result: (connection: ConnectionItem, secretToken: String?) = try await withAuthorizedSession { sess in
                if isCreate {
                    return try await self.backendClient.createConnection(serverURL: sess.serverURL, accessToken: sess.accessToken, item: item)
                } else {
                    return try await self.backendClient.updateConnection(serverURL: sess.serverURL, accessToken: sess.accessToken, item: item, rotateSecret: rotateSecret)
                }
            }
            if let idx = connections.firstIndex(where: { $0.id == result.connection.id }) {
                connections[idx] = result.connection
            } else {
                connections.append(result.connection)
            }
            if let secret = result.secretToken, !secret.isEmpty {
                lastIssuedConnectionSecrets[result.connection.id] = secret
                lastConnectionSecretRevision &+= 1
            } else if result.connection.accessMode == .publicAccess {
                if lastIssuedConnectionSecrets.removeValue(forKey: result.connection.id) != nil {
                    lastConnectionSecretRevision &+= 1
                }
            }
            connectionOperationError = nil
            schedulePersistence()
            return result.connection
        } catch {
            connectionOperationError = error.localizedDescription
            return nil
        }
    }

    public func syncConnectionsAndFoldersFromBackend() async {
        guard authSession != nil else { return }
        do {
            // 1. Reconcile folders so Selected Folders scopes share the same IDs across devices.
            let remoteFolders = try await withAuthorizedSession { sess in
                try await self.backendClient.listFolders(serverURL: sess.serverURL, accessToken: sess.accessToken)
            }
            if remoteFolders.isEmpty && !folders.isEmpty {
                let snapshot = folders
                _ = try? await withAuthorizedSession { sess in
                    try await self.backendClient.putFolders(serverURL: sess.serverURL, accessToken: sess.accessToken, folders: snapshot)
                }
            } else if !remoteFolders.isEmpty {
                let defaultSpaceId = space.id
                var changedFolders = false
                let existingIds = Set(folders.map(\.id))
                let remoteIds = Set(remoteFolders.map(\.id))
                for rf in remoteFolders where !existingIds.contains(rf.id) {
                    folders.append(Folder(
                        id: rf.id,
                        spaceId: defaultSpaceId,
                        name: rf.name,
                        iconName: rf.iconName.isEmpty ? "folder" : rf.iconName,
                        parentId: nil,
                        sortOrder: Int(rf.sortOrder)
                    ))
                    changedFolders = true
                }
                let unsyncedLocalFolders = folders.filter { !remoteIds.contains($0.id) }
                if !unsyncedLocalFolders.isEmpty {
                    let snapshot = folders
                    _ = try? await withAuthorizedSession { sess in
                        try await self.backendClient.putFolders(serverURL: sess.serverURL, accessToken: sess.accessToken, folders: snapshot)
                    }
                }
                if changedFolders {
                    schedulePersistence()
                }
            }

            // 2. Push any locally created offline connections first, then adopt server list.
            let pendingLocal = connections.filter { !$0.isSyncedWithServer }
            for local in pendingLocal {
                _ = await pushConnectionToBackend(local, isCreate: true, rotateSecret: false)
            }
            let remoteConnections = try await withAuthorizedSession { sess in
                try await self.backendClient.listConnections(serverURL: sess.serverURL, accessToken: sess.accessToken)
            }
            let remoteIdSet = Set(remoteConnections.map(\.id))
            let stillPending = connections.filter { !$0.isSyncedWithServer && !remoteIdSet.contains($0.id) }
            let merged = remoteConnections + stillPending
            if merged != connections {
                connections = merged
                schedulePersistence()
            }
            connectionOperationError = nil
        } catch {
            connectionOperationError = error.localizedDescription
        }
    }

    public func removeSharedDocument(id: String) {
        sharedDocuments.removeAll(where: { $0.id == id })
        schedulePersistence()
    }

    private struct SyncedPreferencesPayload: Codable {
        var accentColor: AccentColorChoice
        var iconPack: IconPackChoice?
        var useLiquidGlassHabitCards: Bool?
    }

    private func upsertPreferencesDocument(fastSync: Bool = true) {
        let payload = SyncedPreferencesPayload(
            accentColor: settings.accentColor,
            iconPack: settings.iconPack,
            useLiquidGlassHabitCards: settings.useLiquidGlassHabitCards
        )
        guard let data = try? JSONEncoder().encode(payload),
              let json = String(data: data, encoding: .utf8) else { return }
        let now = Date()
        let block = Block(
            id: "sys-pref-block-v1",
            documentId: RoweDocument.preferencesDocumentId,
            kind: .text,
            content: json,
            updatedAt: now
        )
        if let idx = documentIndex(for: RoweDocument.preferencesDocumentId) {
            documents[idx].blocks = [block]
            documents[idx].isTrashed = false
            documents[idx].updatedAt = now
            persistAndReindex(documents[idx], fastSync: fastSync)
        } else {
            let doc = RoweDocument(
                id: RoweDocument.preferencesDocumentId,
                spaceId: space.id,
                title: "Preferences",
                blocks: [block],
                authorName: space.authorName,
                createdAt: now,
                updatedAt: now,
                lastViewedAt: now
            )
            documents.append(doc)
            persistAndReindex(doc, fastSync: fastSync)
        }
    }

    @discardableResult
    private func applySyncedPreferences(from blocks: [Block]) -> Bool {
        guard let json = blocks.first?.content,
              let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(SyncedPreferencesPayload.self, from: data) else {
            return false
        }
        var changed = false
        if settings.accentColor != payload.accentColor {
            settings.accentColor = payload.accentColor
            changed = true
        }
        if let syncedPack = payload.iconPack, settings.iconPack != syncedPack {
            settings.iconPack = syncedPack
            changed = true
        }
        if let syncedGlassHabits = payload.useLiquidGlassHabitCards, settings.useLiquidGlassHabitCards != syncedGlassHabits {
            settings.useLiquidGlassHabitCards = syncedGlassHabits
            changed = true
        }
        guard changed else { return false }
        schedulePersistence()
        return true
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var previous = settings
        let prevLimit = settings.searchCacheLimit
        let prevAccent = settings.accentColor
        let prevIconPack = settings.iconPack
        let prevGlassHabits = settings.useLiquidGlassHabitCards
        mutate(&settings)
        guard settings != previous else { return }
        previous.allDocsViewStyleRaw = settings.allDocsViewStyleRaw
        previous.crazyAllDocsView = settings.crazyAllDocsView
        previous.allDocsSortOrderRaw = settings.allDocsSortOrderRaw
        if previous == settings {
            persistNavigationStateLocally()
            return
        }
        UserDefaults.standard.set(settings.hasCompletedOnboarding, forKey: "rowe.hasCompletedOnboarding")
        UserDefaults.standard.set(settings.appearanceMode.rawValue, forKey: "rowe.appearanceMode")
        UserDefaults.standard.set(settings.hideClassesTab, forKey: "rowe.hideClassesTab")
        UserDefaults.standard.set(settings.hideCalendarTab, forKey: "rowe.hideCalendarTab")
        if settings.accentColor != prevAccent || settings.iconPack != prevIconPack || settings.useLiquidGlassHabitCards != prevGlassHabits {
            upsertPreferencesDocument(fastSync: true)
        }
        if settings.searchCacheLimit != prevLimit {
            let limit = settings.searchCacheLimit
            Task {
                await searchIndex.setCacheLimit(limit)
                self.searchIndexStats = await searchIndex.currentStats()
            }
        }
        schedulePersistence()
    }

    public func updateSpaceName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        space.name = trimmed
        schedulePersistence()
    }

    public func updateProfile(
        authorName: String? = nil,
        email: String? = nil,
        bio: String? = nil
    ) {
        if let authorName { space.authorName = authorName }
        if let email { space.email = email }
        if let bio { space.bio = bio }
        schedulePersistence()
    }

    public func updateAvatarImageBase64(_ base64: String?) {
        if let base64, let data = Data(base64Encoded: base64), data.count > 5 * 1024 * 1024 {
            lastSyncStatusMessage = "Profile picture exceeds 5 MB limit"
            return
        }
        space.avatarImageBase64 = base64
        schedulePersistence()
        if authSession != nil {
            Task {
                do {
                    let updatedUser = try await withAuthorizedSession { sess in
                        if let base64, !base64.isEmpty {
                            return try await self.backendClient.updateAvatar(serverURL: sess.serverURL, accessToken: sess.accessToken, avatarBase64: base64)
                        } else {
                            return try await self.backendClient.deleteAvatar(serverURL: sess.serverURL, accessToken: sess.accessToken)
                        }
                    }
                    self.authSession?.user = updatedUser
                } catch {
                    self.lastSyncStatusMessage = "Avatar sync error: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Multithreaded Contextual Search, Export, Formulas, Sync

    public func performContextualSearch(query: String) {
        searchTask?.cancel()
        let context = self.currentDestination
        let maxDepth = self.settings.searchMaxDepth
        let autoDeepen = self.settings.searchAutoDeepen
        searchTask = Task {
            // 50ms debounce prevents redundant index lookups while typing rapidly.
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard !Task.isCancelled else { return }
            let response = await searchIndex.searchContextual(
                query: query,
                context: context,
                maxDepth: maxDepth,
                autoDeepen: autoDeepen
            )
            let stats = await searchIndex.currentStats()
            guard !Task.isCancelled else { return }
            self.contextualSearchResponse = response
            self.searchIndexStats = stats
        }
    }

    public func clearSearchCache() {
        Task {
            await searchIndex.clearCache()
            self.searchIndexStats = await searchIndex.currentStats()
        }
    }

    public func rebuildSearchIndex() {
        searchRebuildTask?.cancel()
        searchRebuildTask = Task { [weak self] in
            await self?.refreshFullSearchIndex()
        }
    }

    @ObservationIgnored private var searchMetadataDirty = false
    @ObservationIgnored private var searchSnapshotVersion: UInt64 = 0
    private func nextSearchVersion() -> UInt64 {
        searchSnapshotVersion &+= 1
        return searchSnapshotVersion
    }

    private func refreshFullSearchIndex() async {
        while !Task.isCancelled {
            let version = nextSearchVersion()
            if await searchIndex.rebuildFullIndex(
                documents: documents, folders: folders, tags: tags,
                connections: connections, sharedDocuments: sharedDocuments, snapshotVersion: version
            ) {
                guard !Task.isCancelled else { return }
                await publishSearchStats()
                return
            }
        }
    }

    private func scheduleSearchRefresh(for ids: Set<String>) {
        guard !ids.isEmpty else { return }
        Task { await refreshSearchRecords(for: ids) }
    }

    private func refreshSearchRecords(for ids: Set<String>) async {
        guard !ids.isEmpty else { return }
        // Do not publish plaintext or renamed/removed content captured before a disk flush.
        while true {
            let version = nextSearchVersion()
            let docs = ids.compactMap { document(for: $0) }
            if await searchIndex.applyDocumentChanges(docs, deleting: ids.subtracting(docs.map(\.id)),
                                                       sharedDocuments: sharedDocuments, snapshotVersion: version) {
                await publishSearchStats()
                return
            }
        }
    }

    private func refreshSearchMetadata() async {
        while true {
            let version = nextSearchVersion()
            if await searchIndex.replaceMetadata(folders: folders, tags: tags, connections: connections,
                                                 sharedDocuments: sharedDocuments, snapshotVersion: version) {
                await publishSearchStats()
                return
            }
        }
    }

    private func publishSearchStats() async {
        let stats = await searchIndex.currentStats()
        if searchIndexStats != stats { searchIndexStats = stats }
    }

    public func performInDocumentFind(docId: String, query: String, options: SearchOptions) {
        inDocFindTask?.cancel()
        guard !query.isEmpty, let doc = document(for: docId) else {
            inDocumentMatches = []
            return
        }
        // Extract lightweight block text pairs on @MainActor so multi-MB image/audio blobs are never copied across actors.
        var flatBlocks: [SearchIndexActor.TextSearchBlock] = []
        flatBlocks.reserveCapacity(doc.blocks.count)
        func flatten(_ blocks: [Block]) {
            for b in blocks where b.deletedAt == nil {
                if !b.content.isEmpty {
                    flatBlocks.append(SearchIndexActor.TextSearchBlock(id: b.id, content: b.content))
                }
                if !b.subblocks.isEmpty { flatten(b.subblocks) }
            }
        }
        flatten(doc.blocks)
        inDocFindTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            let matches = await self.searchIndex.findInBlocks(flatBlocks, query: query, options: options)
            guard !Task.isCancelled else { return }
            self.inDocumentMatches = matches
        }
    }

    public func exportDocumentMarkdown(_ doc: RoweDocument) async -> String {
        guard !isPrivateID(doc.id), isDocumentUnlocked(doc.id), let live = document(for: doc.id) else { return "" }
        let ownerGeneration = voiceOwnerGeneration
        let result = await exportService.exportMarkdown(document: live)
        return ownerGeneration == voiceOwnerGeneration && !isPrivateID(doc.id) && isDocumentUnlocked(doc.id) ? result : ""
    }

    public func exportDocumentPlainText(_ doc: RoweDocument) async -> String {
        guard !isPrivateID(doc.id), isDocumentUnlocked(doc.id), let live = document(for: doc.id) else { return "" }
        let ownerGeneration = voiceOwnerGeneration
        let result = await exportService.exportPlainText(document: live)
        return ownerGeneration == voiceOwnerGeneration && !isPrivateID(doc.id) && isDocumentUnlocked(doc.id) ? result : ""
    }

    public func exportDocumentHTML(_ doc: RoweDocument) async -> String {
        guard !isPrivateID(doc.id), isDocumentUnlocked(doc.id), let live = document(for: doc.id) else { return "" }
        let ownerGeneration = voiceOwnerGeneration
        let result = await exportService.exportHTML(document: live)
        return ownerGeneration == voiceOwnerGeneration && !isPrivateID(doc.id) && isDocumentUnlocked(doc.id) ? result : ""
    }

    public func exportPinboardMarkdown() async -> String {
        await exportService.exportPinboardMarkdown(pins: allPins())
    }

    public func exportPinboardPlainText() async -> String {
        await exportService.exportPinboardPlainText(pins: allPins())
    }

    public func exportPinboardHTML() async -> String {
        await exportService.exportPinboardHTML(pins: allPins())
    }

    public func importMarkdownFile(content: String, filename: String) async {
        let imported = await exportService.importMarkdown(
            content,
            spaceId: space.id,
            folderId: folders.first(where: { $0.name == "Imported Notes" })?.id,
            defaultTitle: filename
        )
        documents.insert(imported, at: 0)
        persistAndReindex(imported)
        navigate(to: .document(imported.id))
    }

    /// Imports all Markdown & Craft JSON documents from one or more Craft export folders/files.
    @discardableResult
    public func importCraftExport(from urls: [URL]) async -> Int {
        var totalImported = 0
        var folderMap = Dictionary(uniqueKeysWithValues: folders.map { ($0.name, $0.id) })
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let result = await exportService.importCraftDirectory(at: url, spaceId: space.id, existingFolderNames: folderMap)
            for folder in result.newFolders {
                folders.append(folder)
                folderMap[folder.name] = folder.id
            }
            if !result.documents.isEmpty {
                documents.insert(contentsOf: result.documents, at: 0)
                totalImported += result.documents.count
            }
        }
        if totalImported > 0 {
            schedulePersistence()
            rebuildSearchIndex()
            if let first = documents.first {
                navigate(to: .document(first.id))
            }
        }
        return totalImported
    }

    /// Commits a scanned Craft import preview with full deduplication, nested page/card preservation,
    /// task state fidelity (pending, completed, canceled), folder creation, and cloud sync marking.
    @discardableResult
    public func commitCraftImport(preview: CraftImportPreview, options: CraftImportOptions) async -> CraftImportResult {
        var existingExtDocIds = Set(documents.compactMap(\.externalSourceId))
        var existingTaskExtIds: Set<String> = []
        for doc in documents {
            for b in doc.blocks {
                if let ext = b.task?.externalId { existingTaskExtIds.insert(ext) }
            }
        }

        var folderMap: [String: String] = [:]
        for f in folders {
            folderMap[f.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = f.id
        }
        var importedFoldersCount = 0
        func ensureFolderId(named name: String?) -> String? {
            guard options.preserveFolders,
                  let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return nil }
            let key = raw.lowercased()
            if let existing = folderMap[key] { return existing }
            let created = Folder(spaceId: space.id, name: raw, iconName: "folder", sortOrder: folders.count)
            folders.append(created)
            folderMap[key] = created.id
            importedFoldersCount += 1
            return created.id
        }

        var importedDocsCount = 0
        var importedNestedCount = 0
        var importedPending = 0
        var importedCompleted = 0
        var importedCanceled = 0
        var skippedDuplicates = 0
        var dirtyDocIds: Set<String> = []

        func shouldIncludeTask(_ state: TaskCompletionState) -> Bool {
            switch state {
            case .pending: return true
            case .completed: return options.includeCompletedTasks
            case .canceled: return options.includeCanceledTasks
            }
        }

        func countTask(_ state: TaskCompletionState) {
            switch state {
            case .pending: importedPending += 1
            case .completed: importedCompleted += 1
            case .canceled: importedCanceled += 1
            }
        }

        if options.preset != .allTasks {
            let candidateDocs = preview.documents.filter { doc in
                if !options.importDailyNotes && doc.isDailyNote { return false }
                if options.preset == .selective {
                    return options.selectedDocumentIds.contains(doc.id)
                }
                return true
            }

            var batchNewDocs: [RoweDocument] = []
            batchNewDocs.reserveCapacity(candidateDocs.count)

            for previewDoc in candidateDocs {
                if existingExtDocIds.contains(previewDoc.externalSourceId) {
                    skippedDuplicates += 1
                    continue
                }
                let targetFolderId = ensureFolderId(named: previewDoc.folderName)
                let docsToInsert: [RoweDocument] = options.preserveNestedPages
                    ? previewDoc.documents
                    : Array(previewDoc.documents.prefix(1))

                for (index, var rDoc) in docsToInsert.enumerated() {
                    if let ext = rDoc.externalSourceId, !existingExtDocIds.insert(ext).inserted {
                        continue
                    }
                    rDoc.spaceId = space.id
                    rDoc.folderId = targetFolderId
                    rDoc.blocks = rDoc.blocks.compactMap { b -> Block? in
                        var copy = b
                        if !options.preserveNestedPages && copy.isSubdocumentBlock {
                            copy.textStyle = .heading
                            copy.subdocumentId = nil
                            copy.pageCardStyle = nil
                        }
                        if copy.isTask, let t = copy.task {
                            if !shouldIncludeTask(t.state) { return nil }
                            if let ext = t.externalId { existingTaskExtIds.insert(ext) }
                            countTask(t.state)
                        }
                        return copy
                    }
                    if rDoc.blocks.isEmpty {
                        rDoc.blocks = [Block(documentId: rDoc.id, content: "")]
                    }
                    batchNewDocs.append(rDoc)
                    dirtyDocIds.insert(rDoc.id)
                    if index == 0 {
                        importedDocsCount += 1
                    } else {
                        importedNestedCount += 1
                    }
                }
            }

            if !batchNewDocs.isEmpty {
                documents.insert(contentsOf: batchNewDocs.reversed(), at: 0)
                for doc in batchNewDocs { captureCreatedAchievement(for: doc) }
            }
        }

        // Build O(1) index map for task day/inbox placement
        var docIndexById: [String: Int] = [:]
        docIndexById.reserveCapacity(documents.count + 64)
        for (i, d) in documents.enumerated() {
            docIndexById[d.id] = i
        }

        func ensureCraftInboxDocumentIndex() -> Int {
            let inboxId = "tasks-inbox-\(space.id)"
            if let idx = docIndexById[inboxId] {
                return idx
            }
            let now = Date()
            let inboxDoc = RoweDocument(
                id: inboxId,
                spaceId: space.id,
                folderId: nil,
                title: "Tasks Inbox",
                blocks: [],
                isTaskDayDocument: true,
                taskDayDateKey: "inbox",
                authorName: "Craft Import",
                createdAt: now,
                updatedAt: now,
                lastViewedAt: now
            )
            documents.append(inboxDoc)
            let newIdx = documents.count - 1
            docIndexById[inboxId] = newIdx
            return newIdx
        }

        // Import standalone tasks (or all tasks when preset == .allTasks) into their REAL dates or dedicated Inbox
        let tasksToImport: [CraftPreviewTask] = (options.preset == .allTasks)
            ? preview.allTasks
            : preview.standaloneTasks
        let importNow = Date()
        let cal = Calendar.current

        for task in tasksToImport {
            guard shouldIncludeTask(task.state) else { continue }
            guard existingTaskExtIds.insert(task.externalId).inserted else { continue }

            let targetDay: Date?
            let placedInInbox: Bool
            if let sched = task.scheduleDate {
                targetDay = sched
                placedInInbox = false
            } else if task.state != .pending, let histDate = task.checkedDate ?? task.canceledDate ?? task.deadlineDate {
                targetDay = histDate
                placedInInbox = false
            } else if let due = task.deadlineDate {
                targetDay = due
                placedInInbox = false
            } else {
                targetDay = nil
                placedInInbox = true
            }

            let targetIdx: Int
            let targetDocId: String
            if let day = targetDay {
                let normalized = cal.startOfDay(for: day)
                let dayKey = Self.taskDayDateKey(for: normalized)
                let dayDocId = "\(RoweDocument.taskDayDocumentIdPrefix)\(dayKey)"
                if let existingIdx = docIndexById[dayDocId] {
                    if documents[existingIdx].isTrashed {
                        documents[existingIdx].isTrashed = false
                    }
                    documents[existingIdx].isTaskDayDocument = true
                    documents[existingIdx].taskDayDateKey = dayKey
                    targetIdx = existingIdx
                    targetDocId = dayDocId
                } else {
                    let createdDoc = RoweDocument(
                        id: dayDocId,
                        spaceId: space.id,
                        folderId: nil,
                        title: Self.taskDayDocumentTitle(for: normalized),
                        blocks: [],
                        isTaskDayDocument: true,
                        taskDayDateKey: dayKey,
                        authorName: space.authorName
                    )
                    documents.append(createdDoc)
                    targetIdx = documents.count - 1
                    docIndexById[dayDocId] = targetIdx
                    targetDocId = dayDocId
                }
            } else {
                targetIdx = ensureCraftInboxDocumentIndex()
                targetDocId = documents[targetIdx].id
            }

            let meta = TaskMetadata(
                state: task.state,
                scheduleDate: task.scheduleDate,
                deadlineDate: task.deadlineDate,
                checkedDate: task.checkedDate,
                notes: task.notes,
                isInbox: placedInInbox,
                source: .craft,
                externalId: task.externalId,
                canceledDate: task.canceledDate,
                originDocumentTitle: task.originDocumentTitle
            )
            let blk = Block(
                documentId: targetDocId,
                kind: .text,
                content: task.content,
                listStyle: .todo,
                task: meta,
                updatedAt: importNow
            )
            documents[targetIdx].blocks.append(blk)
            if task.state == .completed && !documents[targetIdx].isLocked && !documents[targetIdx].isTrashed {
                captureAchievement("tasks", identity: blk.id, at: task.checkedDate ?? importNow)
            }
            documents[targetIdx].updatedAt = max(importNow, documents[targetIdx].updatedAt.addingTimeInterval(0.001))
            dirtyDocIds.insert(targetDocId)
            countTask(task.state)
        }

        // Batch-mark all dirty docs ONCE and trigger a single coalesced persist + sync
        if !dirtyDocIds.isEmpty {
            for id in dirtyDocIds {
                dirtyDocumentIds.insert(id)
                dirtyDocumentVersions[id] = (dirtyDocumentVersions[id] ?? 0) &+ 1
                pendingReindexDocIds.insert(id)
            }
            schedulePersistence(debounceMs: 250)
            scheduleDebouncedCloudSync(delayOverride: 0.5)
        }

        if importedFoldersCount > 0 {
            syncFoldersToBackendInBackground()
        }

        return CraftImportResult(
            importedDocuments: importedDocsCount,
            importedNestedPages: importedNestedCount,
            importedFolders: importedFoldersCount,
            importedPendingTasks: importedPending,
            importedCompletedTasks: importedCompleted,
            importedCanceledTasks: importedCanceled,
            skippedDuplicates: skippedDuplicates
        )
    }

    public func triggerSyncNow() {
        Task {
            await syncScheduler.syncNow()
            if self.authSession != nil {
                await self.syncWithBackend()
            }
        }
    }

    /// Explicit user-initiated sync (macOS ⌘R, iOS Calendar/Settings Sync Now).
    /// Always runs a full CRDT pull (`forceFullPull: true`) so any missed watermark or divergence reconciles cleanly.
    public func triggerManualSync() {
        guard isSignedIn else { return }
        if !isRealtimeSyncConnected {
            startRealtimeSyncStream()
        }
        manualSyncWaveId = UUID()
        Task { @MainActor [weak self] in
            await self?.syncWithBackend(forceFullPull: true)
        }
    }

    /// Immediately flushes any pending local edits to disk and cloud (called on macOS resign/terminate/popover close).
    /// Strictly dirty-guarded: an idle Cmd+Tab performs zero 25 MB workspace.json rewrites.
    public func flushPendingSyncImmediately() {
        guard hasLoadedFromDisk else { return }
        flushPendingTextEdit()
        if hasPendingLocalWorkspaceWrite || persistenceFlushTask != nil {
            persistenceFlushTask?.cancel()
            persistenceFlushTask = nil
            Task { @MainActor [weak self] in
                await self?.performCoalescedPersistenceFlush(includeDerivedWork: false)
            }
        } else if hasPendingNavigationWrite || navigationWrite != nil {
            Task { @MainActor [weak self] in
                await self?.flushNavigationNow()
            }
        }
        guard isSignedIn, !dirtyDocumentIds.isEmpty || !pendingRemoteDeleteIds.isEmpty else { return }
        delayedCloudSync.cancelPending()
        Task { @MainActor [weak self] in
            await self?.syncWithBackend()
        }
    }

    public func sealOfflineDocumentsForPrivacy() {
        offlineUnlockEpoch &+= 1
        flushPendingTextEdit()
        for id in Array(offlineOpenKeys.keys) { sealOfflineDocument(id) }
    }

    public func handleAppBecameActive() {
        guard hasLoadedFromDisk else { return }
        rolloverOverduePendingTasksToToday()
        let sseStale = !isRealtimeSyncConnected || Date().timeIntervalSince(lastSSEActivityAt) > 30.0
        if isSignedIn && sseStale {
            // Only reconnect SSE if the stream is actually down or stale — never tear down a healthy live socket on Cmd+Tab.
            startRealtimeSyncStream()
        }
        let recentlySynced = lastSuccessfulSyncAt.map { Date().timeIntervalSince($0) < 15.0 } ?? false
        if sseStale || hasPendingCloudSync || !recentlySynced {
            triggerSyncNow()
        }
    }

    public func resetSync() {
        SyncDiagnosticLogger.shared.log("SYNC", "resetSync() requested by user")
        Task {
            await syncScheduler.resetSyncState()
        }
    }

    // MARK: - Sync Diagnostics & Developer Logging

    public var diagnosticDeviceId: String { deviceId }
    public var diagnosticWatermarkMs: Int64 { lastSyncServerTimeMs }
    public var pendingDirtyDocumentCount: Int { dirtyDocumentIds.count }
    public var syncConflictDocumentCount: Int {
        documents.filter { !$0.isTrashed && $0.title.hasSuffix("(Sync Conflict)") }.count
    }

    public func setSyncDiagnosticsEnabled(_ enabled: Bool) {
        updateSettings { $0.enableSyncDiagnostics = enabled }
        SyncDiagnosticLogger.shared.setEnabled(enabled)
        if enabled {
            SyncDiagnosticLogger.shared.log(
                "STATE",
                "snapshot dev=\(deviceId.prefix(8)) signedIn=\(isSignedIn) sse=\(isRealtimeSyncConnected) watermarkMs=\(lastSyncServerTimeMs) docs=\(documents.count) dirty=\(dirtyDocumentIds.count) conflicts=\(syncConflictDocumentCount)"
            )
        }
    }

    public func syncDiagnosticsHeader() -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let serverURL = authSession?.serverURL ?? "(signed out)"
        let lastSyncStr = lastSuccessfulSyncAt.map { SyncDiagnosticLogger.isoMs($0) } ?? "never"
        let conflictTitles = documents
            .filter { !$0.isTrashed && $0.title.hasSuffix("(Sync Conflict)") }
            .prefix(10)
            .map { "\($0.id.prefix(8)):\($0.title)" }
            .joined(separator: ", ")
        return """
        Platform: \(SyncDiagnosticLogger.platformTag) \(ProcessInfo.processInfo.operatingSystemVersionString)
        App Version: \(SyncDiagnosticLogger.appVersionSummary)
        Device ID: \(deviceId)
        Server URL: \(serverURL)
        Signed In: \(isSignedIn) | SSE Connected: \(isRealtimeSyncConnected)
        Local Clock (ms): \(nowMs) (\(SyncDiagnosticLogger.isoMs(Date())))
        Last Sync Watermark (ms): \(lastSyncServerTimeMs)
        Last Successful Sync: \(lastSyncStr) | Status: \(lastSyncStatusMessage ?? "none")
        Documents: \(documents.count) | Pending Dirty: \(dirtyDocumentIds.count) | Active Conflicts: \(syncConflictDocumentCount)
        Conflict Samples: \(conflictTitles.isEmpty ? "none" : conflictTitles)
        """
    }

    public func buildSyncDiagnosticLogText() -> String {
        SyncDiagnosticLogger.shared.buildExportString(header: syncDiagnosticsHeader())
    }

    public func exportSyncDiagnosticLogFile() -> URL? {
        SyncDiagnosticLogger.shared.writeExportFile(header: syncDiagnosticsHeader())
    }

    private static func summarizeFirstBlockDiff(local: [Block], remote: [Block]) -> String {
        let count = max(local.count, remote.count)
        for i in 0..<count {
            let l: Block? = i < local.count ? local[i] : nil
            let r: Block? = i < remote.count ? remote[i] : nil
            if l != r {
                let lDesc = l.map { "id=\($0.id.prefix(8)) kind=\($0.kind.rawValue) len=\($0.content.count) upd=\(SyncDiagnosticLogger.isoMs($0.updatedAt))" } ?? "nil"
                let rDesc = r.map { "id=\($0.id.prefix(8)) kind=\($0.kind.rawValue) len=\($0.content.count) upd=\(SyncDiagnosticLogger.isoMs($0.updatedAt))" } ?? "nil"
                return "idx=\(i) local(\(lDesc)) vs remote(\(rDesc))"
            }
        }
        return "none"
    }

    // MARK: - Private Helpers


    private func captureCreatedAchievement(for doc: RoweDocument) {
        if hasLoadedFromDisk, !knownAchievementDocumentIDs.contains(doc.id),
           let metric = RoweAchievementLedger.primaryMetric(for: doc) {
            knownAchievementDocumentIDs.insert(doc.id)
            captureAchievement(metric, identity: doc.id, at: doc.createdAt)
        }
    }

    private func persistAndReindex(_ doc: RoweDocument, fastSync: Bool = false) {
        if isPrivateID(doc.id) {
            if offlineOpenKeys[doc.id] != nil {
                offlineEditVersion[doc.id, default: 0] &+= 1
                offlineUnsaved.insert(doc.id)
                schedulePersistence(debounceMs: 600)
            }
            return
        }
        captureCreatedAchievement(for: doc)
        dirtyDocumentIds.insert(doc.id)
        let newVer = (dirtyDocumentVersions[doc.id] ?? 0) &+ 1
        dirtyDocumentVersions[doc.id] = newVer
        pendingReindexDocIds.insert(doc.id)
        if SyncDiagnosticLogger.shared.isEnabled {
            let knownServer = lastServerUpdatedAtByDoc[doc.id]
            SyncDiagnosticLogger.shared.log(
                "DIRTY",
                "doc=\(doc.id.prefix(8)) title=\"\(doc.displayTitle.prefix(28))\" ver=\(newVer) fast=\(fastSync) localUpd=\(SyncDiagnosticLogger.isoMs(doc.updatedAt)) knownSrv=\(SyncDiagnosticLogger.isoMs(knownServer)) blocks=\(doc.blocks.count)"
            )
        }
        scheduleDebouncedCloudSync(delayOverride: fastSync ? 0.05 : nil)
        schedulePersistence(debounceMs: fastSync ? 120 : 600)
    }

    /// Coalesces rapid typing into a single fast push (0.35s trailing debounce, 2.0s max-wait ceiling).
    private func scheduleDebouncedCloudSync(delayOverride: Double? = nil) {
        guard isSignedIn else { return }
        let now = Date()
        if firstDirtyAt == nil { firstDirtyAt = now }
        let elapsed = now.timeIntervalSince(firstDirtyAt ?? now)
        let delaySeconds: Double = delayOverride ?? (elapsed >= 2.0 ? 0.15 : 0.35)

        delayedCloudSync.schedule(afterNanoseconds: UInt64(delaySeconds * 1_000_000_000)) { [weak self] in
            await self?.syncWithBackend(forceFullPull: false, pullRequested: false)
        }
    }

    /// Coalesces snapshot serialization, AES-GCM vault sealing, search indexing, and workspace word-count stats
    /// off the per-keystroke hot path so typing in long documents runs at 120fps with zero main-thread stalls.
    private func schedulePersistence(debounceMs: UInt64 = 450) {
        hasPendingLocalWorkspaceWrite = true
        persistenceFlushTask?.cancel()
        persistenceFlushTask = Task { @MainActor [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.persistenceFlushTask = nil
            await self.performCoalescedPersistenceFlush()
        }
    }

    public func flushPendingPersistenceNow() async {
        guard hasLoadedFromDisk else { return }
        flushPendingTextEdit()
        if hasPendingLocalWorkspaceWrite || persistenceFlushTask != nil {
            persistenceFlushTask?.cancel()
            persistenceFlushTask = nil
            await performCoalescedPersistenceFlush()
        } else if hasPendingNavigationWrite || navigationWrite != nil {
            await flushNavigationNow()
        }
    }

    /// Wait only for local bytes: search indexing, stats and the network must
    /// not delay quitting. An unread/unavailable workspace is never replaced.
    public func saveLocallyForQuit() async -> Bool {
        guard hasLoadedFromDisk else { return true }
        flushPendingTextEdit()
        persistenceFlushTask?.cancel()
        persistenceFlushTask = nil
        return await performCoalescedPersistenceFlush(includeDerivedWork: false)
    }

    @discardableResult
    private func performCoalescedPersistenceFlush(includeDerivedWork: Bool = true) async -> Bool {
        guard hasLoadedFromDisk else { return false }
        for id in Array(offlineUnsaved) {
            guard let r = offlineRecords[id], let doc = document(for: id), let key = offlineOpenKeys[id] else { return false }
            let serial = offlineEditVersion[id], ownerGeneration = voiceOwnerGeneration
            let next = try? await Task.detached(priority: .utility) {
                var next = r
                try next.reseal(doc, key: key)
                return next
            }.value
            guard let next, ownerGeneration == voiceOwnerGeneration, serial == offlineEditVersion[id],
                  offlineRecords[id]?.revision == r.revision, offlineUnsaved.contains(id) else { return false }
            offlineRecords[id] = next
            stagedOfflineIDs.insert(id)
            offlineUnsaved.remove(id)
            tickPrivacy()
        }
        localFlushGeneration &+= 1
        let generation = localFlushGeneration
        let docs = ordinaryDocuments(self.documents)
        let unlockedIds = self.unlockedDocumentIds
        let vaultKey = self.unlockedVaultKey

        // Build per-doc cached ciphertext map so unchanged unlocked vault docs never re-encrypt on every flush.
        var reusableCiphertexts: [String: String] = [:]
        var docsNeedingEncryption = false
        if vaultKey != nil && !unlockedIds.isEmpty {
            for doc in docs where doc.isLocked && unlockedIds.contains(doc.id) {
                if let cached = sealedVaultCiphertextCache[doc.id], cached.revision === doc.countRevision {
                    reusableCiphertexts[doc.id] = cached.ciphertext
                } else {
                    docsNeedingEncryption = true
                }
            }
        }

        let sealResult: (docs: [RoweDocument], freshCiphertexts: [String: String])
        if docsNeedingEncryption, let key = vaultKey {
            let cachedMap = reusableCiphertexts
            sealResult = await Task.detached(priority: .utility) {
                Self.sealDocumentsForPersistenceWithCacheOffMain(
                    docs,
                    unlockedIds: unlockedIds,
                    vaultKey: key,
                    reusableCiphertexts: cachedMap
                )
            }.value
        } else {
            sealResult = Self.sealDocumentsForPersistenceWithCacheOffMain(
                docs,
                unlockedIds: unlockedIds,
                vaultKey: nil,
                reusableCiphertexts: reusableCiphertexts
            )
        }

        // Update vault ciphertext cache for any documents newly sealed during this flush.
        if !sealResult.freshCiphertexts.isEmpty, self.unlockedVaultKey == vaultKey {
            for (docId, cipher) in sealResult.freshCiphertexts {
                if let orig = docs.first(where: { $0.id == docId }) {
                    sealedVaultCiphertextCache[docId] = (orig.countRevision, cipher)
                }
            }
        }

        // An older suspended flush must not overwrite a newer quit snapshot.
        guard generation == localFlushGeneration else { return false }
        navigationWrite?.cancel()
        navigationWrite = nil
        let flushedViews = recentViews
        let snapshot = makeSnapshot(sealedDocuments: sealResult.docs)
        if !includeDerivedWork {
            let saved = await database.flushConfirmed(snapshot)
            if saved {
                releaseCommittedOfflineBytes(snapshot)
                hasPendingLocalWorkspaceWrite = false
                hasPendingNavigationWrite = false
                pruneFlushedRecentViews(flushedViews)
            }
            return saved
        }
        let idsToReindex = self.pendingReindexDocIds
        self.pendingReindexDocIds.removeAll()

        let refreshMetadata = searchMetadataDirty
        searchMetadataDirty = false
        let saved = await database.flushConfirmed(snapshot)
        if saved {
            releaseCommittedOfflineBytes(snapshot)
            hasPendingLocalWorkspaceWrite = false
            hasPendingNavigationWrite = false
            pruneFlushedRecentViews(flushedViews)
        }
        await refreshSearchRecords(for: idsToReindex)
        if refreshMetadata { await refreshSearchMetadata() }
        let updatedStats = await database.computeStats(for: docs, isSignedIn: self.isSignedIn, avatarBase64: self.space.avatarImageBase64)
        if self.stats != updatedStats {
            self.stats = updatedStats
        }
        return saved
    }

    // MARK: - Auth & Backend Sync

    public var isSignedIn: Bool { authSession != nil }
    public var hasVaultPin: Bool { vaultEnvelope != nil }

    public func isDocumentUnlocked(_ docId: String) -> Bool {
        guard let doc = document(for: docId) else { return !isPrivateID(docId) }
        return !doc.isLocked || unlockedDocumentIds.contains(docId)
    }

    /// Custom deployments must use a TLS base URL, never a login link or API route.
    public static func validatedSyncServer(_ input: String) -> String? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.contains(where: { $0.isWhitespace }),
              !raw.contains("\\"), !raw.contains("%"),
              let parts = URLComponents(string: raw.contains("://") ? raw : "https://" + raw),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              let url = parts.url else { return nil }
        return RoweBackendClient.normalizeServerURL(url.absoluteString)
    }

    /// Never retarget an active session or replay another server's deletion queue.
    public func selectSyncServer(_ input: String) async -> Bool {
        guard hasLoadedFromDisk, !isAuthBusy, !isSyncing, authSession == nil,
              let address = Self.validatedSyncServer(input) else { return false }
        guard address != serverURL else { return true }
        delayedCloudSync.cancelPending()
        focusSyncDebounceTask?.cancel()
        pendingRemoteDeleteIds.removeAll()
        lastSyncServerTimeMs = 0
        lastServerVersionByDoc.removeAll()
        lastPullETag = nil
        lastProfileETag = nil
        serverSupportsETag = false
        lastSuccessfulSyncAt = nil
        connections = []
        lastIssuedConnectionSecrets.removeAll()
        authErrorMessage = nil
        serverURL = address
        lastSyncStatusMessage = "Sign in to sync with this server"
        schedulePersistence()
        await flushPendingPersistenceNow()
        return true
    }

    public func registerAccount(serverURL: String, email: String, password: String, displayName: String) async {
        let normalizedURL = RoweBackendClient.normalizeServerURL(serverURL.isEmpty ? Self.defaultServerURL : serverURL)
        isAuthBusy = true
        authErrorMessage = nil
        defer { isAuthBusy = false }
        do {
            let resp = try await backendClient.register(serverURL: normalizedURL, email: email, password: password, displayName: displayName)
            self.serverURL = normalizedURL
            self.authSession = AuthSession(serverURL: normalizedURL, accessToken: resp.accessToken, refreshToken: resp.refreshToken, user: resp.user, accessTokenExpiresAt: Date().addingTimeInterval(TimeInterval(resp.expiresIn)))
            self.lastSyncServerTimeMs = 0
            self.space.authorName = resp.user.displayName
            self.space.email = resp.user.email
            if let remoteAvatar = resp.user.avatarBase64, !remoteAvatar.isEmpty {
                self.space.avatarImageBase64 = remoteAvatar
            } else if let localAvatar = self.space.avatarImageBase64, !localAvatar.isEmpty {
                _ = try? await backendClient.updateAvatar(serverURL: normalizedURL, accessToken: resp.accessToken, avatarBase64: localAvatar)
            }
            if let remoteVault = resp.vault {
                self.vaultEnvelope = remoteVault
            } else if let localVault = self.vaultEnvelope {
                _ = try? await backendClient.putVault(serverURL: normalizedURL, accessToken: resp.accessToken, envelope: localVault)
            }
            self.isLoginSheetPresented = false
            schedulePersistence()
            startRealtimeSyncStream()
            await syncWithBackend(forceFullPull: true)
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func signIn(serverURL: String, email: String, password: String) async {
        let normalizedURL = RoweBackendClient.normalizeServerURL(serverURL.isEmpty ? Self.defaultServerURL : serverURL)
        isAuthBusy = true
        authErrorMessage = nil
        defer { isAuthBusy = false }
        do {
            let resp = try await backendClient.login(serverURL: normalizedURL, email: email, password: password)
            self.serverURL = normalizedURL
            self.authSession = AuthSession(serverURL: normalizedURL, accessToken: resp.accessToken, refreshToken: resp.refreshToken, user: resp.user, accessTokenExpiresAt: Date().addingTimeInterval(TimeInterval(resp.expiresIn)))
            self.lastSyncServerTimeMs = 0
            self.space.authorName = resp.user.displayName
            self.space.email = resp.user.email
            if let remoteAvatar = resp.user.avatarBase64, !remoteAvatar.isEmpty {
                self.space.avatarImageBase64 = remoteAvatar
            } else if let localAvatar = self.space.avatarImageBase64, !localAvatar.isEmpty {
                _ = try? await backendClient.updateAvatar(serverURL: normalizedURL, accessToken: resp.accessToken, avatarBase64: localAvatar)
            }
            if let remoteVault = resp.vault {
                self.vaultEnvelope = remoteVault
            } else if let localVault = self.vaultEnvelope {
                _ = try? await backendClient.putVault(serverURL: normalizedURL, accessToken: resp.accessToken, envelope: localVault)
            }
            self.isLoginSheetPresented = false
            schedulePersistence()
            startRealtimeSyncStream()
            await syncWithBackend(forceFullPull: true)
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func signOut() async {
        sealOfflineDocumentsForPrivacy()
        stopRealtimeSyncStream()
        if let sess = authSession {
            await backendClient.logout(serverURL: sess.serverURL, refreshToken: sess.refreshToken)
        }
        authSession = nil
        lastSyncServerTimeMs = 0
        lastPullETag = nil
        serverSupportsETag = false
        lastProfileETag = nil
        lastServerVersionByDoc.removeAll()
        lastSyncStatusMessage = "Signed out"
        lastIssuedConnectionSecrets.removeAll()
        lastConnectionSecretRevision &+= 1
        connectionOperationError = nil
        navigationWrite?.cancel()
        navigationWrite = nil
        hasPendingNavigationWrite = false
        recentViews.removeAll()
        docUndoStacks.removeAll()
        docUndoLRU.removeAll()
        relockAllDocuments()
        schedulePersistence()
    }

    private func pruneFlushedRecentViews(_ flushed: [String: Date]) {
        guard !flushed.isEmpty else { return }
        for (docId, flushedDate) in flushed {
            if let current = recentViews[docId], current <= flushedDate {
                recentViews.removeValue(forKey: docId)
            }
        }
    }

    public func startRealtimeSyncStream() {
        guard isSignedIn else { return }
        sseStreamTask?.cancel()
        fallbackPollTask?.cancel()
        isRealtimeSyncConnected = false

        sseStreamTask = Task { @MainActor [weak self] in
            var retryDelay: Double = 1.0
            var needsCatchUpPullOnReconnect = false
            while !Task.isCancelled {
                guard let self, self.isSignedIn else { return }
                do {
                    let sess = try await self.withAuthorizedSession { $0 }
                    let shouldCatchUp = needsCatchUpPullOnReconnect
                    try await self.backendClient.streamSyncEvents(
                        serverURL: sess.serverURL,
                        accessToken: sess.accessToken,
                        deviceId: self.deviceId,
                        onConnected: { [weak self] in
                            await MainActor.run { [weak self] in
                                guard let self else { return }
                                self.isRealtimeSyncConnected = true
                                self.lastSSEActivityAt = Date()
                                SyncDiagnosticLogger.shared.log("SSE", "connected dev=\(self.deviceId.prefix(8)) catchUp=\(shouldCatchUp)")
                                if shouldCatchUp {
                                    // Immediately reconcile any edits missed while SSE was disconnected.
                                    Task { await self.syncWithBackend(forceFullPull: false, pullRequested: true) }
                                }
                            }
                        },
                        onHeartbeat: { [weak self] in
                            await MainActor.run { [weak self] in
                                self?.lastSSEActivityAt = Date()
                            }
                        }
                    ) { [weak self] evt in
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.lastSSEActivityAt = Date()
                            SyncDiagnosticLogger.shared.log("SSE", "event type=\(evt.type) docId=\(evt.docId?.prefix(8) ?? "batch") dirtyCount=\(self.dirtyDocumentIds.count) isSyncing=\(self.isSyncing)")
                            if evt.type == "achievements.updated" {
                                self.scheduleAchievementSync()
                            } else if evt.type == "focus.updated" {
                                if self.focusBehavior.isEnabled {
                                    Task { await self.pullFocusStateFromBackend() }
                                }
                            } else if evt.type == "doc.updated",
                                      let docId = evt.docId, !docId.isEmpty,
                                      self.dirtyDocumentIds.isEmpty,
                                      self.pendingRemoteDeleteIds.isEmpty,
                                      !self.isSyncing,
                                      self.lastSyncServerTimeMs > 0 {
                                Task { await self.fetchAndMergeSingleDocument(docId: docId, serverTimeMs: evt.serverTime) }
                            } else {
                                Task { await self.syncWithBackend(forceFullPull: false, pullRequested: true) }
                            }
                        }
                    }
                    self.isRealtimeSyncConnected = false
                    needsCatchUpPullOnReconnect = true
                    SyncDiagnosticLogger.shared.log("SSE", "stream ended cleanly; reconnecting")
                    retryDelay = 1.0
                } catch BackendError.unauthorized {
                    self.isRealtimeSyncConnected = false
                    needsCatchUpPullOnReconnect = true
                    SyncDiagnosticLogger.shared.log("SSE", "unauthorized; refreshing token")
                    // Immediately refresh and reconnect with zero backoff on token expiry.
                    do {
                        _ = try await self.refreshSessionSerialized()
                        retryDelay = 1.0
                        continue
                    } catch BackendError.unauthorized {
                        self.lastSyncStatusMessage = "Session expired — please sign in again"
                        SyncDiagnosticLogger.shared.log("SSE", "token refresh unauthorized; stopping SSE")
                        return
                    } catch {
                        // Transient network error while refreshing; back off and retry.
                        SyncDiagnosticLogger.shared.log("SSE", "token refresh transient error: \(error.localizedDescription)")
                    }
                } catch {
                    self.isRealtimeSyncConnected = false
                    needsCatchUpPullOnReconnect = true
                    SyncDiagnosticLogger.shared.log("SSE", "error: \(error.localizedDescription) retryIn=\(String(format: "%.1f", retryDelay))s")
                }
                try? await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000))
                retryDelay = min(15.0, retryDelay * 1.6)
            }
        }

        // Watchdog & fallback poll: proactively renew expiring access tokens, and if SSE is disconnected
        // OR silent for >40s (server pings every 15s), pull immediately and restart a stalled SSE socket.
        fallbackPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self, self.isSignedIn else { return }
                if let sess = self.authSession, sess.isAccessTokenExpiringSoon() {
                    _ = try? await self.refreshSessionSerialized()
                }
                let staleSSE = Date().timeIntervalSince(self.lastSSEActivityAt) > 40.0
                if !self.isRealtimeSyncConnected || staleSSE {
                    await self.syncWithBackend()
                    if staleSSE && self.isRealtimeSyncConnected {
                        self.startRealtimeSyncStream()
                        return
                    }
                }
            }
        }
    }

    public func stopRealtimeSyncStream() {
        sseStreamTask?.cancel()
        sseStreamTask = nil
        fallbackPollTask?.cancel()
        fallbackPollTask = nil
        isRealtimeSyncConnected = false
    }

    /// Coalesces concurrent token refreshes behind a single in-flight task and immediately flushes
    /// the renewed session to disk so tokens are never lost on crash or quit.
    private func refreshSessionSerialized() async throws -> AuthSession {
        if let existing = inFlightRefreshTask {
            return try await existing.value
        }
        guard let current = authSession else { throw BackendError.unauthorized }
        let client = self.backendClient
        let gen = voiceOwnerGeneration
        let task = Task<AuthSession, Error> { @MainActor in
            let refreshed = try await client.refresh(serverURL: current.serverURL, refreshToken: current.refreshToken)
            guard gen == self.voiceOwnerGeneration, self.authSession?.user.id == current.user.id, self.authSession?.serverURL == current.serverURL else { throw BackendError.unauthorized }
            var updated = current
            updated.accessToken = refreshed.accessToken
            updated.refreshToken = refreshed.refreshToken
            updated.accessTokenExpiresAt = Date().addingTimeInterval(TimeInterval(refreshed.expiresIn))
            self.authSession = updated
            self.hasPendingLocalWorkspaceWrite = true
            await self.performCoalescedPersistenceFlush(includeDerivedWork: false)
            return updated
        }
        inFlightRefreshTask = task
        defer { inFlightRefreshTask = nil }
        return try await task.value
    }

    private func withAuthorizedSession<T>(_ operation: @Sendable (AuthSession) async throws -> T) async throws -> T {
        guard var sess = authSession else { throw BackendError.unauthorized }
        // Proactively refresh before the access token expires so requests never hit 401.
        if sess.isAccessTokenExpiringSoon() {
            if let renewed = try? await refreshSessionSerialized() {
                sess = renewed
            }
        }
        do {
            return try await operation(sess)
        } catch BackendError.unauthorized {
            let updated = try await refreshSessionSerialized()
            return try await operation(updated)
        }
    }

    public func refreshSessionAndSync() async {
        guard authSession != nil else { return }
        let cachedETag = self.lastProfileETag
        // Refresh profile/avatar concurrently with sync so cold launch sync never waits for multi-MB avatar payloads.
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let profile = try await self.withAuthorizedSession { sess in
                    try await self.backendClient.meConditional(
                        serverURL: sess.serverURL,
                        accessToken: sess.accessToken,
                        ifNoneMatch: cachedETag
                    )
                }
                if let etag = profile.etag, !etag.isEmpty {
                    self.lastProfileETag = etag
                }
                guard !profile.notModified, let user = profile.user else { return }
                var changed = false
                if self.space.authorName != user.displayName {
                    self.space.authorName = user.displayName
                    changed = true
                }
                if self.space.email != user.email {
                    self.space.email = user.email
                    changed = true
                }
                if let remoteAvatar = user.avatarBase64, !remoteAvatar.isEmpty, self.space.avatarImageBase64 != remoteAvatar {
                    self.space.avatarImageBase64 = remoteAvatar
                    changed = true
                }
                if let remoteVault = profile.vault, self.vaultEnvelope != remoteVault {
                    self.vaultEnvelope = remoteVault
                    changed = true
                }
                if changed {
                    self.schedulePersistence(debounceMs: 400)
                }
            } catch {
                // Best-effort profile refresh; syncWithBackend handles surfaced status if unreachable
            }
        }
        await syncWithBackend()
    }

    private func deleteRemoteDocument(docId: String) async {
        guard !isPrivateID(docId) else { return }
        let deviceId = self.deviceId
        do {
            try await withAuthorizedSession { sess in
                try await self.backendClient.deleteDocument(serverURL: sess.serverURL, accessToken: sess.accessToken, id: docId, deviceId: deviceId)
            }
            if pendingRemoteDeleteIds.remove(docId) != nil {
                schedulePersistence()
            }
        } catch {
            pendingRemoteDeleteIds.insert(docId)
            lastSyncStatusMessage = "Delete sync error: \(error.localizedDescription)"
        }
    }

    private func pushBackendSyncIfSignedIn() async throws {
        await syncWithBackend()
    }

    private nonisolated static func makeFractionalISO8601Decoder() -> JSONDecoder {
        RoweDatabaseActor.makeFastJSONDecoder()
    }

    private nonisolated static func makeFractionalISO8601Encoder() -> JSONEncoder {
        RoweDatabaseActor.makeFastJSONEncoder()
    }

    internal struct SyncDocumentPayloadEnvelope: Codable, Sendable {
        let blocks: [Block]
        let style: DocumentStyle?
        let isClassDocument: Bool?
        let lastClassPageDateKey: String?
        let classCardStyle: ClassCardStyle?
        let isPinboardItem: Bool?
        let pinMetadata: PinMetadata?
        let isHabitCard: Bool?
        let habitMetadata: HabitMetadata?
        let parentDocumentId: String?
        let parentBlockId: String?
        let externalSourceId: String?

        init(
            blocks: [Block],
            style: DocumentStyle?,
            isClassDocument: Bool?,
            lastClassPageDateKey: String?,
            classCardStyle: ClassCardStyle?,
            isPinboardItem: Bool? = nil,
            pinMetadata: PinMetadata? = nil,
            isHabitCard: Bool? = nil,
            habitMetadata: HabitMetadata? = nil,
            parentDocumentId: String? = nil,
            parentBlockId: String? = nil,
            externalSourceId: String? = nil
        ) {
            self.blocks = blocks
            self.style = style
            self.isClassDocument = isClassDocument
            self.lastClassPageDateKey = lastClassPageDateKey
            self.classCardStyle = classCardStyle
            self.isPinboardItem = isPinboardItem
            self.pinMetadata = pinMetadata
            self.isHabitCard = isHabitCard
            self.habitMetadata = habitMetadata
            self.parentDocumentId = parentDocumentId
            self.parentBlockId = parentBlockId
            self.externalSourceId = externalSourceId
        }

        private enum CodingKeys: String, CodingKey {
            case blocks, style, isClassDocument, lastClassPageDateKey, classCardStyle, isPinboardItem, pinMetadata, isHabitCard, habitMetadata
            case parentDocumentId, parentBlockId, externalSourceId
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
            style = try? c.decodeIfPresent(DocumentStyle.self, forKey: .style)
            isClassDocument = try c.decodeIfPresent(Bool.self, forKey: .isClassDocument)
            lastClassPageDateKey = try c.decodeIfPresent(String.self, forKey: .lastClassPageDateKey)
            classCardStyle = try? c.decodeIfPresent(ClassCardStyle.self, forKey: .classCardStyle)
            isPinboardItem = try c.decodeIfPresent(Bool.self, forKey: .isPinboardItem)
            pinMetadata = try? c.decodeIfPresent(PinMetadata.self, forKey: .pinMetadata)
            isHabitCard = try c.decodeIfPresent(Bool.self, forKey: .isHabitCard)
            habitMetadata = try? c.decodeIfPresent(HabitMetadata.self, forKey: .habitMetadata)
            parentDocumentId = try c.decodeIfPresent(String.self, forKey: .parentDocumentId)
            parentBlockId = try c.decodeIfPresent(String.self, forKey: .parentBlockId)
            externalSourceId = try c.decodeIfPresent(String.self, forKey: .externalSourceId)
        }
    }

    internal func decodeSyncPayload(from rawJson: String?, decoder: JSONDecoder) -> SyncDocumentPayloadEnvelope? {
        Self.decodeSyncPayloadStatic(from: rawJson, decoder: decoder)
    }

    private nonisolated static func decodeSyncPayloadStatic(from rawJson: String?, decoder: JSONDecoder) -> SyncDocumentPayloadEnvelope? {
        guard let raw = rawJson?.data(using: .utf8) else { return nil }
        if let envelope = try? decoder.decode(SyncDocumentPayloadEnvelope.self, from: raw) {
            return envelope
        }
        if let legacyBlocks = try? decoder.decode([Block].self, from: raw) {
            return SyncDocumentPayloadEnvelope(blocks: legacyBlocks, style: nil, isClassDocument: nil, lastClassPageDateKey: nil, classCardStyle: nil, isPinboardItem: nil, pinMetadata: nil, isHabitCard: nil, habitMetadata: nil)
        }
        return nil
    }

    /// Decodes unlocked remote JSON payloads off @MainActor so large delta/full pulls never stall UI frames.
    private func decodeSyncEnvelopesOffMain(for remoteDocs: [SyncDocumentDTO]) async -> [String: SyncDocumentPayloadEnvelope] {
        let payloads: [(String, String)] = remoteDocs.compactMap { dto in
            guard !dto.isLocked, dto.deletedAt == nil, let raw = dto.payloadJson, !raw.isEmpty else { return nil }
            return (dto.id, raw)
        }
        guard !payloads.isEmpty else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            let decoder = Self.makeFractionalISO8601Decoder()
            var decoded: [String: SyncDocumentPayloadEnvelope] = [:]
            decoded.reserveCapacity(payloads.count)
            for (id, raw) in payloads {
                if let env = Self.decodeSyncPayloadStatic(from: raw, decoder: decoder) {
                    decoded[id] = env
                }
            }
            return decoded
        }.value
    }

    private func isLikelyTaskRemoteDoc(_ r: SyncDocumentDTO) -> Bool {
        if r.id.hasPrefix(RoweDocument.taskDayDocumentIdPrefix) || r.title == "Tasks Inbox" {
            return true
        }
        if let existing = document(for: r.id), existing.isHiddenTaskDocument || existing.blocks.contains(where: \.isTaskOrTombstone) {
            return true
        }
        if let json = r.payloadJson, json.contains("\"task\"") || json.contains("\"todo\"") {
            return true
        }
        return false
    }

    private func reindexDocumentsIncrementally(changedIds: Set<String>, deletedIds: Set<String>) {
        scheduleSearchRefresh(for: changedIds.union(deletedIds))
    }

    /// Seals and JSON-encodes ONLY the dirty documents off the main thread so upsync never stalls UI or encrypts clean docs.
    private func buildSyncDTOsOffMain(for ids: Set<String>) async -> [SyncDocumentDTO] {
        guard !ids.isEmpty else { return [] }
        let targetDocs = documents.filter { ids.contains($0.id) && !isPrivateID($0.id) }
        guard !targetDocs.isEmpty else { return [] }
        let unlockedIds = unlockedDocumentIds
        let vaultKey = unlockedVaultKey
        let knownVersions = lastServerVersionByDoc
        var reusableCiphertexts: [String: String] = [:]
        if vaultKey != nil {
            for doc in targetDocs where doc.isLocked && unlockedIds.contains(doc.id) {
                if let cached = sealedVaultCiphertextCache[doc.id], cached.revision === doc.countRevision {
                    reusableCiphertexts[doc.id] = cached.ciphertext
                }
            }
        }
        let cachedMap = reusableCiphertexts
        let result = await Task.detached(priority: .userInitiated) { () -> (dtos: [SyncDocumentDTO], freshCiphertexts: [String: String]) in
            let encoder = Self.makeFractionalISO8601Encoder()
            let sealed = Self.sealDocumentsForPersistenceWithCacheOffMain(
                targetDocs,
                unlockedIds: unlockedIds,
                vaultKey: vaultKey,
                reusableCiphertexts: cachedMap
            )
            let dtos = sealed.docs.map { doc in
                let baseVer = knownVersions[doc.id]
                if doc.isLocked {
                    return SyncDocumentDTO(
                        id: doc.id, spaceId: doc.spaceId, folderId: doc.folderId, title: doc.title,
                        isLocked: true, payloadJson: "", encryptedPayload: doc.encryptedPayload,
                        isStarred: doc.isStarred, isTrashed: doc.isTrashed,
                        version: max(1, baseVer ?? 1), baseVersion: baseVer, updatedAt: doc.updatedAt
                    )
                } else {
                    let payload: String
                    if doc.isHiddenTaskDocument {
                        payload = (try? String(data: encoder.encode(doc.blocks), encoding: .utf8)) ?? "[]"
                    } else {
                        let env = SyncDocumentPayloadEnvelope(
                            blocks: doc.blocks,
                            style: (doc.isPinboardItem || doc.isHabitCard) ? nil : doc.style,
                            isClassDocument: doc.isClassDocument ? true : nil,
                            lastClassPageDateKey: doc.lastClassPageDateKey,
                            classCardStyle: doc.classCardStyle,
                            isPinboardItem: doc.isPinboardItem ? true : nil,
                            pinMetadata: doc.pinMetadata,
                            isHabitCard: doc.isHabitCard ? true : nil,
                            habitMetadata: doc.habitMetadata,
                            parentDocumentId: doc.parentDocumentId,
                            parentBlockId: doc.parentBlockId,
                            externalSourceId: doc.externalSourceId
                        )
                        payload = (try? String(data: encoder.encode(env), encoding: .utf8)) ?? "[]"
                    }
                    return SyncDocumentDTO(
                        id: doc.id, spaceId: doc.spaceId, folderId: doc.folderId, title: doc.title,
                        isLocked: false, payloadJson: payload, encryptedPayload: nil,
                        isStarred: doc.isStarred, isTrashed: doc.isTrashed,
                        version: max(1, baseVer ?? 1), baseVersion: baseVer, updatedAt: doc.updatedAt
                    )
                }
            }
            return (dtos, sealed.freshCiphertexts)
        }.value
        if !result.freshCiphertexts.isEmpty, self.unlockedVaultKey == vaultKey {
            for (docId, cipher) in result.freshCiphertexts {
                if let orig = targetDocs.first(where: { $0.id == docId }) {
                    sealedVaultCiphertextCache[docId] = (orig.countRevision, cipher)
                }
            }
        }
        return result.dtos
    }

    /// O(1) fast downsync for single-document SSE `doc.updated` notifications — fetches only the changed document,
    /// verifies server watermark safety so no sibling edits are ever skipped, decodes off-main, and indexes incrementally.
    private func fetchAndMergeSingleDocument(docId: String, serverTimeMs: Int64) async {
        let requestedScope = achievementScope
        guard authSession != nil, !isSyncing, !offlineTransition else {
            needsFollowUpSync = true
            needsFollowUpPull = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if needsFollowUpSync {
                let followUpFull = needsFollowUpForceFullPull
                let followUpPull = needsFollowUpPull
                needsFollowUpSync = false
                needsFollowUpForceFullPull = false
                needsFollowUpPull = false
                if !followUpFull && !followUpPull {
                    // Coalesce continuous typing pushes behind trailing debounce instead of a 0ms push loop.
                    scheduleDebouncedCloudSync(delayOverride: 0.35)
                } else {
                    Task { @MainActor [weak self] in
                        await self?.syncWithBackend(forceFullPull: followUpFull, pullRequested: followUpPull)
                    }
                }
            }
        }
        do {
            let currentWatermark = lastSyncServerTimeMs
            let resp = try await withAuthorizedSession { sess in
                try await self.backendClient.getDocument(
                    serverURL: sess.serverURL,
                    accessToken: sess.accessToken,
                    id: docId,
                    sinceMs: currentWatermark > 0 ? currentWatermark : nil
                )
            }
            let remoteDoc = resp.document
            let predecoded = await decodeSyncEnvelopesOffMain(for: [remoteDoc])
            let docIdsBeforeMerge = Set(documents.map(\.id))
            let mayAffectTasks = isLikelyTaskRemoteDoc(remoteDoc)
            let tasksBeforeMerge = mayAffectTasks ? allTasks().map(\.block) : []
            let mergedAny = mergeRemoteDocuments(
                [remoteDoc],
                localDirtyIds: dirtyDocumentIds,
                forceFullPull: false,
                predecodedEnvelopes: predecoded, achievementOwnerScope: requestedScope
            )
            // Only advance the global watermark when the server proves zero other documents changed since currentWatermark.
            let oldWatermark = lastSyncServerTimeMs
            if resp.watermarkSafe == true {
                let targetMs = max(serverTimeMs, resp.serverTime ?? 0)
                if targetMs > lastSyncServerTimeMs {
                    lastSyncServerTimeMs = targetMs
                    lastPullETag = nil
                }
            } else if resp.watermarkSafe == false {
                // Another sibling document changed since our last watermark; immediately catch it up.
                needsFollowUpSync = true
                needsFollowUpPull = true
            }
            // If CRDT merge re-dirtied the local doc (or user edited while fetch was in flight), push the union back.
            if !dirtyDocumentIds.isEmpty {
                needsFollowUpSync = true
            }
            if mergedAny {
                syncPulseDirection = .received
                syncPulseId = UUID()
                if remoteDoc.deletedAt != nil {
                    reindexDocumentsIncrementally(changedIds: [], deletedIds: [remoteDoc.id])
                } else {
                    reindexDocumentsIncrementally(changedIds: [remoteDoc.id], deletedIds: [])
                }
                emitDownsyncWave(
                    remoteDocs: [remoteDoc],
                    beforeDocIds: docIdsBeforeMerge,
                    tasksBefore: tasksBeforeMerge,
                    mayAffectTasks: mayAffectTasks
                )
            }
            let now = Date()
            lastSuccessfulSyncAt = now
            lastSyncStatusMessage = "Synced at \(now.formatted(date: .omitted, time: .shortened))"
            if mergedAny || oldWatermark != lastSyncServerTimeMs {
                schedulePersistence(debounceMs: 300)
            }
        } catch {
            needsFollowUpSync = true
            needsFollowUpPull = true
        }
    }

    /// Coalesced delta sync: uses 1-RTT OCC-protected push-only fast path with server watermark proof when SSE is live,
    /// conditional ETag/304 delta pulls, off-main JSON encoding/decoding, O(1) single-doc SSE downsync, and full CRDT reconciliation on ⌘R.
    public func syncWithBackend(forceFullPull: Bool = false, pullRequested: Bool = true) async {
        let requestedGeneration = voiceOwnerGeneration
        let requestedScope = achievementScope
        flushPendingTextEdit()
        guard authSession != nil, !offlineTransition else { return }
        if isSyncing {
            // Never drop a concurrent task edit, SSE wakeup, or manual full-pull — queue one immediate follow-up pass.
            needsFollowUpSync = true
            if forceFullPull {
                needsFollowUpForceFullPull = true
            }
            if pullRequested {
                needsFollowUpPull = true
            }
            SyncDiagnosticLogger.shared.log("SYNC", "deferred (already syncing) forceFull=\(forceFullPull) pull=\(pullRequested) dirty=\(dirtyDocumentIds.count)")
            return
        }
        let syncId = String(UUID().uuidString.prefix(6))
        isSyncing = true
        delayedCloudSync.cancelPending()
        defer {
            isSyncing = false
            if needsFollowUpSync {
                let followUpFull = needsFollowUpForceFullPull
                let followUpPull = needsFollowUpPull
                needsFollowUpSync = false
                needsFollowUpForceFullPull = false
                needsFollowUpPull = false
                if !followUpFull && !followUpPull {
                    // Coalesce continuous typing pushes behind trailing debounce instead of a 0ms push loop.
                    scheduleDebouncedCloudSync(delayOverride: 0.35)
                } else {
                    Task { @MainActor [weak self] in
                        await self?.syncWithBackend(forceFullPull: followUpFull, pullRequested: followUpPull)
                    }
                }
            }
        }

        do {
            await deliverPendingOfflinePurges()
            guard requestedGeneration == voiceOwnerGeneration else { return }
            dirtyDocumentIds.subtract(privacyExcludedDocumentIDs)
            pendingRemoteDeleteIds.subtract(privacyExcludedDocumentIDs)
            var cleanNotModified = false
            let hadDeletes = !pendingRemoteDeleteIds.isEmpty
            let startingWatermark = lastSyncServerTimeMs
            // Flush any queued permanent deletes before pulling so deleted docs never resurrect.
            if !pendingRemoteDeleteIds.isEmpty {
                let deviceId = self.deviceId
                for delId in Array(pendingRemoteDeleteIds) {
                    try await withAuthorizedSession { sess in
                        try await self.backendClient.deleteDocument(serverURL: sess.serverURL, accessToken: sess.accessToken, id: delId, deviceId: deviceId)
                    }
                    pendingRemoteDeleteIds.remove(delId)
                    lastPullETag = nil
                }
            }
            let isFirstFullSync = (lastSyncServerTimeMs == 0)
            let localDirtyBeforePull = dirtyDocumentIds
            let usePushOnlyFastPath = !forceFullPull && !pullRequested && !isFirstFullSync && isRealtimeSyncConnected && !localDirtyBeforePull.isEmpty
            var deletedRemoteIds: Set<String> = []
            var pendingIds = localDirtyBeforePull
            var pulledServerTime: Int64 = lastSyncServerTimeMs

            if !usePushOnlyFastPath {
                // On enterprise servers emitting ETag (strictly monotonic snapshots), pull from exact watermark with 0ms overlap + If-None-Match 304.
                // Preserving `serverSupportsETag` avoids rewinding 1.5s and re-downloading our own multi-MB pushes when `lastPullETag` is cleared after a push.
                let useExactWatermark = !forceFullPull && lastSyncServerTimeMs > 0 && (lastPullETag != nil || serverSupportsETag)
                let sinceWatermark: Int64 = forceFullPull ? 0 : (useExactWatermark ? lastSyncServerTimeMs : max(0, lastSyncServerTimeMs - 1500))
                let ifNoneMatchHeader: String? = useExactWatermark ? lastPullETag : nil
                SyncDiagnosticLogger.shared.log(
                    "SYNC",
                    "START id=\(syncId) dev=\(deviceId.prefix(8)) forceFull=\(forceFullPull) watermarkMs=\(lastSyncServerTimeMs) sinceMs=\(sinceWatermark) etag=\(ifNoneMatchHeader != nil) pendingDirty=\(localDirtyBeforePull.count)"
                )

                // Step 1: Pull delta first so tombstones and concurrent edits on another device are applied safely
                let previousWatermark = lastSyncServerTimeMs
                let pulled = try await withAuthorizedSession { sess in
                    try await self.backendClient.syncPull(
                        serverURL: sess.serverURL,
                        accessToken: sess.accessToken,
                        sinceMs: sinceWatermark,
                        ifNoneMatch: ifNoneMatchHeader
                    )
                }
                if let etag = pulled.etag, !etag.isEmpty {
                    lastPullETag = etag
                    serverSupportsETag = true
                }
                pulledServerTime = max(pulledServerTime, pulled.serverTime)
                if pulled.notModified != true {
                    let localNowAfterPullMs = Int64(Date().timeIntervalSince1970 * 1000)
                    deletedRemoteIds = Set(pulled.documents.filter { $0.deletedAt != nil }.map(\.id))
                    guard requestedGeneration == voiceOwnerGeneration else { return }
                    let pulledRemoteIds = Set(pulled.documents.map(\.id))
                    let predecoded = await decodeSyncEnvelopesOffMain(for: pulled.documents)
                    let docIdsBeforeMerge = Set(documents.map(\.id))
                    let mayAffectTasks = previousWatermark > 0 && pulled.documents.contains(where: { isLikelyTaskRemoteDoc($0) })
                    let tasksBeforeMerge = mayAffectTasks ? allTasks().map(\.block) : []
                    let mergedAnyRemoteChange = mergeRemoteDocuments(
                        pulled.documents,
                        localDirtyIds: localDirtyBeforePull,
                        forceFullPull: forceFullPull,
                        predecodedEnvelopes: predecoded, achievementOwnerScope: requestedScope
                    )
                    if isFirstFullSync {
                        let localOnlyIds = Set(documents.map(\.id)).subtracting(pulledRemoteIds)
                        pendingIds.formUnion(localOnlyIds)
                    }
                    pendingIds.subtract(deletedRemoteIds)
                    SyncDiagnosticLogger.shared.log(
                        "PULL",
                        "id=\(syncId) pulled=\(pulled.documents.count) deleted=\(deletedRemoteIds.count) mergedAny=\(mergedAnyRemoteChange) srvTimeMs=\(pulled.serverTime) clockSkewMs=\(localNowAfterPullMs - pulled.serverTime)"
                    )
                    if mergedAnyRemoteChange {
                        syncPulseDirection = .received
                        syncPulseId = UUID()
                        let changedIds = pulledRemoteIds.subtracting(deletedRemoteIds)
                        reindexDocumentsIncrementally(changedIds: changedIds, deletedIds: deletedRemoteIds)
                        if previousWatermark > 0 {
                            emitDownsyncWave(
                                remoteDocs: pulled.documents,
                                beforeDocIds: docIdsBeforeMerge,
                                tasksBefore: tasksBeforeMerge,
                                mayAffectTasks: mayAffectTasks
                            )
                        }
                    }
                } else {
                    cleanNotModified = true
                    SyncDiagnosticLogger.shared.log("PULL", "id=\(syncId) 304 Not Modified")
                }
            } else {
                SyncDiagnosticLogger.shared.log(
                    "SYNC",
                    "FAST_PUSH id=\(syncId) dev=\(deviceId.prefix(8)) dirty=\(localDirtyBeforePull.count)"
                )
            }

            // Step 2: Re-merge any newly dirtied docs accumulated during pull, then snapshot versions before pushing
            pendingIds.formUnion(dirtyDocumentIds)
            pendingIds.subtract(deletedRemoteIds)
            pendingIds.subtract(privacyExcludedDocumentIDs)
            let pushedVersions = Dictionary(uniqueKeysWithValues: pendingIds.map { ($0, dirtyDocumentVersions[$0] ?? 0) })
            let dtos = await buildSyncDTOsOffMain(for: pendingIds)
            var conflictIds: Set<String> = []
            if !dtos.isEmpty {
                let deviceId = self.deviceId
                // Chunk syncPush batches to <= 5.5 MiB so offline multi-photo Pinboard batches never exceed RoweServer's 10 MiB limit.
                let maxBatchBytes = 5_500_000
                var batches: [[SyncDocumentDTO]] = []
                var currentBatch: [SyncDocumentDTO] = []
                var currentBytes = 0
                for dto in dtos {
                    let estBytes = (dto.payloadJson?.utf8.count ?? 0) + (dto.encryptedPayload?.utf8.count ?? 0) + 512
                    if !currentBatch.isEmpty && currentBytes + estBytes > maxBatchBytes {
                        batches.append(currentBatch)
                        currentBatch = [dto]
                        currentBytes = estBytes
                    } else {
                        currentBatch.append(dto)
                        currentBytes += estBytes
                    }
                }
                if !currentBatch.isEmpty { batches.append(currentBatch) }

                var latestServerTime = pulledServerTime
                var allFastPushBatchesWatermarkSafe = usePushOnlyFastPath
                var fastPushSinceMs: Int64? = usePushOnlyFastPath ? lastSyncServerTimeMs : nil
                for (batchIdx, batch) in batches.enumerated() {
                    if SyncDiagnosticLogger.shared.isEnabled {
                        let idsList = batch.prefix(8).map { String($0.id.prefix(8)) }.joined(separator: ",")
                        SyncDiagnosticLogger.shared.log("PUSH", "id=\(syncId) batch=\(batchIdx + 1)/\(batches.count) count=\(batch.count) fast=\(usePushOnlyFastPath) docs=[\(idsList)]")
                    }
                    let batchSinceMs = fastPushSinceMs
                    guard requestedGeneration == voiceOwnerGeneration, batch.allSatisfy({ !isPrivateID($0.id) }) else { return }
                    let pushed = try await withAuthorizedSession { sess in
                        guard Self.achievementScope(sess) == requestedScope else { throw BackendError.unauthorized }
                        return try await self.backendClient.syncPush(
                            serverURL: sess.serverURL,
                            accessToken: sess.accessToken,
                            documents: batch,
                            deviceId: deviceId,
                            sinceMs: batchSinceMs,
                            fastPush: usePushOnlyFastPath,
                            compactAck: true
                        )
                    }
                    // Update local version & server updatedAt only if the user hasn't edited this doc while push was in flight.
                    guard requestedGeneration == voiceOwnerGeneration else { return }
                    for serverDoc in pushed.documents where !isPrivateID(serverDoc.id) {
                        cloudOwnerByID[serverDoc.id] = requestedScope
                        neverCloudIDs.remove(serverDoc.id)
                        if serverDoc.version > 0 {
                            lastServerVersionByDoc[serverDoc.id] = serverDoc.version
                        }
                        if let serverUpdated = serverDoc.updatedAt {
                            lastServerUpdatedAtByDoc[serverDoc.id] = serverUpdated
                            if let idx = documentIndex(for: serverDoc.id) {
                                let prevLocalUpd = documents[idx].updatedAt
                                let editedInFlight = (dirtyDocumentVersions[serverDoc.id] ?? 0) != pushedVersions[serverDoc.id]
                                if editedInFlight {
                                    documents[idx].updatedAt = max(prevLocalUpd, serverUpdated)
                                } else {
                                    documents[idx].updatedAt = serverUpdated
                                }
                                if SyncDiagnosticLogger.shared.isEnabled {
                                    let skewMs = Int((serverUpdated.timeIntervalSince(prevLocalUpd) * 1000).rounded())
                                    SyncDiagnosticLogger.shared.log(
                                        "PUSH_ACK",
                                        "id=\(syncId) doc=\(serverDoc.id.prefix(8)) ver=\(serverDoc.version) inFlight=\(editedInFlight) srvUpd=\(SyncDiagnosticLogger.isoMs(serverUpdated)) deltaMs=\(skewMs)"
                                    )
                                }
                            }
                        }
                    }

                    // Handle OCC conflicts without clobbering remote edits: CRDT-merge server version locally and queue follow-up push!
                    if let conflicts = pushed.conflicts, !conflicts.isEmpty {
                        allFastPushBatchesWatermarkSafe = false
                        let predecodedConflicts = await decodeSyncEnvelopesOffMain(for: conflicts)
                        let docIdsBeforeMerge = Set(documents.map(\.id))
                        let mayAffectTasks = conflicts.contains(where: { isLikelyTaskRemoteDoc($0) })
                        let tasksBefore = mayAffectTasks ? allTasks().map(\.block) : []
                        let mergedConflicts = mergeRemoteDocuments(conflicts, localDirtyIds: pendingIds.union(dirtyDocumentIds), forceFullPull: false, predecodedEnvelopes: predecodedConflicts, achievementOwnerScope: requestedScope)
                        for c in conflicts where !isPrivateID(c.id) {
                            conflictIds.insert(c.id)
                            dirtyDocumentIds.insert(c.id)
                            dirtyDocumentVersions[c.id, default: 0] &+= 1
                        }
                        needsFollowUpSync = true
                        reindexDocumentsIncrementally(changedIds: Set(conflicts.map(\.id)), deletedIds: [])
                        if mergedConflicts {
                            emitDownsyncWave(
                                remoteDocs: conflicts,
                                beforeDocIds: docIdsBeforeMerge,
                                tasksBefore: tasksBefore,
                                mayAffectTasks: mayAffectTasks
                            )
                        }
                        SyncDiagnosticLogger.shared.log("SYNC", "id=\(syncId) OCC_CONFLICT count=\(conflicts.count) -> CRDT merged & queued re-push")
                    }

                    // Merge any unseen remote updates piggybacked in the 1-RTT fast-push response!
                    if let remoteUpdates = pushed.remoteUpdates, !remoteUpdates.isEmpty {
                        let predecodedUpdates = await decodeSyncEnvelopesOffMain(for: remoteUpdates)
                        let docIdsBeforeMerge = Set(documents.map(\.id))
                        let mayAffectTasks = remoteUpdates.contains(where: { isLikelyTaskRemoteDoc($0) })
                        let tasksBefore = mayAffectTasks ? allTasks().map(\.block) : []
                        let mergedRemote = mergeRemoteDocuments(remoteUpdates, localDirtyIds: dirtyDocumentIds, forceFullPull: false, predecodedEnvelopes: predecodedUpdates, achievementOwnerScope: requestedScope)
                        if mergedRemote {
                            let delIds = Set(remoteUpdates.filter { $0.deletedAt != nil }.map(\.id))
                            let updIds = Set(remoteUpdates.map(\.id)).subtracting(delIds)
                            reindexDocumentsIncrementally(changedIds: updIds, deletedIds: delIds)
                            emitDownsyncWave(
                                remoteDocs: remoteUpdates,
                                beforeDocIds: docIdsBeforeMerge,
                                tasksBefore: tasksBefore,
                                mayAffectTasks: mayAffectTasks
                            )
                        }
                    }

                    if usePushOnlyFastPath {
                        if pushed.watermarkSafe == true {
                            fastPushSinceMs = pushed.serverTime
                        } else {
                            allFastPushBatchesWatermarkSafe = false
                            fastPushSinceMs = nil
                            if pushed.hasMoreRemoteChanges == true {
                                needsFollowUpSync = true
                                needsFollowUpPull = true
                            }
                        }
                    }
                    latestServerTime = max(latestServerTime, pushed.serverTime)
                }

                lastPullETag = nil
                if !usePushOnlyFastPath || allFastPushBatchesWatermarkSafe {
                    lastSyncServerTimeMs = max(lastSyncServerTimeMs, latestServerTime)
                }
                syncPulseDirection = .sent
                syncPulseId = UUID()
            } else {
                lastSyncServerTimeMs = max(lastSyncServerTimeMs, pulledServerTime)
            }

            if forceFullPull || isFirstFullSync || (pullRequested && achievementSyncError != nil) {
                scheduleAchievementSync()
            }
            let shouldCheckVault = forceFullPull || self.vaultEnvelope == nil
            let shouldSyncConnections = forceFullPull || !self.connections.allSatisfy(\.isSyncedWithServer)
            if shouldCheckVault || forceFullPull || shouldSyncConnections {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if shouldCheckVault,
                       let remoteVault = try? await self.withAuthorizedSession({ sess in
                           try await self.backendClient.getVault(serverURL: sess.serverURL, accessToken: sess.accessToken)
                       }) {
                        guard self.achievementScope == requestedScope else { return }
                        if self.vaultEnvelope != remoteVault {
                            self.vaultEnvelope = remoteVault
                            self.schedulePersistence()
                        }
                    }
                    if forceFullPull && self.focusBehavior.isEnabled {
                        await self.pullFocusStateFromBackend()
                    }
                    if shouldSyncConnections {
                        await self.syncConnectionsAndFoldersFromBackend()
                    }
                }
            }

            // Only clear dirty flags for docs that were NOT OCC-conflicted and whose version did not advance while push was in flight
            for id in pendingIds where !conflictIds.contains(id) {
                if (dirtyDocumentVersions[id] ?? 0) == pushedVersions[id] {
                    dirtyDocumentIds.remove(id)
                } else {
                    needsFollowUpSync = true
                    SyncDiagnosticLogger.shared.log(
                        "SYNC",
                        "id=\(syncId) inFlightEdit doc=\(id.prefix(8)) pushedVer=\(pushedVersions[id] ?? 0) currentVer=\(dirtyDocumentVersions[id] ?? 0)"
                    )
                }
            }
            dirtyDocumentIds.subtract(deletedRemoteIds)
            firstDirtyAt = dirtyDocumentIds.isEmpty ? nil : Date()
            consecutiveSyncFailures = 0
            let now = Date()
            lastSuccessfulSyncAt = now
            lastSyncStatusMessage = "Synced at \(now.formatted(date: .omitted, time: .shortened))"
            SyncDiagnosticLogger.shared.log(
                "SYNC",
                "DONE id=\(syncId) newWatermarkMs=\(lastSyncServerTimeMs) remainingDirty=\(dirtyDocumentIds.count) followUp=\(needsFollowUpSync)"
            )
            // A clean HTTP 304 only changes the transient status label. It must not
            // re-seal, serialize and atomically replace the entire workspace file.
            // Coalesce through schedulePersistence so we never double-save or encrypt vault docs on @MainActor.
            if !cleanNotModified || hadDeletes || !pendingIds.isEmpty || startingWatermark != lastSyncServerTimeMs {
                schedulePersistence(debounceMs: 250)
            }
        } catch BackendError.unauthorized {
            consecutiveSyncFailures = 0
            lastSyncStatusMessage = "Session expired — please sign in again"
            SyncDiagnosticLogger.shared.log("ERROR", "id=\(syncId) unauthorized")
        } catch {
            consecutiveSyncFailures += 1
            let backoffSecs = min(30.0, 2.0 * pow(2.0, Double(consecutiveSyncFailures - 1)))
            SyncDiagnosticLogger.shared.log("ERROR", "id=\(syncId) fail#\(consecutiveSyncFailures) backoff=\(Int(backoffSecs))s err=\(error.localizedDescription)")
            if case BackendError.serverError(let msg) = error {
                lastSyncStatusMessage = "Sync error (\(msg)) · retrying in \(Int(backoffSecs))s"
            } else {
                lastSyncStatusMessage = "Offline · retrying in \(Int(backoffSecs))s"
            }
            delayedCloudSync.schedule(afterNanoseconds: UInt64(backoffSecs * 1_000_000_000)) { [weak self] in
                guard let self, self.isSignedIn else { return }
                await self.syncWithBackend(forceFullPull: forceFullPull)
            }
        }
    }

    private func emitDownsyncWave(
        remoteDocs: [SyncDocumentDTO],
        beforeDocIds: Set<String>,
        tasksBefore: [Block],
        mayAffectTasks: Bool
    ) {
        let touchedIds = Set(remoteDocs.map(\.id))
        downsyncedDocIds = touchedIds
        downsyncedAddedDocIds = touchedIds.subtracting(beforeDocIds)
        downsyncedPinIds = Set(remoteDocs.compactMap { dto in
            if dto.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix) || document(for: dto.id)?.isPinboardItem == true {
                return dto.id
            }
            return nil
        })
        downsyncedHabitIds = Set(remoteDocs.compactMap { dto in
            if dto.id.hasPrefix(RoweDocument.habitDocumentIdPrefix) || document(for: dto.id)?.isHabitCard == true {
                return dto.id
            }
            return nil
        })
        if mayAffectTasks {
            let delta = Self.computeDetailedTaskSyncDelta(before: tasksBefore, after: allTasks().map(\.block))
            downsyncedTaskIds = delta.addedOrUpdated
            downsyncedAddedTaskIds = delta.added
            downsyncedStateChangedTaskIds = delta.stateChanged
            downsyncedDeletedTaskIds = delta.deleted
        } else {
            downsyncedTaskIds = []
            downsyncedAddedTaskIds = []
            downsyncedStateChangedTaskIds = []
            downsyncedDeletedTaskIds = []
        }
        downsyncWaveId = UUID()
    }

    public static func taskSyncFingerprint(for block: Block) -> String {
        let state = block.task?.state.rawValue ?? 0
        let sched = block.task?.scheduleDate.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "none"
        let deadline = block.task?.deadlineDate.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "none"
        let repeatFreq = block.task?.repeatRule?.frequency.rawValue ?? "none"
        let repeatEnd = block.task?.repeatRule?.endDate.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "none"
        let pinned = (block.task?.isPinned ?? false) ? "1" : "0"
        let autoPin = block.task?.autoPinWithinDays.map(String.init) ?? "none"
        let source = block.task?.source?.rawValue ?? "manual"
        let course = block.task?.courseName ?? ""
        let imgCount = block.task?.attachedImagesBase64.count ?? 0
        let notes = block.task?.notes ?? ""
        let order = block.sortOrder.map { String(format: "%.6f", $0) } ?? "nil"
        return "\(block.content)|\(state)|\(sched)|\(deadline)|\(repeatFreq)|\(repeatEnd)|\(pinned)|\(autoPin)|\(source)|\(course)|\(imgCount)|\(notes)|\(order)"
    }

    public static func computeTaskSyncDelta(before: [Block], after: [Block]) -> (addedOrUpdated: Set<String>, deleted: Set<String>) {
        let detailed = computeDetailedTaskSyncDelta(before: before, after: after)
        return (detailed.addedOrUpdated, detailed.deleted)
    }

    public static func computeDetailedTaskSyncDelta(before: [Block], after: [Block]) -> (added: Set<String>, stateChanged: Set<String>, addedOrUpdated: Set<String>, deleted: Set<String>) {
        let beforeBlocks = Dictionary(before.filter(\.isTask).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let afterBlocks = Dictionary(after.filter(\.isTask).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var added: Set<String> = []
        var stateChanged: Set<String> = []
        var addedOrUpdated: Set<String> = []
        for (id, afterBlock) in afterBlocks {
            if let beforeBlock = beforeBlocks[id] {
                let beforeState = beforeBlock.task?.state ?? .pending
                let afterState = afterBlock.task?.state ?? .pending
                if beforeState != afterState {
                    stateChanged.insert(id)
                }
                if taskSyncFingerprint(for: beforeBlock) != taskSyncFingerprint(for: afterBlock) {
                    addedOrUpdated.insert(id)
                }
            } else {
                added.insert(id)
                addedOrUpdated.insert(id)
            }
        }
        let deleted = Set(beforeBlocks.keys).subtracting(afterBlocks.keys)
        return (added, stateChanged, addedOrUpdated, deleted)
    }

    @discardableResult
    internal func mergeRemoteDocuments(
        _ remoteDocs: [SyncDocumentDTO],
        localDirtyIds: Set<String>,
        forceFullPull: Bool = false,
        predecodedEnvelopes: [String: SyncDocumentPayloadEnvelope]? = nil,
        achievementOwnerScope: String? = nil
    ) -> Bool {
        // Previously retained A documents are not evidence for B, even if main sync
        // re-uploads them and the server echoes them. Only backfill genuinely new downloads.
        let unseenRemoteIDs = Set(remoteDocs.lazy.filter {
            $0.deletedAt == nil && !self.knownAchievementDocumentIDs.contains($0.id) && self.document(for: $0.id) == nil
        }.map(\.id))
        let decoder: JSONDecoder? = predecodedEnvelopes == nil ? Self.makeFractionalISO8601Decoder() : nil
        var mergedAny = false
        if let achievementOwnerScope, achievementOwnerScope != achievementScope { return false }
        var mergedTaskOrSeedDoc = false
        for r in remoteDocs {
            if r.offlinePurged == true {
                if offlineRecords[r.id] == nil, retiredOfflineIDs[r.id] == nil {
                    retiredOfflineIDs[r.id] = offlineOwner
                    documents.removeAll { $0.id == r.id }
                    sharedDocuments.removeAll { $0.documentId == r.id || $0.id == r.id }
                    dirtyDocumentIds.remove(r.id)
                    pendingRemoteDeleteIds.remove(r.id)
                    clearOfflineDerived(r.id)
                    tickPrivacy()
                    let id = r.id
                    Task { await searchIndex.setPrivacyExcludedIDs([id]) }
                    if currentDestination == .document(id) { navigate(to: .allDocs) }
                    mergedAny = true
                }
                continue
            }
            guard !isPrivateID(r.id) else { continue }
            if authSession != nil { cloudOwnerByID[r.id] = offlineOwner; neverCloudIDs.remove(r.id) }
            if r.version > 0 {
                lastServerVersionByDoc[r.id] = r.version
            }
            // Respect server tombstones and queued local permanent deletes so deleted docs never resurrect.
            if r.deletedAt != nil || pendingRemoteDeleteIds.contains(r.id) {
                let existed = documents.contains(where: { $0.id == r.id })
                documents.removeAll(where: { $0.id == r.id })
                dirtyDocumentIds.remove(r.id)
                if case .document(let currentId) = currentDestination, currentId == r.id {
                    navigate(to: .allDocs)
                }
                if existed { mergedAny = true }
                continue
            }
            if let idx = documentIndex(for: r.id) {
                let remoteUpdated = r.updatedAt ?? Date.distantPast
                let localDoc = documents[idx]
                let isLocalDirty = localDirtyIds.contains(r.id)

                // Skip exact echoes of our own recent pushes returned by the overlap pull window,
                // EXCEPT on an explicit full pull (⌘R / Sync Now) which must always reconcile CRDT state.
                if !forceFullPull,
                   let knownServerTs = lastServerUpdatedAtByDoc[r.id],
                   abs(knownServerTs.timeIntervalSince(remoteUpdated)) < 0.002 {
                    SyncDiagnosticLogger.shared.log(
                        "MERGE",
                        "ECHO_SKIP doc=\(r.id.prefix(8)) ts=\(SyncDiagnosticLogger.isoMs(remoteUpdated)) localDirty=\(isLocalDirty)"
                    )
                    continue
                }
                let prevKnownServerTs = lastServerUpdatedAtByDoc[r.id]

                var decodedEnv: SyncDocumentPayloadEnvelope? = nil
                if !r.isLocked {
                    if let pre = predecodedEnvelopes?[r.id] {
                        decodedEnv = pre
                    } else if let dec = decoder ?? Optional(Self.makeFractionalISO8601Decoder()) {
                        decodedEnv = decodeSyncPayload(from: r.payloadJson, decoder: dec)
                    }
                }
                let decodedRemoteBlocks = decodedEnv?.blocks
                let decodedRemoteStyle = decodedEnv?.style

                if r.id == RoweDocument.preferencesDocumentId {
                    if let rTs = r.updatedAt {
                        lastServerUpdatedAtByDoc[r.id] = rTs
                    }
                    if let remoteBlocks = decodedRemoteBlocks, (!isLocalDirty || remoteUpdated > localDoc.updatedAt) {
                        documents[idx].blocks = remoteBlocks
                        documents[idx].isTrashed = false
                        documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                        if applySyncedPreferences(from: remoteBlocks) {
                            mergedAny = true
                        }
                    }
                    continue
                }

                let isTaskContainer = localDoc.isHiddenTaskDocument || r.id.hasPrefix(RoweDocument.taskDayDocumentIdPrefix)
                    || r.title == "Tasks Inbox"
                    || localDoc.blocks.contains(where: \.isTaskOrTombstone)
                    || (decodedRemoteBlocks?.contains(where: \.isTaskOrTombstone) ?? false)

                if let rTs = r.updatedAt {
                    lastServerUpdatedAtByDoc[r.id] = rTs
                }

                if isTaskContainer && !r.isLocked, let remoteBlocks = decodedRemoteBlocks {
                    // True per-task CRDT merge: NEVER fork Tasks Inbox into (Sync Conflict) and NEVER drop tasks
                    // created or edited on either device. Each block resolves by newest updatedAt + tombstones.
                    let merged = Self.mergeTaskBlocksCRDT(local: localDoc.blocks, remote: remoteBlocks, documentId: localDoc.id)
                    let blocksChanged = (merged != localDoc.blocks)
                    documents[idx].blocks = merged
                    documents[idx].encryptedPayload = nil
                    documents[idx].title = r.title.isEmpty ? localDoc.title : r.title
                    documents[idx].folderId = (r.folderId?.isEmpty == false) ? r.folderId : localDoc.folderId
                    documents[idx].isStarred = r.isStarred || localDoc.isStarred
                    documents[idx].isTrashed = r.isTrashed
                    documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                    if merged != remoteBlocks {
                        // Local device contributed newer/additional tasks or tombstones — push merged union back.
                        dirtyDocumentIds.insert(localDoc.id)
                        dirtyDocumentVersions[localDoc.id, default: 0] &+= 1
                    }
                    if blocksChanged {
                        mergedAny = true
                        mergedTaskOrSeedDoc = true
                    }
                    continue
                }

                let isPinContainer = localDoc.isPinboardItem
                    || r.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix)
                    || (decodedEnv?.isPinboardItem == true)

                if isPinContainer && !r.isLocked {
                    // Never fork Pinboard items into (Sync Conflict) documents — merge metadata cleanly by LWW + tag union.
                    documents[idx].isPinboardItem = true
                    let newTrashed = remoteUpdated >= localDoc.updatedAt ? r.isTrashed : localDoc.isTrashed
                    let newStarred = r.isStarred || localDoc.isStarred
                    var pinChanged = (newTrashed != localDoc.isTrashed) || (newStarred != localDoc.isStarred)
                    documents[idx].isTrashed = newTrashed
                    documents[idx].isStarred = newStarred
                    if let remotePin = decodedEnv?.pinMetadata {
                        let mergedPin: PinMetadata
                        if let localPin = localDoc.pinMetadata {
                            let mergedManual = PinMetadata.normalizeTagList(remotePin.manualTags + localPin.manualTags)
                            let mergedDismissed = PinMetadata.normalizeTagList(remotePin.dismissedAutoTags + localPin.dismissedAutoTags)
                            let mergedAuto = PinMetadata.normalizeTagList(remotePin.autoTags + localPin.autoTags).filter { !mergedDismissed.contains($0) }
                            if remoteUpdated > localDoc.updatedAt {
                                var next = remotePin
                                next.manualTags = mergedManual
                                next.dismissedAutoTags = mergedDismissed
                                next.autoTags = mergedAuto
                                if next.extractedOCRText == nil { next.extractedOCRText = localPin.extractedOCRText }
                                if let rLink = remotePin.link, let lLink = localPin.link {
                                    next.link = PinLinkMetadata.merged(local: lLink, remote: rLink, preferRemote: true)
                                } else if next.link == nil {
                                    next.link = localPin.link
                                }
                                mergedPin = next
                            } else {
                                var next = localPin
                                next.manualTags = mergedManual
                                next.dismissedAutoTags = mergedDismissed
                                next.autoTags = mergedAuto
                                if next.extractedOCRText == nil { next.extractedOCRText = remotePin.extractedOCRText }
                                if let lLink = localPin.link, let rLink = remotePin.link {
                                    next.link = PinLinkMetadata.merged(local: lLink, remote: rLink, preferRemote: false)
                                } else if next.link == nil {
                                    next.link = remotePin.link
                                }
                                mergedPin = next
                            }
                        } else {
                            mergedPin = remotePin
                        }
                        if mergedPin != localDoc.pinMetadata {
                            pinChanged = true
                        }
                        documents[idx].pinMetadata = mergedPin
                        let newTitle = mergedPin.displayTitle
                        if newTitle != localDoc.title {
                            documents[idx].title = newTitle
                            pinChanged = true
                        }
                        if mergedPin != remotePin || newTrashed != r.isTrashed || newStarred != r.isStarred {
                            dirtyDocumentIds.insert(localDoc.id)
                            dirtyDocumentVersions[localDoc.id, default: 0] &+= 1
                        }
                    }
                    documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                    if pinChanged { mergedAny = true }
                    continue
                }

                let isHabitContainer = localDoc.isHabitCard
                    || r.id.hasPrefix(RoweDocument.habitDocumentIdPrefix)
                    || (decodedEnv?.isHabitCard == true)

                if isHabitContainer && !r.isLocked {
                    // Merge Habit Cards conflict-free: definition LWW + per-date log CRDT merge.
                    documents[idx].isHabitCard = true
                    let newTrashed = remoteUpdated >= localDoc.updatedAt ? r.isTrashed : localDoc.isTrashed
                    var habitChanged = (newTrashed != localDoc.isTrashed)
                    documents[idx].isTrashed = newTrashed
                    if let remoteHabit = decodedEnv?.habitMetadata {
                        let mergedHabit: HabitMetadata
                        if let localHabit = localDoc.habitMetadata {
                            mergedHabit = HabitMetadata.merge(
                                local: localHabit,
                                remote: remoteHabit,
                                localDocUpdatedAt: localDoc.updatedAt,
                                remoteDocUpdatedAt: remoteUpdated
                            )
                        } else {
                            mergedHabit = remoteHabit
                        }
                        if mergedHabit != localDoc.habitMetadata {
                            habitChanged = true
                        }
                        documents[idx].habitMetadata = mergedHabit
                        let newTitle = mergedHabit.displayTitle
                        if newTitle != localDoc.title {
                            documents[idx].title = newTitle
                            habitChanged = true
                        }
                        if mergedHabit != remoteHabit || newTrashed != r.isTrashed {
                            dirtyDocumentIds.insert(localDoc.id)
                            dirtyDocumentVersions[localDoc.id, default: 0] &+= 1
                        }
                    }
                    documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                    if habitChanged { mergedAny = true }
                    continue
                }

                // Class documents merge conflict-free by block ID + recency so daily page stamps,
                // card style tweaks, and multi-device lecture notes never spawn "(Sync Conflict)" copies.
                let isClassContainer = localDoc.isClassDocument || (decodedEnv?.isClassDocument == true)
                if isClassContainer && !r.isLocked, let remoteBlocks = decodedRemoteBlocks {
                    let remoteIsNewer = remoteUpdated > localDoc.updatedAt
                    let merged = Self.mergeClassBlocks(
                        local: localDoc.blocks,
                        remote: remoteBlocks,
                        documentId: localDoc.id,
                        remoteIsNewer: remoteIsNewer
                    )
                    let blocksChanged = (merged != localDoc.blocks)
                    documents[idx].blocks = merged
                    documents[idx].encryptedPayload = nil
                    documents[idx].isClassDocument = true
                    if remoteIsNewer {
                        if !r.title.isEmpty { documents[idx].title = r.title }
                        if let remoteStyle = decodedRemoteStyle { documents[idx].style = remoteStyle }
                        if let remoteCard = decodedEnv?.classCardStyle { documents[idx].classCardStyle = remoteCard }
                    } else {
                        if documents[idx].classCardStyle == nil, let remoteCard = decodedEnv?.classCardStyle {
                            documents[idx].classCardStyle = remoteCard
                        }
                    }
                    if let remoteKey = decodedEnv?.lastClassPageDateKey {
                        if let localKey = localDoc.lastClassPageDateKey {
                            documents[idx].lastClassPageDateKey = max(localKey, remoteKey)
                        } else {
                            documents[idx].lastClassPageDateKey = remoteKey
                        }
                    }
                    documents[idx].folderId = (r.folderId?.isEmpty == false) ? r.folderId : localDoc.folderId
                    documents[idx].isStarred = r.isStarred || localDoc.isStarred
                    documents[idx].isTrashed = r.isTrashed
                    documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                    if merged != remoteBlocks {
                        dirtyDocumentIds.insert(localDoc.id)
                        dirtyDocumentVersions[localDoc.id, default: 0] &+= 1
                    }
                    if blocksChanged || remoteIsNewer { mergedAny = true }
                    continue
                }

                let bothEdited = isLocalDirty && remoteUpdated > localDoc.updatedAt
                if bothEdited {
                    if !r.isLocked && !localDoc.isLocked, let remoteBlocks = decodedRemoteBlocks {
                        let sameBlocks = Self.blocksHaveSameContent(localDoc.blocks, remoteBlocks)
                        let sameTitle = r.title == localDoc.title
                        let sameStyle = (decodedRemoteStyle == nil || decodedRemoteStyle == localDoc.style)
                        if sameBlocks && sameTitle && sameStyle {
                            documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                            SyncDiagnosticLogger.shared.log(
                                "MERGE",
                                "CONFLICT_DEDUP doc=\(r.id.prefix(8)) title=\"\(localDoc.displayTitle.prefix(28))\" localUpd=\(SyncDiagnosticLogger.isoMs(localDoc.updatedAt)) remoteUpd=\(SyncDiagnosticLogger.isoMs(remoteUpdated))"
                            )
                            continue
                        }
                        // Conflict-free block-level CRDT merge for all unlocked documents:
                        // resolves matching block IDs by newest updatedAt and preserves unique blocks from
                        // both devices without ever spawning "(Sync Conflict)" duplicate documents.
                        let merged = Self.mergeDocumentBlocks(
                            local: localDoc.blocks,
                            remote: remoteBlocks,
                            documentId: localDoc.id,
                            remoteIsNewer: true
                        )
                        let blocksChanged = !Self.blocksHaveSameContent(merged, localDoc.blocks)
                        documents[idx].blocks = merged
                        documents[idx].encryptedPayload = nil
                        if !r.title.isEmpty { documents[idx].title = r.title }
                        if let remoteStyle = decodedRemoteStyle { documents[idx].style = remoteStyle }
                        documents[idx].folderId = (r.folderId?.isEmpty == false) ? r.folderId : localDoc.folderId
                        documents[idx].isStarred = r.isStarred || localDoc.isStarred
                        documents[idx].isTrashed = r.isTrashed
                        documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                        if !Self.blocksHaveSameContent(merged, remoteBlocks) {
                            dirtyDocumentIds.insert(localDoc.id)
                            dirtyDocumentVersions[localDoc.id, default: 0] &+= 1
                        } else {
                            dirtyDocumentIds.remove(localDoc.id)
                        }
                        if SyncDiagnosticLogger.shared.isEnabled {
                            SyncDiagnosticLogger.shared.log(
                                "MERGE",
                                "BLOCK_CRDT_MERGE doc=\(r.id.prefix(8)) title=\"\(localDoc.displayTitle.prefix(28))\" localBlocks=\(localDoc.blocks.count) remoteBlocks=\(remoteBlocks.count) mergedBlocks=\(merged.count)"
                            )
                        }
                        if blocksChanged || !sameTitle || !sameStyle { mergedAny = true }
                        continue
                    }

                    // Locked/encrypted documents cannot be block-merged on plaintext — only fork if ciphertext truly diverged.
                    let sameCiphertext = (r.encryptedPayload == localDoc.encryptedPayload) && (r.title == localDoc.title)
                    if sameCiphertext {
                        documents[idx].updatedAt = max(localDoc.updatedAt, remoteUpdated)
                        continue
                    }
                    let baseTitle = Self.strippingSyncConflictSuffix(r.title.isEmpty ? localDoc.displayTitle : r.title)
                    let conflictDoc = RoweDocument(
                        id: UUID().uuidString,
                        spaceId: localDoc.spaceId,
                        folderId: localDoc.folderId,
                        title: "\(baseTitle) (Sync Conflict)",
                        blocks: decodedRemoteBlocks ?? [],
                        style: decodedRemoteStyle ?? localDoc.style,
                        isClassDocument: decodedEnv?.isClassDocument ?? localDoc.isClassDocument,
                        lastClassPageDateKey: decodedEnv?.lastClassPageDateKey ?? localDoc.lastClassPageDateKey,
                        classCardStyle: decodedEnv?.classCardStyle ?? localDoc.classCardStyle,
                        isLocked: r.isLocked,
                        encryptedPayload: r.isLocked ? r.encryptedPayload : nil,
                        authorName: space.authorName,
                        updatedAt: remoteUpdated
                    )
                    if SyncDiagnosticLogger.shared.isEnabled {
                        let deltaMs = Int((remoteUpdated.timeIntervalSince(localDoc.updatedAt) * 1000).rounded())
                        SyncDiagnosticLogger.shared.log(
                            "CONFLICT",
                            "FORK_LOCKED doc=\(r.id.prefix(8)) conflictId=\(conflictDoc.id.prefix(8)) title=\"\(baseTitle.prefix(28))\" deltaMs=\(deltaMs) prevKnownSrv=\(SyncDiagnosticLogger.isoMs(prevKnownServerTs))"
                        )
                    }
                    documents.insert(conflictDoc, at: 0)
                    mergedAny = true
                } else if !isLocalDirty || remoteUpdated > localDoc.updatedAt {
                    if SyncDiagnosticLogger.shared.isEnabled {
                        let deltaMs = Int((remoteUpdated.timeIntervalSince(localDoc.updatedAt) * 1000).rounded())
                        SyncDiagnosticLogger.shared.log(
                            "MERGE",
                            "OVERWRITE doc=\(r.id.prefix(8)) title=\"\(r.title.prefix(28))\" localDirty=\(isLocalDirty) localUpd=\(SyncDiagnosticLogger.isoMs(localDoc.updatedAt)) remoteUpd=\(SyncDiagnosticLogger.isoMs(remoteUpdated)) deltaMs=\(deltaMs) prevKnownSrv=\(SyncDiagnosticLogger.isoMs(prevKnownServerTs))"
                        )
                    }
                    documents[idx].title = r.title
                    documents[idx].folderId = (r.folderId?.isEmpty == false) ? r.folderId : nil
                    documents[idx].isLocked = r.isLocked
                    documents[idx].isStarred = r.isStarred
                    documents[idx].isTrashed = r.isTrashed
                    documents[idx].updatedAt = remoteUpdated
                    if let remoteStyle = decodedRemoteStyle {
                        documents[idx].style = remoteStyle
                    }
                    if let remoteEnv = decodedEnv {
                        documents[idx].isClassDocument = remoteEnv.isClassDocument ?? false
                        documents[idx].lastClassPageDateKey = remoteEnv.lastClassPageDateKey
                        documents[idx].classCardStyle = remoteEnv.classCardStyle
                        if remoteEnv.isPinboardItem == true || r.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix) {
                            documents[idx].isPinboardItem = true
                            if var remotePin = remoteEnv.pinMetadata {
                                if let localPin = localDoc.pinMetadata {
                                    remotePin.manualTags = PinMetadata.normalizeTagList(remotePin.manualTags + localPin.manualTags)
                                    remotePin.dismissedAutoTags = PinMetadata.normalizeTagList(remotePin.dismissedAutoTags + localPin.dismissedAutoTags)
                                    if let rLink = remotePin.link, let lLink = localPin.link {
                                        remotePin.link = PinLinkMetadata.merged(local: lLink, remote: rLink, preferRemote: true)
                                    } else if remotePin.link == nil {
                                        remotePin.link = localPin.link
                                    }
                                }
                                documents[idx].pinMetadata = remotePin
                            }
                        }
                        if remoteEnv.isHabitCard == true || r.id.hasPrefix(RoweDocument.habitDocumentIdPrefix) {
                            documents[idx].isHabitCard = true
                            if let remoteHabit = remoteEnv.habitMetadata {
                                if let localHabit = localDoc.habitMetadata {
                                    documents[idx].habitMetadata = HabitMetadata.merge(
                                        local: localHabit,
                                        remote: remoteHabit,
                                        localDocUpdatedAt: localDoc.updatedAt,
                                        remoteDocUpdatedAt: remoteUpdated
                                    )
                                } else {
                                    documents[idx].habitMetadata = remoteHabit
                                }
                            }
                        }
                        if let remoteParentDocId = remoteEnv.parentDocumentId {
                            documents[idx].parentDocumentId = remoteParentDocId
                        }
                        if let remoteParentBlockId = remoteEnv.parentBlockId {
                            documents[idx].parentBlockId = remoteParentBlockId
                        }
                        if let remoteExtId = remoteEnv.externalSourceId {
                            documents[idx].externalSourceId = remoteExtId
                        }
                    }
                    if r.isLocked {
                        documents[idx].encryptedPayload = r.encryptedPayload
                        if !unlockedDocumentIds.contains(r.id) {
                            documents[idx].blocks = []
                        }
                    } else if let decoded = decodedRemoteBlocks {
                        documents[idx].blocks = decoded
                        documents[idx].encryptedPayload = nil
                    }
                    mergedAny = true
                } else if SyncDiagnosticLogger.shared.isEnabled {
                    let deltaMs = Int((remoteUpdated.timeIntervalSince(localDoc.updatedAt) * 1000).rounded())
                    SyncDiagnosticLogger.shared.log(
                        "MERGE",
                        "SKIP_OLDER_REMOTE doc=\(r.id.prefix(8)) title=\"\(r.title.prefix(28))\" localDirty=\(isLocalDirty) localUpd=\(SyncDiagnosticLogger.isoMs(localDoc.updatedAt)) remoteUpd=\(SyncDiagnosticLogger.isoMs(remoteUpdated)) deltaMs=\(deltaMs)"
                    )
                }
            } else {
                var decodedEnv: SyncDocumentPayloadEnvelope? = nil
                if !r.isLocked {
                    if let pre = predecodedEnvelopes?[r.id] {
                        decodedEnv = pre
                    } else if let dec = decoder ?? Optional(Self.makeFractionalISO8601Decoder()) {
                        decodedEnv = decodeSyncPayload(from: r.payloadJson, decoder: dec)
                    }
                }
                let newDoc = RoweDocument(
                    id: r.id,
                    spaceId: r.spaceId.isEmpty ? space.id : r.spaceId,
                    folderId: (r.folderId?.isEmpty == false) ? r.folderId : nil,
                    title: r.title,
                    blocks: decodedEnv?.blocks ?? [],
                    style: decodedEnv?.style ?? DocumentStyle(),
                    isStarred: r.isStarred,
                    isClassDocument: decodedEnv?.isClassDocument ?? false,
                    lastClassPageDateKey: decodedEnv?.lastClassPageDateKey,
                    classCardStyle: decodedEnv?.classCardStyle,
                    isPinboardItem: (decodedEnv?.isPinboardItem ?? false) || r.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix),
                    pinMetadata: decodedEnv?.pinMetadata,
                    isHabitCard: (decodedEnv?.isHabitCard ?? false) || r.id.hasPrefix(RoweDocument.habitDocumentIdPrefix),
                    habitMetadata: decodedEnv?.habitMetadata,
                    isTrashed: r.isTrashed,
                    isLocked: r.isLocked,
                    encryptedPayload: r.isLocked ? r.encryptedPayload : nil,
                    authorName: space.authorName,
                    updatedAt: r.updatedAt ?? Date(),
                    parentDocumentId: decodedEnv?.parentDocumentId,
                    parentBlockId: decodedEnv?.parentBlockId,
                    externalSourceId: decodedEnv?.externalSourceId
                )
                documents.append(newDoc)
                if newDoc.isHiddenTaskDocument || newDoc.title == "Tasks Inbox" || newDoc.blocks.contains(where: \.isTaskOrTombstone) {
                    mergedTaskOrSeedDoc = true
                }
                if let rTs = r.updatedAt {
                    lastServerUpdatedAtByDoc[r.id] = rTs
                }
                if newDoc.isHiddenPreferencesDocument {
                    _ = applySyncedPreferences(from: newDoc.blocks)
                }
                mergedAny = true
            }
        }
        if mergedAny && (mergedTaskOrSeedDoc || forceFullPull) {
            deduplicateInboxAndSeedDocuments()
            reconcileCrossDayTasks()
            rolloverOverduePendingTasksToToday()
        }
        knownAchievementDocumentIDs.formUnion(unseenRemoteIDs)
        if mergedAny && hasLoadedFromDisk && !unseenRemoteIDs.isEmpty,
           let scope = achievementOwnerScope, scope == achievementScope {
            let restored = unseenRemoteIDs.compactMap { document(for: $0) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.collectAchievements(from: restored, scope: scope, announce: false)
                guard self.achievementScope == scope else { return }
                self.schedulePersistence()
            }
        }
        return mergedAny
    }

    /// Deterministic per-block CRDT merge for task containers:
    /// - Resolves same-ID blocks by newest `updatedAt` (with deterministic tombstone/state tie-breaker).
    /// - Preserves unique blocks created on either device so offline tasks are never overwritten.
    /// - Garbage-collects tombstones older than 30 days.
    public static func mergeTaskBlocksCRDT(local: [Block], remote: [Block], documentId: String, now: Date = Date()) -> [Block] {
        var byId: [String: Block] = [:]

        func pickWinner(_ a: Block, _ b: Block) -> Block {
            let delta = a.updatedAt.timeIntervalSince(b.updatedAt)
            if abs(delta) > 0.002 {
                return delta > 0 ? a : b
            }
            if (a.deletedAt != nil) != (b.deletedAt != nil) {
                return a.deletedAt != nil ? a : b
            }
            let aState = a.task?.state.rawValue ?? 0
            let bState = b.task?.state.rawValue ?? 0
            if aState != bState {
                return aState > bState ? a : b
            }
            if let sa = a.sortOrder, let sb = b.sortOrder, abs(sa - sb) > 1e-9 {
                return sa < sb ? a : b
            }
            return a.content >= b.content ? a : b
        }

        for var blk in local {
            blk.documentId = documentId
            if let existing = byId[blk.id] {
                byId[blk.id] = pickWinner(existing, blk)
            } else {
                byId[blk.id] = blk
            }
        }
        for var blk in remote {
            blk.documentId = documentId
            if let existing = byId[blk.id] {
                byId[blk.id] = pickWinner(existing, blk)
            } else {
                byId[blk.id] = blk
            }
        }

        let tombstoneCutoff = now.addingTimeInterval(-30 * 86400)
        let surviving = byId.values.compactMap { blk -> Block? in
            if let del = blk.deletedAt {
                if del < tombstoneCutoff { return nil }
                return blk.strippedForTombstone()
            }
            return blk
        }
        return surviving.sorted(by: Block.canonicalTaskOrderComparator)
    }

    /// Timestamp-insensitive comparison for block arrays so clock skew never triggers false diffs.
    public static func blocksHaveSameContent(_ lhs: [Block], _ rhs: [Block]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            if !a.hasSameContent(as: b) { return false }
        }
        return true
    }

    /// Removes any trailing ` (Sync Conflict)` suffixes so nested conflicts can never accumulate.
    public static func strippingSyncConflictSuffix(_ title: String) -> String {
        var result = title
        let suffix = " (Sync Conflict)"
        while result.hasSuffix(suffix) {
            result = String(result.dropLast(suffix.count))
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Conflict-free block-level CRDT merge for regular unlocked documents:
    /// preserves the newer side's ordering, resolves matching block IDs by newest `updatedAt`
    /// (with tombstone support), and preserves unique substantive blocks from the older side.
    public static func mergeDocumentBlocks(
        local: [Block],
        remote: [Block],
        documentId: String,
        remoteIsNewer: Bool
    ) -> [Block] {
        let primary = remoteIsNewer ? remote : local
        let secondary = remoteIsNewer ? local : remote

        var secondaryById: [String: Block] = [:]
        secondaryById.reserveCapacity(secondary.count)
        for blk in secondary {
            secondaryById[blk.id] = blk
        }

        func pickWinner(_ p: Block, _ s: Block) -> Block {
            let delta = p.updatedAt.timeIntervalSince(s.updatedAt)
            if abs(delta) > 0.002 {
                return delta > 0 ? p : s
            }
            if (p.deletedAt != nil) != (s.deletedAt != nil) {
                return p.deletedAt != nil ? p : s
            }
            return p
        }

        var result: [Block] = []
        result.reserveCapacity(primary.count + secondary.count)
        var seenIds: Set<String> = []

        for var p in primary {
            p.documentId = documentId
            var winner: Block
            if var s = secondaryById[p.id] {
                s.documentId = documentId
                winner = pickWinner(p, s)
            } else {
                winner = p
            }
            if winner.deletedAt != nil {
                winner = winner.strippedForTombstone()
            }
            if seenIds.insert(winner.id).inserted {
                result.append(winner)
            }
        }

        for var s in secondary {
            guard !seenIds.contains(s.id) else { continue }
            guard s.deletedAt == nil else { continue }
            guard Self.blockHasSubstantiveContent(s) else { continue }
            s.documentId = documentId
            seenIds.insert(s.id)
            result.append(s)
        }

        return result
    }

    /// Strips any legacy bloated media/payload from soft-deleted (tombstoned) blocks on startup.
    private func stripBloatedTombstonesInMemory() {
        for idx in documents.indices {
            var changed = false
            for bIdx in documents[idx].blocks.indices {
                let blk = documents[idx].blocks[bIdx]
                if blk.deletedAt != nil {
                    let stripped = blk.strippedForTombstone()
                    if stripped != blk {
                        documents[idx].blocks[bIdx] = stripped
                        changed = true
                    }
                }
            }
            if changed {
                dirtyDocumentIds.insert(documents[idx].id)
                dirtyDocumentVersions[documents[idx].id, default: 0] &+= 1
            }
        }
    }

    /// Conflict-free merge for Class documents: preserves block order from the newer side,
    /// resolves matching block IDs by newest `updatedAt` (with tombstone support), and appends
    /// any unique substantive blocks from the older side while avoiding duplicate daily page
    /// breaks, date captions, or empty placeholder lines.
    public static func mergeClassBlocks(
        local: [Block],
        remote: [Block],
        documentId: String,
        remoteIsNewer: Bool
    ) -> [Block] {
        let primary = remoteIsNewer ? remote : local
        let secondary = remoteIsNewer ? local : remote

        var secondaryById: [String: Block] = [:]
        secondaryById.reserveCapacity(secondary.count)
        for blk in secondary {
            secondaryById[blk.id] = blk
        }

        func pickWinner(_ p: Block, _ s: Block) -> Block {
            let delta = p.updatedAt.timeIntervalSince(s.updatedAt)
            if abs(delta) > 0.002 {
                return delta > 0 ? p : s
            }
            if (p.deletedAt != nil) != (s.deletedAt != nil) {
                return p.deletedAt != nil ? p : s
            }
            return p
        }

        var result: [Block] = []
        result.reserveCapacity(primary.count + secondary.count)
        var seenIds: Set<String> = []
        var seenDateCaptions: Set<String> = []

        for var p in primary {
            p.documentId = documentId
            let winner: Block
            if var s = secondaryById[p.id] {
                s.documentId = documentId
                winner = pickWinner(p, s)
            } else {
                winner = p
            }
            if seenIds.insert(winner.id).inserted {
                result.append(winner)
                if Self.isClassDateCaptionBlock(winner) {
                    seenDateCaptions.insert(winner.content.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }

        for var s in secondary {
            guard !seenIds.contains(s.id) else { continue }
            guard s.deletedAt == nil else { continue }
            if s.kind == .line && s.separatorStyle == .pageBreak { continue }
            if Self.isClassDateCaptionBlock(s) {
                let key = s.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if seenDateCaptions.contains(key) { continue }
                seenDateCaptions.insert(key)
            } else if !Self.blockHasSubstantiveContent(s) {
                continue
            }
            s.documentId = documentId
            seenIds.insert(s.id)
            result.append(s)
        }

        return result
    }

    /// Migrates any legacy "Tasks Inbox" / "Tasks Inbox (Sync Conflict)" tasks into hidden per-day
    /// `tasks-day-YYYY-MM-DD` documents via CRDT merge, and retires the legacy single-file inbox docs.
    private func deduplicateInboxAndSeedDocuments() {
        let legacyInboxDocs = documents.filter {
            !$0.isTrashed && ($0.title == "Tasks Inbox" || $0.title.hasPrefix("Tasks Inbox (Sync Conflict)"))
        }
        if !legacyInboxDocs.isEmpty {
            var allLegacyBlocks: [Block] = []
            for doc in legacyInboxDocs {
                allLegacyBlocks = Self.mergeTaskBlocksCRDT(local: allLegacyBlocks, remote: doc.blocks, documentId: doc.id)
            }
            let deduped = deduplicatedTaskBlocks(allLegacyBlocks, documentId: "legacy-migration")
            var groupedByDay: [Date: [Block]] = [:]
            let cal = Calendar.current
            for blk in deduped where blk.isTaskOrTombstone {
                let day = cal.startOfDay(for: blk.task?.scheduleDate ?? blk.updatedAt)
                groupedByDay[day, default: []].append(blk)
            }
            for (day, dayBlocks) in groupedByDay {
                let targetDoc = ensureTaskDayDocument(for: day)
                if let idx = documentIndex(for: targetDoc.id) {
                    let merged = Self.mergeTaskBlocksCRDT(local: documents[idx].blocks, remote: dayBlocks, documentId: targetDoc.id)
                    documents[idx].blocks = merged
                    documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
                    dirtyDocumentIds.insert(targetDoc.id)
                    dirtyDocumentVersions[targetDoc.id, default: 0] &+= 1
                }
            }
            let legacyIds = Set(legacyInboxDocs.map(\.id))
            documents.removeAll(where: { legacyIds.contains($0.id) })
            if authSession != nil {
                for oldId in legacyIds {
                    pendingRemoteDeleteIds.insert(oldId)
                    Task { await deleteRemoteDocument(docId: oldId) }
                }
            }
        }

        // Purge any empty "(Sync Conflict)" ghost documents previously forked from Pinboard items
        let emptyPinConflicts = documents.filter { doc in
            guard !doc.isLocked, !doc.isPinboardItem, !doc.isHabitCard, doc.title.hasSuffix("(Sync Conflict)") else { return false }
            let hasAnyContent = doc.blocks.contains { blk in
                !blk.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || blk.imageBase64 != nil
                    || blk.audioBase64 != nil
                    || blk.tableData != nil
                    || blk.collectionData != nil
                    || !blk.subblocks.isEmpty
            }
            return !hasAnyContent
        }
        if !emptyPinConflicts.isEmpty {
            let conflictIds = Set(emptyPinConflicts.map(\.id))
            documents.removeAll(where: { conflictIds.contains($0.id) })
            dirtyDocumentIds.subtract(conflictIds)
            if authSession != nil {
                for cid in conflictIds {
                    pendingRemoteDeleteIds.insert(cid)
                    Task { await deleteRemoteDocument(docId: cid) }
                }
            }
        }

        // Also collapse duplicate fresh-install seed docs created before deterministic IDs
        let seedMap: [(title: String, canonicalId: String)] = [
            ("Product Launch Tracker", "rowe-seed-tracker"),
            ("Quick Scratchpad", "rowe-seed-scratch"),
            ("Attention Mechanisms", "rowe-seed-attention")
        ]
        for entry in seedMap {
            let matching = documents.filter { $0.title == entry.title && !$0.isTrashed }
            guard matching.count > 1 else { continue }
            let keeper = matching.first(where: { $0.id == entry.canonicalId })
                ?? matching.max(by: { $0.updatedAt < $1.updatedAt })
                ?? matching[0]
            let extras = matching.filter { $0.id != keeper.id }
            let extraIds = Set(extras.map(\.id))
            documents.removeAll(where: { extraIds.contains($0.id) })
            if authSession != nil {
                for extraId in extraIds {
                    Task { await deleteRemoteDocument(docId: extraId) }
                }
            }
        }
    }

    private func deduplicatedTaskBlocks(_ blocks: [Block], documentId: String) -> [Block] {
        var result: [Block] = []
        var seenTaskKeyToIndex: [String: Int] = [:]
        var seenBlockIds: Set<String> = []
        let cal = Calendar.current

        for var block in blocks {
            block.documentId = documentId
            if seenBlockIds.contains(block.id) { continue }
            seenBlockIds.insert(block.id)

            if block.isTask {
                let normalizedTitle = block.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let dayKey: String
                if let sched = block.task?.scheduleDate {
                    let comps = cal.dateComponents([.year, .month, .day], from: sched)
                    dayKey = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
                } else {
                    dayKey = "unscheduled"
                }
                let key = "\(normalizedTitle)|\(dayKey)"
                if let existingIdx = seenTaskKeyToIndex[key] {
                    // Keep whichever copy is more recently updated (or completed/canceled over pending)
                    let existing = result[existingIdx]
                    let existingDone = (existing.task?.state ?? .pending) != .pending
                    let candidateDone = (block.task?.state ?? .pending) != .pending
                    if (candidateDone && !existingDone) || block.updatedAt > existing.updatedAt {
                        result[existingIdx] = block
                    }
                    continue
                }
                seenTaskKeyToIndex[key] = result.count
            }
            result.append(block)
        }
        return result
    }

    // MARK: - Zero-Knowledge PIN-Locked Notes

    public func requestToggleLock(for docId: String) {
        flushPendingTextEdit()
        guard let doc = document(for: docId) else { return }
        if offlineLockStatus(for: docId) != nil {
            if offlineOpenKeys[docId] != nil { sealOfflineDocument(docId) }
            else { pinPromptRequest = .unlockDocument(docId: docId) }
            return
        }
        if !hasVaultPin {
            pinPromptRequest = .setupPin(lockDocumentId: docId)
            return
        }
        if doc.isLocked {
            if unlockedDocumentIds.contains(docId) {
                sealLockedDocument(docId)
            } else {
                pinPromptRequest = .unlockDocument(docId: docId)
            }
        } else {
            if unlockedVaultKey != nil {
                lockDocument(docId)
            } else {
                pinPromptRequest = .unlockDocument(docId: docId)
            }
        }
    }

    public func setupVaultPin(_ pin: String, pinLength: Int, thenLockDocId: String?) async throws {
        let (key, envelope) = try await NoteCryptoService.createVaultAsync(pin: pin, pinLength: pinLength)
        self.unlockedVaultKey = key
        self.sealedVaultCiphertextCache.removeAll()
        self.vaultEnvelope = envelope
        self.failedPinAttempts = 0
        self.pinLockoutUntil = nil

        if let docId = thenLockDocId {
            await lockDocumentAsync(docId)
        }
        schedulePersistence()

        if let sess = authSession {
            _ = try? await backendClient.putVault(serverURL: sess.serverURL, accessToken: sess.accessToken, envelope: envelope)
            await syncWithBackend()
        }
    }

    public func changeVaultPin(currentPin: String, newPin: String, pinLength: Int) async throws {
        guard !offlineTransition, !isSyncing else { throw OfflineLockError.changed }
        flushPendingTextEdit()
        for id in Array(offlineUnsaved) {
            guard stageOfflineEdits(id) else { throw OfflineLockError.notDurable }
        }
        guard let env = vaultEnvelope else { throw NoteCryptoError.missingVaultKey }
        let owner = offlineOwner, gen = voiceOwnerGeneration
        offlineTransition = true
        defer { offlineTransition = false }
        let wraps = Set(offlineRecords.values.filter { $0.owner == owner }.map(\.envelope))
        let (key, newEnv, eligible) = try await Task.detached(priority: .userInitiated) {
            let key = try NoteCryptoService.unwrapVaultKey(pin: currentPin, envelope: env)
            let wrapped = try NoteCryptoService.wrapVaultKey(key, withPin: newPin, pinLength: pinLength)
            let eligible = Set(wraps.filter {
                $0 == env || (try? NoteCryptoService.unwrapVaultKey(pin: currentPin, envelope: $0)) == key
            })
            return (key, wrapped, eligible)
        }.value
        guard owner == offlineOwner, gen == voiceOwnerGeneration, vaultEnvelope == env else { throw OfflineLockError.changed }
        var candidate = makeSnapshot()
        candidate.vaultEnvelope = newEnv
        for (id, r) in candidate.offlineRecords where r.owner == owner && eligible.contains(r.envelope) {
            candidate.offlineRecords[id]?.envelope = newEnv
        }
        let reserved = privacyGeneration &+ 1
        candidate.privacyGeneration = reserved
        guard await database.flushConfirmed(candidate) else { throw OfflineLockError.notDurable }
        privacyGeneration = max(reserved, privacyGeneration)
        for (id, r) in offlineRecords where r.owner == owner && eligible.contains(r.envelope) {
            offlineRecords[id]?.envelope = newEnv
        }
        guard owner == offlineOwner, gen == voiceOwnerGeneration else { throw OfflineLockError.changed }
        self.unlockedVaultKey = key
        self.vaultEnvelope = newEnv
        tickPrivacy()
        schedulePersistence()
        if let sess = authSession, Self.achievementScope(sess) == owner {
            _ = try? await backendClient.putVault(serverURL: sess.serverURL, accessToken: sess.accessToken, envelope: newEnv)
        }
    }

    public func verifyPinAndUnlockAsync(docId: String, pin: String) async throws {
        if let until = pinLockoutUntil, until > Date() {
            throw NoteCryptoError.invalidPin
        }
        guard let env = vaultEnvelope else { throw NoteCryptoError.missingVaultKey }
        do {
            let key = try await NoteCryptoService.unwrapVaultKeyAsync(pin: pin, envelope: env)
            self.unlockedVaultKey = key
            self.failedPinAttempts = 0
            self.pinLockoutUntil = nil

            guard let idx = documentIndex(for: docId) else { return }
            if documents[idx].isLocked {
                if let cipher = documents[idx].encryptedPayload, !cipher.isEmpty {
                    let decrypted = try await NoteCryptoService.decryptBlocksAsync(from: cipher, with: key)
                    guard let liveIdx = documentIndex(for: docId) else { return }
                    documents[liveIdx].blocks = decrypted.isEmpty ? [Block(documentId: docId, content: "")] : decrypted
                    sealedVaultCiphertextCache[docId] = (documents[liveIdx].countRevision, cipher)
                }
                unlockedDocumentIds.insert(docId)
            } else {
                await lockDocumentAsync(docId)
            }
        } catch {
            failedPinAttempts += 1
            if failedPinAttempts >= 5 {
                pinLockoutUntil = Date().addingTimeInterval(15)
            }
            throw NoteCryptoError.invalidPin
        }
    }

    public func verifyPinAndUnlock(docId: String, pin: String) throws {
        if isPrivateID(docId) { try openOfflineDocument(id: docId, pin: pin); return }
        if let until = pinLockoutUntil, until > Date() {
            throw NoteCryptoError.invalidPin
        }
        guard let env = vaultEnvelope else { throw NoteCryptoError.missingVaultKey }
        do {
            let key = try NoteCryptoService.unwrapVaultKey(pin: pin, envelope: env)
            self.unlockedVaultKey = key
            self.failedPinAttempts = 0
            self.pinLockoutUntil = nil

            guard let idx = documentIndex(for: docId) else { return }
            if documents[idx].isLocked {
                if let cipher = documents[idx].encryptedPayload, !cipher.isEmpty {
                    let decrypted = try NoteCryptoService.decryptBlocks(from: cipher, with: key)
                    documents[idx].blocks = decrypted.isEmpty ? [Block(documentId: docId, content: "")] : decrypted
                    sealedVaultCiphertextCache[docId] = (documents[idx].countRevision, cipher)
                }
                unlockedDocumentIds.insert(docId)
            } else {
                lockDocument(docId)
            }
        } catch {
            failedPinAttempts += 1
            if failedPinAttempts >= 5 {
                pinLockoutUntil = Date().addingTimeInterval(15)
            }
            throw NoteCryptoError.invalidPin
        }
    }

    public func lockDocumentAsync(_ docId: String) async {
        guard let key = unlockedVaultKey,
              let idx = documentIndex(for: docId) else { return }
        let blocks = documents[idx].blocks
        let revision = documents[idx].countRevision
        let cipher: String
        if let cached = sealedVaultCiphertextCache[docId], cached.revision === revision {
            cipher = cached.ciphertext
        } else {
            guard let encrypted = try? await NoteCryptoService.encryptBlocksAsync(blocks, with: key) else { return }
            cipher = encrypted
        }
        guard let liveIdx = documentIndex(for: docId) else { return }
        documents[liveIdx].encryptedPayload = cipher
        documents[liveIdx].isLocked = true
        documents[liveIdx].blocks = []
        documents[liveIdx].updatedAt = max(Date(), documents[liveIdx].updatedAt.addingTimeInterval(0.005))
        unlockedDocumentIds.remove(docId)
        sealedVaultCiphertextCache.removeValue(forKey: docId)
        persistAndReindex(documents[liveIdx])
    }

    public func lockDocument(_ docId: String) {
        if isPrivateID(docId) { sealOfflineDocument(docId); return }
        guard let key = unlockedVaultKey,
              let idx = documentIndex(for: docId) else { return }
        let cipher: String
        if let cached = sealedVaultCiphertextCache[docId], cached.revision === documents[idx].countRevision {
            cipher = cached.ciphertext
        } else {
            guard let encrypted = try? NoteCryptoService.encryptBlocks(documents[idx].blocks, with: key) else { return }
            cipher = encrypted
        }
        documents[idx].encryptedPayload = cipher
        documents[idx].isLocked = true
        scheduleSearchRefresh(for: [docId])
        documents[idx].blocks = []
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        unlockedDocumentIds.remove(docId)
        sealedVaultCiphertextCache.removeValue(forKey: docId)
        persistAndReindex(documents[idx])
    }

    public func sealLockedDocument(_ docId: String) {
        if isPrivateID(docId) { sealOfflineDocument(docId); return }
        guard let key = unlockedVaultKey,
              let idx = documentIndex(for: docId),
              documents[idx].isLocked else { return }
        if let cached = sealedVaultCiphertextCache[docId], cached.revision === documents[idx].countRevision {
            documents[idx].encryptedPayload = cached.ciphertext
        } else if let cipher = try? NoteCryptoService.encryptBlocks(documents[idx].blocks, with: key) {
            documents[idx].encryptedPayload = cipher
        }
        documents[idx].blocks = []
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        unlockedDocumentIds.remove(docId)
        sealedVaultCiphertextCache.removeValue(forKey: docId)
        persistAndReindex(documents[idx])
    }

    public func removeLockPermanently(docId: String) {
        guard !isPrivateID(docId) else { return }
        guard let idx = documentIndex(for: docId),
              documents[idx].isLocked,
              unlockedDocumentIds.contains(docId) else { return }
        documents[idx].isLocked = false
        documents[idx].encryptedPayload = nil
        documents[idx].updatedAt = max(Date(), documents[idx].updatedAt.addingTimeInterval(0.005))
        unlockedDocumentIds.remove(docId)
        sealedVaultCiphertextCache.removeValue(forKey: docId)
        persistAndReindex(documents[idx])
    }

    public func relockAllDocuments() {
        for id in Array(unlockedDocumentIds) {
            sealLockedDocument(id)
        }
        unlockedDocumentIds.removeAll()
        sealedVaultCiphertextCache.removeAll()
        unlockedVaultKey = nil
    }

    /// Guarantees locked documents NEVER write plaintext blocks to disk or sync payloads, even while unlocked in RAM,
    /// and ensures completely blank untitled notes are never persisted or synced.
    private nonisolated static func isDocumentEmptyStatic(_ doc: RoweDocument) -> Bool {
        guard !doc.isLocked, doc.encryptedPayload == nil, !doc.isTrashed, !doc.isClassDocument, !doc.isPinboardItem, !doc.isHabitCard, !doc.isHiddenPreferencesDocument else { return false }
        if !doc.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return doc.blocks.allSatisfy { block in
            block.kind == .text &&
            block.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            block.subblocks.isEmpty &&
            block.tableData == nil &&
            block.collectionData == nil &&
            block.imageBase64 == nil &&
            block.audioBase64 == nil
        }
    }

    private nonisolated static func sealDocumentsForPersistenceWithCacheOffMain(
        _ docs: [RoweDocument],
        unlockedIds: Set<String>,
        vaultKey: Data?,
        reusableCiphertexts: [String: String]
    ) -> (docs: [RoweDocument], freshCiphertexts: [String: String]) {
        var freshCiphertexts: [String: String] = [:]
        let sealed: [RoweDocument] = docs.compactMap { doc in
            if isDocumentEmptyStatic(doc) { return nil }
            guard doc.isLocked else { return doc }
            var copy = doc
            if unlockedIds.contains(doc.id) {
                if let cached = reusableCiphertexts[doc.id] {
                    copy.encryptedPayload = cached
                } else if let key = vaultKey,
                          let freshCipher = try? NoteCryptoService.encryptBlocks(doc.blocks, with: key) {
                    copy.encryptedPayload = freshCipher
                    freshCiphertexts[doc.id] = freshCipher
                }
            }
            copy.blocks = []
            return copy
        }
        return (sealed, freshCiphertexts)
    }

    private nonisolated static func sealDocumentsForPersistenceOffMain(
        _ docs: [RoweDocument],
        unlockedIds: Set<String>,
        vaultKey: Data?
    ) -> [RoweDocument] {
        sealDocumentsForPersistenceWithCacheOffMain(
            docs,
            unlockedIds: unlockedIds,
            vaultKey: vaultKey,
            reusableCiphertexts: [:]
        ).docs
    }

    private func sealedDocumentsForPersistence() -> [RoweDocument] {
        let ordinary = ordinaryDocuments(documents)
        var reusable: [String: String] = [:]
        if unlockedVaultKey != nil && !unlockedDocumentIds.isEmpty {
            for doc in ordinary where doc.isLocked && unlockedDocumentIds.contains(doc.id) {
                if let cached = sealedVaultCiphertextCache[doc.id], cached.revision === doc.countRevision {
                    reusable[doc.id] = cached.ciphertext
                }
            }
        }
        return Self.sealDocumentsForPersistenceWithCacheOffMain(
            ordinary,
            unlockedIds: unlockedDocumentIds,
            vaultKey: unlockedVaultKey,
            reusableCiphertexts: reusable
        ).docs
    }

    // MARK: - Adaptive Focus & Behavioral Nudge Engine (Zero Blocking)

    /// Returns ONLY unlocked, non-trashed pending tasks — enforcing the Zero-Knowledge firewall.
    public func unlockedNudgeCandidateTasks() -> [NudgeCandidateTask] {
        nudgeCandidateTasks(firstOnly: false)
    }

    /// The Screen Time extension uses just one title; do not enumerate the remaining workspace.
    public func firstUnlockedNudgeCandidateTask() -> NudgeCandidateTask? {
        nudgeCandidateTasks(firstOnly: true).first
    }

    private func nudgeCandidateTasks(firstOnly: Bool) -> [NudgeCandidateTask] {
        var candidates: [NudgeCandidateTask] = []
        for doc in documents where !doc.isLocked && doc.encryptedPayload == nil && !doc.isTrashed {
            func collect(_ blocks: [Block]) -> Bool {
                for b in blocks {
                    if b.isTask {
                        let item = ResolvedTaskItem(
                            block: b,
                            documentId: doc.id,
                            documentTitle: doc.displayTitle,
                            isInbox: b.task?.isInbox ?? (doc.title == "Tasks Inbox")
                        )
                        if let candidate = NudgeCandidateTask(from: item, in: doc) {
                            candidates.append(candidate)
                            if firstOnly { return true }
                        }
                    }
                    if collect(b.subblocks) { return true }
                }
                return false
            }
            if collect(doc.blocks) { break }
        }
        return candidates
    }

    public func recordFocusInterval(_ interval: UsageInterval) {
        recordFocusIntervals([interval])
    }

    public func recordFocusIntervals(_ incoming: [UsageInterval]) {
        guard !incoming.isEmpty else { return }
        // Avoid a write to the observed value (and its invalidations) for repeated imports.
        var state = focusBehavior
        guard state.ingestIntervals(incoming, now: Date()) else { return }
        focusBehavior = state
        schedulePersistence()
        scheduleDebouncedFocusSync()
    }

    @discardableResult
    public func evaluateFocusNudge(
        for canonicalTarget: String,
        at now: Date = Date(),
        bypassColdStartForPreview: Bool = false
    ) -> FocusSuggestion? {
        let suggestion = focusEngine.evaluateNudge(
            target: canonicalTarget,
            candidates: unlockedNudgeCandidateTasks(),
            state: focusBehavior,
            now: now,
            bypassColdStartForPreview: bypassColdStartForPreview
        )
        if let suggestion {
            activeFocusSuggestion = suggestion
        }
        return suggestion
    }

    public func recordFocusOutcome(_ outcome: NudgeOutcome, for suggestion: FocusSuggestion, at now: Date = Date()) {
        focusEngine.recordOutcome(outcome, for: suggestion, deviceId: deviceId, into: &focusBehavior, now: now)
        if activeFocusSuggestion?.id == suggestion.id {
            activeFocusSuggestion = nil
        }
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.0)
    }

    public func unmuteFocusSlot(storageKey: String) {
        guard var rec = focusBehavior.receptivityBySlot[storageKey] else { return }
        rec.alpha = 2.0
        rec.beta = 2.0
        rec.lastSilencedUTC = nil
        rec.lastUpdatedUTC = Date()
        focusBehavior.receptivityBySlot[storageKey] = rec
        focusBehavior.updatedAt = Date()
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.0)
    }

    public func toggleFocusEnabled(_ enabled: Bool) {
        focusBehavior.isEnabled = enabled
        focusBehavior.updatedAt = Date()
        if !enabled { activeFocusSuggestion = nil }
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.0)
    }

    public func addFocusAllowlistedDomain(_ raw: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "www.", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !clean.isEmpty, !focusBehavior.allowlistedDomains.contains(clean) else { return }
        focusBehavior.allowlistedDomains.append(clean)
        focusBehavior.allowlistedDomains.sort()
        focusBehavior.updatedAt = Date()
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.5)
    }

    public func removeFocusAllowlistedDomain(_ domain: String) {
        focusBehavior.allowlistedDomains.removeAll { $0 == domain }
        focusBehavior.updatedAt = Date()
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.5)
    }

    public func addCustomDistractionTarget(_ raw: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, !focusBehavior.customDistractionTargets.contains(clean) else { return }
        focusBehavior.customDistractionTargets.append(clean)
        focusBehavior.customDistractionTargets.sort()
        focusBehavior.updatedAt = Date()
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.5)
    }

    public func removeCustomDistractionTarget(_ target: String) {
        focusBehavior.customDistractionTargets.removeAll { $0 == target }
        focusBehavior.updatedAt = Date()
        schedulePersistence()
        scheduleDebouncedFocusSync(delaySeconds: 1.5)
    }

    public func circadianFocusMinutes(daysBack: Int = 7) -> [Double] {
        focusEngine.circadianMinutesBySlot(in: focusBehavior, daysBack: daysBack)
    }

    public func mergedFocusSessions(for target: String) -> [UsageInterval] {
        focusEngine.mergedSessions(for: target, from: focusBehavior.intervals)
    }

    /// Generates a realistic live preview suggestion using an actual unlocked pending task (or a calm fallback).
    public func makePreviewFocusSuggestion() -> FocusSuggestion {
        if let real = focusEngine.evaluateNudge(
            target: "canon:instagram",
            candidates: unlockedNudgeCandidateTasks(),
            state: focusBehavior,
            now: Date(),
            bypassColdStartForPreview: true
        ) {
            return real
        }
        let sampleTask = NudgeCandidateTask(
            id: "preview-sample",
            documentId: documents.first?.id ?? "inbox",
            title: "Reply to project review notes",
            scheduleDate: Date()
        )
        let slotKey = FocusSlotKey.from(date: Date(), tzOffsetMinutes: TimeZone.current.secondsFromGMT() / 60, target: "canon:instagram")
        return FocusSuggestion(
            canonicalTarget: "canon:instagram",
            displayAppName: "Instagram",
            iconName: "camera.aperture",
            headline: "Usually afternoons on Instagram run ~1h 30m",
            detailLine: "Knock out \"Reply to project review notes\" (~10m) first, then scroll freely?",
            task: sampleTask,
            estimatedMinutes: 10,
            predictedScrollMinutes: 90,
            slotKey: slotKey,
            isPersonalized: true
        )
    }

    private func estimateAndCacheDuration(for candidate: NudgeCandidateTask) async {
        let mins = await focusEstimator.estimateMinutes(for: candidate)
        var stat = focusBehavior.taskStats[candidate.id] ?? TaskNudgeStats(taskId: candidate.id, estimatedMinutes: mins, lastEditedAt: candidate.updatedAt)
        stat.estimatedMinutes = mins
        focusBehavior.taskStats[candidate.id] = stat
        schedulePersistence()
    }

    private func scheduleDebouncedFocusSync(delaySeconds: Double = 5.0) {
        guard isSignedIn else { return }
        focusSyncDebounceTask?.cancel()
        focusSyncDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.syncFocusStateWithBackend()
        }
    }

    /// Pull-only focus state merge (used on SSE `focus.updated` and manual full sync — never PUTs back).
    public func pullFocusStateFromBackend() async {
        guard isSignedIn else { return }
        do {
            if let remote = try await withAuthorizedSession({ sess in
                try await self.backendClient.getFocusState(serverURL: sess.serverURL, accessToken: sess.accessToken)
            }) {
                self.focusBehavior.merge(with: remote)
                schedulePersistence(debounceMs: 300)
            }
        } catch {
            // Best-effort focus pull
        }
    }

    /// Push local focus behavior changes (called ONLY when focusBehavior is mutated locally).
    public func syncFocusStateWithBackend() async {
        guard isSignedIn else { return }
        do {
            let beforeRemote = self.focusBehavior
            if let remote = try await withAuthorizedSession({ sess in
                try await self.backendClient.getFocusState(serverURL: sess.serverURL, accessToken: sess.accessToken)
            }) {
                self.focusBehavior.merge(with: remote)
                if self.focusBehavior == remote && beforeRemote == remote {
                    return
                }
            }
            let deviceId = self.deviceId
            _ = try await withAuthorizedSession { sess in
                try await self.backendClient.putFocusState(serverURL: sess.serverURL, accessToken: sess.accessToken, state: self.focusBehavior, deviceId: deviceId)
            }
            schedulePersistence(debounceMs: 300)
        } catch {
            // Focus sync is best-effort; never interrupt document editing or block apps.
        }
    }

    private func makeSnapshot(sealedDocuments: [RoweDocument]? = nil) -> WorkspaceSnapshot {
        var snapshot = WorkspaceSnapshot(
            space: space,
            folders: folders,
            tags: tags,
            sidebarSections: sidebarSections,
            documents: sealedDocuments.map { ordinaryDocuments($0) } ?? sealedDocumentsForPersistence(),
            sharedDocuments: sharedDocuments,
            connections: connections,
            settings: settings,
            vaultEnvelope: vaultEnvelope,
            authSession: authSession,
            serverURL: serverURL,
            lastSyncServerTimeMs: lastSyncServerTimeMs,
            lastPullETag: lastPullETag,
            lastServerUpdatedAtByDoc: lastServerUpdatedAtByDoc,
            lastServerVersionByDoc: lastServerVersionByDoc,
            dirtyDocumentIds: Array(dirtyDocumentIds.subtracting(privacyExcludedDocumentIDs)),
            pendingRemoteDeleteIds: Array(pendingRemoteDeleteIds.subtracting(privacyExcludedDocumentIDs)),
            focusBehavior: focusBehavior,
            achievementLedgers: achievementLedgers,
            savedTabs: tabs,
            savedActiveTabId: activeTabId,
            savedLeftSidebarVisible: isLeftSidebarVisible
        )
        snapshot.offlineRecords = offlineRecords
        snapshot.retiredOfflineIDs = retiredOfflineIDs
        snapshot.privacyGeneration = privacyGeneration
        snapshot.offlineCleanup = offlineCleanup
        snapshot.cloudOwnerByID = cloudOwnerByID
        snapshot.neverCloudIDs = neverCloudIDs
        snapshot.navigationRevision = navigationRevision
        return snapshot
    }

    private func cloneBlock(_ block: Block, newDocumentId: String) -> Block {
        var copy = block
        copy.id = UUID().uuidString
        copy.documentId = newDocumentId
        copy.subblocks = block.subblocks.map { cloneBlock($0, newDocumentId: newDocumentId) }
        return copy
    }

    private static func mutateBlockRecursive(in blocks: inout [Block], id: String, _ mutate: (inout Block) -> Void) -> Bool {
        for idx in blocks.indices {
            if blocks[idx].id == id {
                if blocks[idx].isTaskOrTombstone && blocks[idx].sortOrder == nil {
                    blocks[idx].sortOrder = blocks[idx].updatedAt.timeIntervalSince1970
                }
                mutate(&blocks[idx])
                let now = Date()
                blocks[idx].updatedAt = max(now, blocks[idx].updatedAt.addingTimeInterval(0.005))
                return true
            }
            if !blocks[idx].subblocks.isEmpty && mutateBlockRecursive(in: &blocks[idx].subblocks, id: id, mutate) {
                return true
            }
        }
        return false
    }

    private static func tombstoneOrRemoveBlocksRecursive(
        in blocks: inout [Block],
        ids: inout Set<String>,
        now: Date,
        deletedTask: inout Bool
    ) {
        guard !ids.isEmpty else { return }
        for idx in blocks.indices {
            if ids.isEmpty { return }
            if !blocks[idx].subblocks.isEmpty {
                var subToHardRemove = Set<String>()
                for sIdx in blocks[idx].subblocks.indices where ids.contains(blocks[idx].subblocks[sIdx].id) {
                    let sid = blocks[idx].subblocks[sIdx].id
                    if blocks[idx].subblocks[sIdx].isTaskOrTombstone {
                        blocks[idx].subblocks[sIdx].stripPayloadForTombstone(deletedAt: now)
                        deletedTask = true
                    } else {
                        subToHardRemove.insert(sid)
                    }
                    ids.remove(sid)
                }
                if !subToHardRemove.isEmpty {
                    blocks[idx].subblocks.removeAll(where: { subToHardRemove.contains($0.id) })
                }
                if !ids.isEmpty {
                    tombstoneOrRemoveBlocksRecursive(in: &blocks[idx].subblocks, ids: &ids, now: now, deletedTask: &deletedTask)
                }
            }
        }
    }
}

extension WorkspaceStore {
    public var privacyExcludedDocumentIDs: Set<String> {
        Set(offlineRecords.keys).union(retiredOfflineIDs.keys)
    }
    public func isPrivacyExcludedDocument(_ id: String) -> Bool { isPrivateID(id) }
    private func ordinaryDocuments(_ source: [RoweDocument]) -> [RoweDocument] {
        guard !offlineRecords.isEmpty || !retiredOfflineIDs.isEmpty else { return source }
        return source.filter { !isPrivateID($0.id) }
    }
    private func isPrivateID(_ id: String) -> Bool { offlineRecords[id] != nil || retiredOfflineIDs[id] != nil }
    private func privatePlaceholder(_ id: String) -> RoweDocument {
        let zero = Date(timeIntervalSince1970: 0)
        return RoweDocument(id: id, spaceId: "", title: "Locked document", isLocked: true,
                            authorName: "", createdAt: zero, updatedAt: zero, lastViewedAt: zero)
    }
    private var offlineOwner: String {
        guard let session = authSession else { return "local" }
        guard session.serverURL == serverURL else { return "unavailable" }
        return Self.achievementScope(session)
    }
    public func offlineLockStatus(for id: String) -> OfflineLockStatus? {
        guard let r = offlineRecords[id], r.owner == offlineOwner else { return nil }
        return r.status
    }
    public func offlinePinLength(for id: String) -> Int? {
        guard let r = offlineRecords[id], r.owner == offlineOwner else { return nil }
        return r.envelope.pinLength
    }
    public func canMakeOfflineLocked(docId: String) -> Bool {
        guard hasLoadedFromDisk, offlineOwner != "unavailable", !isPrivateID(docId),
              (authSession != nil && cloudOwnerByID[docId] == offlineOwner) || (authSession == nil && neverCloudIDs.contains(docId)),
              let d = document(for: docId), !d.isTrashed, !d.isPinboardItem, !d.isHabitCard, !d.isClassDocument,
              !d.isDailyNote, !d.isHiddenTaskDocument, !d.isHiddenPreferencesDocument,
              d.parentDocumentId == nil, d.parentBlockId == nil, d.externalSourceId == nil, d.publishedURL == nil,
              !sharedDocuments.contains(where: { $0.documentId == docId || $0.id == docId }) else { return false }
        // One link scan per document-array version, not one full scan per rendered card.
        if privateLinkedIDsCache?.version != _documentsVersion {
            var linked: Set<String> = []
            func visit(_ blocks: [Block], owner: String) {
                for b in blocks {
                    if b.isSubdocumentBlock { linked.insert(owner) }
                    if let target = b.subdocumentId { linked.insert(target) }
                    if !b.subblocks.isEmpty { visit(b.subblocks, owner: owner) }
                }
            }
            for item in documents {
                if let parentID = item.parentDocumentId { linked.insert(parentID); linked.insert(item.id) }
                visit(item.blocks, owner: item.id)
            }
            privateLinkedIDsCache = (_documentsVersion, linked)
        }
        return privateLinkedIDsCache?.ids.contains(docId) == false
    }

    private func restoreOfflinePlaceholders() {
        guard !offlineRecords.isEmpty || !retiredOfflineIDs.isEmpty else { return }
        let excluded = privacyExcludedDocumentIDs
        documents.removeAll { excluded.contains($0.id) }
        for (id, record) in offlineRecords where record.owner == offlineOwner {
            documents.append(privatePlaceholder(id))
        }
    }
    private func clearOfflineDerived(_ id: String) {
        docUndoStacks[id] = nil
        _cachedVisibleBlocks[id] = nil
        _cachedVisibleDocs = nil
        _cachedAllTasks = nil
        _cachedDocTasks[id] = nil
        searchTask?.cancel()
        inDocFindTask?.cancel()
        contextualSearchResponse = .init()
        inDocumentMatches = []
        pendingReindexDocIds.remove(id)
    }
    private func offlineOwnerChanged() {
        guard hasLoadedFromDisk else { return }
        for id in Array(offlineOpenKeys.keys) { sealOfflineDocument(id) }
        restoreOfflinePlaceholders()
        neverCloudIDs.removeAll()
        tickPrivacy()
    }
    private func tickPrivacy() {
        privacyGeneration &+= 1
        localFlushGeneration &+= 1
    }
    private func checkPINThrottle() throws {
        if let until = pinLockoutUntil, until > Date() { throw NoteCryptoError.invalidPin }
    }
    private func failedOfflinePIN() {
        failedPinAttempts += 1
        if failedPinAttempts >= 5 { pinLockoutUntil = Date().addingTimeInterval(15) }
    }

    public func makeOfflineLocked(docId: String, pin: String) async throws {
        flushPendingTextEdit()
        try checkPINThrottle()
        guard !offlineTransition, !isSyncing else { throw OfflineLockError.changed }
        guard canMakeOfflineLocked(docId: docId), let original = document(for: docId) else { throw OfflineLockError.ineligible }
        let originalEnvelope = vaultEnvelope
        if originalEnvelope == nil {
            guard !original.isLocked else { throw NoteCryptoError.missingVaultKey }
            guard [4, 6].contains(pin.utf8.count), pin.utf8.allSatisfy({ (48...57).contains($0) }) else {
                throw NoteCryptoError.invalidPin
            }
        }
        let owner = offlineOwner, gen = voiceOwnerGeneration, wasOpen = unlockedDocumentIds.contains(docId)
        offlineTransition = true
        defer { offlineTransition = false }
        let record: OfflineDocumentRecord
        do {
            record = try await Task.detached(priority: .userInitiated) {
                let key: Data
                let envelope: VaultKeyEnvelope
                if let existing = originalEnvelope {
                    envelope = existing
                    key = try NoteCryptoService.unwrapVaultKey(pin: pin, envelope: existing)
                } else {
                    (key, envelope) = try NoteCryptoService.createVault(pin: pin, pinLength: pin.utf8.count)
                }
                var doc = original
                if doc.isLocked && !wasOpen {
                    guard let cipher = doc.encryptedPayload else { throw NoteCryptoError.decryptionFailed }
                    doc.blocks = try NoteCryptoService.decryptBlocks(from: cipher, with: key)
                }
                func hasPage(_ blocks: [Block]) -> Bool { blocks.contains { $0.isSubdocumentBlock || hasPage($0.subblocks) } }
                guard !hasPage(doc.blocks) else { throw OfflineLockError.ineligible }
                var r = OfflineDocumentRecord(owner: owner, status: owner == "local" ? .deviceOnly : .pendingCloudRemoval,
                    envelope: envelope, revision: UUID(), digest: Data())
                try r.reseal(doc, key: key)
                return r
            }.value
        } catch NoteCryptoError.invalidPin { failedOfflinePIN(); throw NoteCryptoError.invalidPin }
        guard voiceOwnerGeneration == gen, offlineOwner == owner, !isSyncing, vaultEnvelope == originalEnvelope,
              document(for: docId) == original, canMakeOfflineLocked(docId: docId), let idx = documentIndex(for: docId)
        else { throw OfflineLockError.changed }

        // First install and verify the candidate. The plaintext working doc remains
        // untouched if the disk is full, unavailable, or backup exclusion fails.
        try await database.stageOfflineRecord(record)
        guard voiceOwnerGeneration == gen, offlineOwner == owner, vaultEnvelope == originalEnvelope,
              document(for: docId) == original, documentIndex(for: docId) == idx,
              canMakeOfflineLocked(docId: docId) else { throw OfflineLockError.changed }
        let dirty = dirtyDocumentIds.contains(docId)
        let wasNeverCloud = neverCloudIDs.contains(docId)
        if originalEnvelope == nil { vaultEnvelope = record.envelope }
        offlineRecords[docId] = record
        documents[idx] = privatePlaceholder(docId)
        unlockedDocumentIds.remove(docId)
        dirtyDocumentIds.remove(docId)
        pendingRemoteDeleteIds.remove(docId)
        neverCloudIDs.remove(docId)
        clearOfflineDerived(docId)
        tickPrivacy()
        let committed = await database.flushConfirmed(makeSnapshot())
        // A concurrent graceful save may have admitted this exact revision first.
        let durable = committed ? true : await database.hasCommittedOfflineRevision(record.revision)
        guard durable else {
            // A privacy generation is never reused, including after rollback.
            offlineRecords[docId] = nil
            if offlineOwner == owner {
                if originalEnvelope == nil && vaultEnvelope == record.envelope { vaultEnvelope = nil }
                if let index = documentIndex(for: docId) { documents[index] = original } else { documents.append(original) }
                if wasOpen { unlockedDocumentIds.insert(docId) }
                if dirty { dirtyDocumentIds.insert(docId) }
                if wasNeverCloud { neverCloudIDs.insert(docId) }
            }
            tickPrivacy()
            schedulePersistence()
            throw OfflineLockError.notDurable
        }
        if offlineRecords[docId]?.revision == record.revision { offlineRecords[docId]?.staged = nil }
        await searchIndex.setPrivacyExcludedIDs([docId])
        SyncDiagnosticLogger.shared.clear() // May contain old opt-in sync log lines with this title.
        failedPinAttempts = 0
        pinLockoutUntil = nil
        if owner != "local" { scheduleDebouncedCloudSync(delayOverride: 0.05) }
    }

    public func verifyPinAndUnlockForPresentation(docId: String, pin: String) async throws {
        guard let r = offlineRecords[docId] else { try verifyPinAndUnlock(docId: docId, pin: pin); return }
        try checkPINThrottle()
        let ownerGen = voiceOwnerGeneration, epoch = offlineUnlockEpoch, request = pinPromptRequest
        guard !offlineTransition, r.owner == offlineOwner else { throw OfflineLockError.changed }
        let files = database.offlineFiles
        let result: (RoweDocument, Data)
        do {
            result = try await Task.detached(priority: .userInitiated) {
                let key = try NoteCryptoService.unwrapVaultKey(pin: pin, envelope: r.envelope)
                let bytes = try r.staged ?? files.read(r)
                return (try r.open(bytes, id: docId, key: key), key)
            }.value
        } catch NoteCryptoError.invalidPin { failedOfflinePIN(); throw NoteCryptoError.invalidPin }
        guard !Task.isCancelled, !offlineTransition, ownerGen == voiceOwnerGeneration, epoch == offlineUnlockEpoch,
              request == pinPromptRequest, r.owner == offlineOwner, offlineRecords[docId]?.revision == r.revision,
              offlineRecords[docId]?.envelope == r.envelope,
              let idx = documentIndex(for: docId) else { throw OfflineLockError.changed }
        documents[idx] = result.0
        offlineOpenKeys[docId] = result.1
        unlockedDocumentIds.insert(docId)
        failedPinAttempts = 0
        pinLockoutUntil = nil
    }

    private func openOfflineDocument(id: String, pin: String) throws {
        try checkPINThrottle()
        guard !offlineTransition, let r = offlineRecords[id], r.owner == offlineOwner,
              let idx = documentIndex(for: id) else { throw OfflineLockError.changed }
        let key: Data
        do { key = try NoteCryptoService.unwrapVaultKey(pin: pin, envelope: r.envelope) }
        catch NoteCryptoError.invalidPin { failedOfflinePIN(); throw NoteCryptoError.invalidPin }
        let bytes = try r.staged ?? database.offlineFiles.read(r)
        documents[idx] = try r.open(bytes, id: id, key: key)
        offlineOpenKeys[id] = key
        unlockedDocumentIds.insert(id)
        failedPinAttempts = 0
        pinLockoutUntil = nil
    }
    // Only dirty offline notes are resealed. Ordinary keystrokes never run KDFs,
    // copy the vault or schedule cloud work.
    private func releaseCommittedOfflineBytes(_ snapshot: WorkspaceSnapshot) {
        for id in stagedOfflineIDs {
            // A newer editor revision can have staged another buffer during the write.
            guard let local = offlineRecords[id], local.revision == snapshot.offlineRecords[id]?.revision else { continue }
            offlineRecords[id]?.staged = nil
            stagedOfflineIDs.remove(id)
        }
    }
    @discardableResult
    private func stageOfflineEdits(_ id: String) -> Bool {
        guard offlineUnsaved.contains(id) else { return true }
        guard let key = offlineOpenKeys[id], let d = document(for: id), var r = offlineRecords[id] else { return false }
        do { try r.reseal(d, key: key) } catch { return false }
        offlineRecords[id] = r
        stagedOfflineIDs.insert(id)
        offlineUnsaved.remove(id)
        tickPrivacy()
        return true
    }
    private func sealOfflineDocument(_ id: String) {
        guard offlineOpenKeys[id] != nil else { return }
        guard stageOfflineEdits(id) else { lastSyncStatusMessage = "Could not seal private edits."; return }
        if let i = documentIndex(for: id) { documents[i] = privatePlaceholder(id) }
        offlineOpenKeys[id] = nil
        unlockedDocumentIds.remove(id)
        clearOfflineDerived(id)
        schedulePersistence()
    }

    private func deliverPendingOfflinePurges() async {
        guard !offlineTransition, let session = authSession, offlineOwner == Self.achievementScope(session) else { return }
        let owner = offlineOwner, gen = voiceOwnerGeneration, client = backendClient, device = deviceId
        for (id, r) in offlineRecords where r.owner == owner && r.status == .pendingCloudRemoval {
            do {
                guard voiceOwnerGeneration == gen, offlineOwner == owner else { return }
                // Crucially read BOTH DURABLE manifest and matching ciphertext;
                // never authorize deletion with only a RAM key, digest, or old snapshot.
                try await database.verifyDurableOfflineRecord(id: id, owner: owner, revision: r.revision)
                guard voiceOwnerGeneration == gen, offlineOwner == owner,
                      offlineRecords[id]?.revision == r.revision, !offlineUnsaved.contains(id) else { continue }
                let receipt = try await withAuthorizedSession { sess in
                    guard Self.achievementScope(sess) == owner else { throw OfflineLockError.changed }
                    return try await client.purgeOfflineDocument(serverURL: sess.serverURL, accessToken: sess.accessToken, id: id, deviceId: device)
                }
                guard voiceOwnerGeneration == gen, offlineOwner == owner, receipt.id == id,
                      receipt.userId == session.user.id, receipt.offlinePurged,
                      offlineRecords[id]?.revision == r.revision else { continue }
                offlineRecords[id]?.status = .deviceOnly
                tickPrivacy()
                if !(await database.flushConfirmed(makeSnapshot())) {
                    offlineRecords[id]?.status = .pendingCloudRemoval
                    tickPrivacy()
                }
            } catch {
                // Retry on the next authenticated sync. Never fall back to an ordinary delete.
                lastSyncStatusMessage = "Device copy is protected. Cloud removal is still pending."
            }
        }
    }

    public func deleteOfflineLocked(docId: String, pin: String) async throws {
        flushPendingTextEdit()
        try checkPINThrottle()
        guard !offlineTransition, let r = offlineRecords[docId], r.owner == offlineOwner,
              r.status == .deviceOnly, offlineOpenKeys[docId] != nil else { throw OfflineLockError.pending }
        let owner = offlineOwner, gen = voiceOwnerGeneration
        offlineTransition = true
        defer { offlineTransition = false }
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try NoteCryptoService.unwrapVaultKey(pin: pin, envelope: r.envelope)
            }.value
        } catch NoteCryptoError.invalidPin { failedOfflinePIN(); throw NoteCryptoError.invalidPin }
        guard gen == voiceOwnerGeneration, owner == offlineOwner, offlineRecords[docId]?.revision == r.revision,
              offlineOpenKeys[docId] != nil else { throw OfflineLockError.changed }
        // Persist content-free retirement first. Neither stale pushes nor an
        // imported backup of the workspace may make the ID a public note again.
        var snapshot = makeSnapshot()
        snapshot.offlineRecords[docId] = nil
        snapshot.retiredOfflineIDs[docId] = owner
        snapshot.offlineCleanup.insert(r.revision)
        tickPrivacy()
        snapshot.privacyGeneration = privacyGeneration &+ 1
        // Disallow lower-generation queued ordinary saves while committing.
        let committed = await database.flushConfirmed(snapshot)
        guard committed else { tickPrivacy(); throw OfflineLockError.notDurable }
        offlineRecords[docId] = nil
        offlineCleanup.insert(r.revision)
        retiredOfflineIDs[docId] = owner
        offlineOpenKeys[docId] = nil
        offlineUnsaved.remove(docId)
        stagedOfflineIDs.remove(docId)
        unlockedDocumentIds.remove(docId)
        documents.removeAll { $0.id == docId }
        clearOfflineDerived(docId)
        tickPrivacy()
        if currentDestination == .document(docId) { navigate(to: .allDocs) }
        failedPinAttempts = 0
        pinLockoutUntil = nil
        schedulePersistence()
    }
}
