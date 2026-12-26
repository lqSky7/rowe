import Foundation
import Darwin

public struct WorkspaceSnapshot: Codable, Sendable {
    var navigationRevision: UInt64?
    public var schemaVersion: Int
    public var space: Space
    public var folders: [Folder]
    public var tags: [TagItem]
    public var sidebarSections: [SidebarSectionState]
    public var documents: [RoweDocument]
    public var sharedDocuments: [SharedDocumentItem]
    public var connections: [ConnectionItem]
    public var settings: AppSettings
    public var vaultEnvelope: VaultKeyEnvelope?
    public var authSession: AuthSession?
    public var serverURL: String?
    public var lastSyncServerTimeMs: Int64
    public var lastPullETag: String?
    public var lastServerUpdatedAtByDoc: [String: Date]
    public var lastServerVersionByDoc: [String: Int64]
    public var dirtyDocumentIds: [String]
    public var pendingRemoteDeleteIds: [String]
    public var focusBehavior: FocusBehaviorState
    public var achievementLedgers: [String: RoweAchievementLedger]
    var privacyGeneration: UInt64 = 0
    var offlineRecords: [String: OfflineDocumentRecord] = [:]
    var retiredOfflineIDs: [String: String] = [:]
    var offlineCleanup: Set<UUID> = []
    var cloudOwnerByID: [String: String] = [:]
    var neverCloudIDs: Set<String> = []
    public var savedTabs: [BrowserTab]?
    public var savedActiveTabId: String?
    public var savedLeftSidebarVisible: Bool?

    public init(
        schemaVersion: Int = 1,
        space: Space,
        folders: [Folder],
        tags: [TagItem],
        sidebarSections: [SidebarSectionState],
        documents: [RoweDocument],
        sharedDocuments: [SharedDocumentItem],
        connections: [ConnectionItem],
        settings: AppSettings,
        vaultEnvelope: VaultKeyEnvelope? = nil,
        authSession: AuthSession? = nil,
        serverURL: String? = nil,
        lastSyncServerTimeMs: Int64 = 0,
        lastPullETag: String? = nil,
        lastServerUpdatedAtByDoc: [String: Date] = [:],
        lastServerVersionByDoc: [String: Int64] = [:],
        dirtyDocumentIds: [String] = [],
        pendingRemoteDeleteIds: [String] = [],
        focusBehavior: FocusBehaviorState = FocusBehaviorState(),
        achievementLedgers: [String: RoweAchievementLedger] = [:],
        savedTabs: [BrowserTab]? = nil,
        savedActiveTabId: String? = nil,
        savedLeftSidebarVisible: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.space = space
        self.folders = folders
        self.tags = tags
        self.sidebarSections = sidebarSections
        self.documents = documents
        self.sharedDocuments = sharedDocuments
        self.connections = connections
        self.settings = settings
        self.vaultEnvelope = vaultEnvelope
        self.authSession = authSession
        self.serverURL = serverURL
        self.lastSyncServerTimeMs = lastSyncServerTimeMs
        self.lastPullETag = lastPullETag
        self.lastServerUpdatedAtByDoc = lastServerUpdatedAtByDoc
        self.lastServerVersionByDoc = lastServerVersionByDoc
        self.dirtyDocumentIds = dirtyDocumentIds
        self.pendingRemoteDeleteIds = pendingRemoteDeleteIds
        self.focusBehavior = focusBehavior
        self.achievementLedgers = achievementLedgers
        self.savedTabs = savedTabs
        self.savedActiveTabId = savedActiveTabId
        self.savedLeftSidebarVisible = savedLeftSidebarVisible
    }

    private enum CodingKeys: String, CodingKey {
        case navigationRevision, schemaVersion, space, folders, tags, sidebarSections, documents, sharedDocuments, connections, settings
        case vaultEnvelope, authSession, serverURL, lastSyncServerTimeMs, lastPullETag, lastServerUpdatedAtByDoc, lastServerVersionByDoc, dirtyDocumentIds, pendingRemoteDeleteIds, focusBehavior
        case cloudOwnerByID, offlineRecords, retiredOfflineIDs, offlineCleanup, privacyGeneration, neverCloudIDs
        case achievementLedgers, savedTabs, savedActiveTabId, savedLeftSidebarVisible
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        navigationRevision = try? c.decode(UInt64.self, forKey: .navigationRevision)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        space = try c.decode(Space.self, forKey: .space)
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        tags = try c.decodeIfPresent([TagItem].self, forKey: .tags) ?? []
        sidebarSections = try c.decodeIfPresent([SidebarSectionState].self, forKey: .sidebarSections) ?? []
        documents = try c.decodeIfPresent([RoweDocument].self, forKey: .documents) ?? []
        sharedDocuments = try c.decodeIfPresent([SharedDocumentItem].self, forKey: .sharedDocuments) ?? []
        connections = try c.decodeIfPresent([ConnectionItem].self, forKey: .connections) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        vaultEnvelope = try c.decodeIfPresent(VaultKeyEnvelope.self, forKey: .vaultEnvelope)
        authSession = try c.decodeIfPresent(AuthSession.self, forKey: .authSession)
        serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL)
        lastSyncServerTimeMs = try c.decodeIfPresent(Int64.self, forKey: .lastSyncServerTimeMs) ?? 0
        lastPullETag = try c.decodeIfPresent(String.self, forKey: .lastPullETag)
        lastServerUpdatedAtByDoc = try c.decodeIfPresent([String: Date].self, forKey: .lastServerUpdatedAtByDoc) ?? [:]
        lastServerVersionByDoc = try c.decodeIfPresent([String: Int64].self, forKey: .lastServerVersionByDoc) ?? [:]
        dirtyDocumentIds = try c.decodeIfPresent([String].self, forKey: .dirtyDocumentIds) ?? []
        pendingRemoteDeleteIds = try c.decodeIfPresent([String].self, forKey: .pendingRemoteDeleteIds) ?? []
        focusBehavior = try c.decodeIfPresent(FocusBehaviorState.self, forKey: .focusBehavior) ?? FocusBehaviorState()
        achievementLedgers = try c.decodeIfPresent([String: RoweAchievementLedger].self, forKey: .achievementLedgers) ?? [:]
        offlineRecords = try c.decodeIfPresent([String: OfflineDocumentRecord].self, forKey: .offlineRecords) ?? [:]
        retiredOfflineIDs = try c.decodeIfPresent([String: String].self, forKey: .retiredOfflineIDs) ?? [:]
        offlineCleanup = try c.decodeIfPresent(Set<UUID>.self, forKey: .offlineCleanup) ?? []
        privacyGeneration = try c.decodeIfPresent(UInt64.self, forKey: .privacyGeneration) ?? 0
        cloudOwnerByID = try c.decodeIfPresent([String: String].self, forKey: .cloudOwnerByID) ?? [:]
        neverCloudIDs = try c.decodeIfPresent(Set<String>.self, forKey: .neverCloudIDs) ?? []
        savedTabs = try? c.decodeIfPresent([BrowserTab].self, forKey: .savedTabs)
        savedActiveTabId = try? c.decodeIfPresent(String.self, forKey: .savedActiveTabId)
        savedLeftSidebarVisible = try? c.decodeIfPresent(Bool.self, forKey: .savedLeftSidebarVisible)
    }
}

/// A separate stable lock inode is required because workspace.json is atomically replaced.
/// The opaque transaction stamp changes only on privacy transitions, not ordinary autosaves.
/// It is written *before* the manifest: interrupted commits can invalidate a writer, never
/// authorize an obsolete one. Loading the actual manifest under the lock re-establishes a lease.
private struct WorkspaceCommitGate: Sendable {
    let url: URL

    func locked<T>(_ body: (Int32, Data) throws -> T) throws -> T {
        // Darwin's O_EXLOCK obtains an exclusive flock atomically with open;
        // closing this descriptor releases it even on a thrown write.
        var fd: Int32
        repeat {
            fd = Darwin.open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK, mode_t(0o600))
        } while fd < 0 && errno == EINTR
        guard fd >= 0 else { throw OfflineLockError.notDurable }
        defer { _ = Darwin.close(fd) }
        var buffer = [UInt8](repeating: 0, count: 36)
        let n = buffer.withUnsafeMutableBytes { Darwin.pread(fd, $0.baseAddress!, $0.count, 0) }
        guard n >= 0 else { throw OfflineLockError.notDurable }
        return try body(fd, Data(buffer.prefix(n)))
    }

    func advance(_ fd: Int32) throws -> Data {
        let token = Data(UUID().uuidString.utf8)
        let n = token.withUnsafeBytes { Darwin.pwrite(fd, $0.baseAddress!, $0.count, 0) }
        guard n == token.count, Darwin.fsync(fd) == 0 else { throw OfflineLockError.notDurable }
        return token
    }
}

/// Disposable, device-local state. Never put document contents or credentials here.
struct WorkspaceNavigation: Codable, Sendable {
    let spaceID: String
    let revision: UInt64
    let tabs: [BrowserTab]
    let activeTabID: String
    let sidebar: Bool
    let style: String
    let stacked: Bool
    let sortOrder: String?
    var viewed: [String: Date]

    init(
        spaceID: String,
        revision: UInt64,
        tabs: [BrowserTab],
        activeTabID: String,
        sidebar: Bool,
        style: String,
        stacked: Bool,
        sortOrder: String? = nil,
        viewed: [String: Date]
    ) {
        self.spaceID = spaceID
        self.revision = revision
        self.tabs = tabs
        self.activeTabID = activeTabID
        self.sidebar = sidebar
        self.style = style
        self.stacked = stacked
        self.sortOrder = sortOrder
        self.viewed = viewed
    }

    func apply(to snapshot: inout WorkspaceSnapshot) {
        guard spaceID == snapshot.space.id, revision > (snapshot.navigationRevision ?? 0) else { return }
        snapshot.navigationRevision = revision
        snapshot.savedTabs = tabs
        snapshot.savedActiveTabId = activeTabID
        snapshot.savedLeftSidebarVisible = sidebar
        snapshot.settings.allDocsViewStyleRaw = style
        snapshot.settings.crazyAllDocsView = stacked
        if let sortOrder {
            snapshot.settings.allDocsSortOrderRaw = sortOrder
        }
        if !viewed.isEmpty {
            for i in snapshot.documents.indices {
                if let date = viewed[snapshot.documents[i].id], date > snapshot.documents[i].lastViewedAt {
                    snapshot.documents[i].lastViewedAt = date
                }
            }
        }
    }
}

/// Actor-isolated persistence layer using atomic file replacement and coalesced background writes.
public actor RoweDatabaseActor {
    nonisolated let offlineFiles: OfflineDocumentFiles
    private let commitGate: WorkspaceCommitGate
    private var observedPrivacyStamp: Data?
    private struct PrivacyHeader: Decodable { let privacyGeneration: UInt64? }
    private var durablePrivacyGeneration: UInt64 = 0
    private var durableRevisions: Set<UUID> = []
    private var durablePrivateIDs: Set<String> = []
    private var durableRetiredIDs: Set<String> = []
    private var cleanedRetirements: Set<UUID> = []
    private func discardRevisions(_ revisions: Set<UUID>) {
        for revision in revisions.subtracting(cleanedRetirements) {
            do {
                try offlineFiles.remove(revision)
                cleanedRetirements.insert(revision)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                cleanedRetirements.insert(revision)
            } catch {
                // Future saves retry only failed unlinks, not every successful retirement.
            }
        }
    }
    func hasCommittedOfflineRevision(_ revision: UUID) -> Bool {
        // Only queried on a failed admission; an old instance's RAM is not a receipt.
        (try? commitGate.locked { _, _ in
            let snap = try decoder.decode(WorkspaceSnapshot.self, from: Data(contentsOf: fileURL))
            return snap.offlineRecords.values.contains { $0.revision == revision }
        }) == true
    }
    private var initializedRevisions: Set<UUID> = []
    private let fileURL: URL
    private var navigationURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("navigation.json") }
    private var latestNavigation: WorkspaceNavigation?
    private var savedRevision: UInt64 = 0
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var pendingSaveTask: Task<Void, Never>?
    private var latestPendingSnapshot: WorkspaceSnapshot?
    private var lastEncodedWorkspaceBytes: Int64 = 0

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseDir = appSupport.appendingPathComponent("Rowe", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.offlineFiles = OfflineDocumentFiles(directory: baseDir.appendingPathComponent("PrivateDeviceVault", isDirectory: true))
        self.fileURL = baseDir.appendingPathComponent("workspace.json")
        self.commitGate = WorkspaceCommitGate(url: baseDir.appendingPathComponent(".workspace-commit.lock"))

        self.encoder = Self.makeFastJSONEncoder(sortedKeys: true)
        self.decoder = Self.makeFastJSONDecoder()
    }

    internal static func makeFastJSONEncoder(sortedKeys: Bool = false) -> JSONEncoder {
        nonisolated(unsafe) let encFmt = ISO8601DateFormatter()
        encFmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            if let formatted = Self.fastFormatISO8601UTC(date) {
                try container.encode(formatted)
            } else {
                try container.encode(encFmt.string(from: date))
            }
        }
        if sortedKeys {
            enc.outputFormatting = [.sortedKeys]
        }
        return enc
    }

    internal static func makeFastJSONDecoder() -> JSONDecoder {
        nonisolated(unsafe) let decWithFrac = ISO8601DateFormatter()
        decWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        nonisolated(unsafe) let decPlain = ISO8601DateFormatter()
        decPlain.formatOptions = [.withInternetDateTime]

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            if let d = Self.fastParseISO8601UTC(str) {
                return d
            }
            if let d = decWithFrac.date(from: str) { return d }
            if let d = decPlain.date(from: str) { return d }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return dec
    }

    /// Pure-integer UTC ISO8601 parser (`YYYY-MM-DDTHH:MM:SSZ` and `YYYY-MM-DDTHH:MM:SS.f..Z`)
    /// matching `ISO8601DateFormatter` millisecond rounding without ICU/ObjC overhead.
    internal static func fastParseISO8601UTC(_ str: String) -> Date? {
        let utf8 = str.utf8
        let len = utf8.count
        guard len >= 20, len <= 30 else { return nil }
        return str.utf8.withContiguousStorageIfAvailable { buf -> Date? in
            @inline(__always) func digit(_ i: Int) -> Int? {
                let b = buf[i]
                guard b >= 48 && b <= 57 else { return nil }
                return Int(b - 48)
            }
            guard buf[4] == 45, buf[7] == 45, (buf[10] == 84 || buf[10] == 116),
                  buf[13] == 58, buf[16] == 58, buf[len - 1] == 90 else {
                return nil
            }
            guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
                  let mo0 = digit(5), let mo1 = digit(6),
                  let d0 = digit(8), let d1 = digit(9),
                  let h0 = digit(11), let h1 = digit(12),
                  let mi0 = digit(14), let mi1 = digit(15),
                  let s0 = digit(17), let s1 = digit(18) else {
                return nil
            }
            let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
            let month = mo0 * 10 + mo1
            let day = d0 * 10 + d1
            let hour = h0 * 10 + h1
            let minute = mi0 * 10 + mi1
            let second = s0 * 10 + s1
            guard month >= 1 && month <= 12,
                  day >= 1 && day <= 31,
                  hour <= 23, minute <= 59, second <= 59 else {
                return nil
            }

            var fracSeconds: Double = 0
            if len > 20 {
                guard buf[19] == 46 else { return nil } // '.'
                let fracLen = len - 21
                guard fracLen >= 1 && fracLen <= 9 else { return nil }
                var fracVal: Int64 = 0
                var scale: Double = 1.0
                for i in 20..<(len - 1) {
                    guard let dg = digit(i) else { return nil }
                    fracVal = fracVal * 10 + Int64(dg)
                    scale *= 10.0
                }
                fracSeconds = Double(fracVal) / scale
            }

            // Howard Hinnant days-from-civil algorithm
            let y = Int64(year) - (month <= 2 ? 1 : 0)
            let era = (y >= 0 ? y : y - 399) / 400
            let yoe = y - era * 400
            let mAdj = Int64(month + (month > 2 ? -3 : 9))
            let doy = (153 * mAdj + 2) / 5 + Int64(day) - 1
            let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            let days = era * 146_097 + doe - 719_468
            let wholeSeconds = days * 86_400 + Int64(hour * 3600 + minute * 60 + second)
            let totalSeconds = Double(wholeSeconds) + fracSeconds
            // Match legacy ISO8601DateFormatter millisecond precision cleanly.
            let roundedMs = (totalSeconds * 1000.0).rounded() / 1000.0
            return Date(timeIntervalSince1970: roundedMs)
        } ?? nil
    }

    /// Exact UTC millisecond formatter (`YYYY-MM-DDTHH:MM:SS.sssZ`) matching
    /// `ISO8601DateFormatter` rounding without ICU/ObjC formatter overhead.
    internal static func fastFormatISO8601UTC(_ date: Date) -> String? {
        let ti = date.timeIntervalSince1970
        guard ti.isFinite else { return nil }
        let scaled = (ti * 1000.0).rounded()
        guard scaled >= -62_135_596_800_000.0 && scaled <= 253_402_300_799_999.0 else { return nil }
        let totalMs = Int64(scaled)
        var totalSeconds = totalMs / 1000
        var ms = Int(totalMs % 1000)
        if ms < 0 {
            ms += 1000
            totalSeconds -= 1
        }
        var days = totalSeconds / 86_400
        var rem = Int(totalSeconds % 86_400)
        if rem < 0 {
            rem += 86_400
            days -= 1
        }
        let hour = rem / 3600
        let minute = (rem % 3600) / 60
        let second = rem % 60

        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = Int(doy - (153 * mp + 2) / 5 + 1)
        let month = Int(mp + (mp < 10 ? 3 : -9))
        let year = Int(y + (month <= 2 ? 1 : 0))
        guard year >= 1 && year <= 9999 else { return nil }

        let zero: UInt8 = 48
        return String(unsafeUninitializedCapacity: 24) { buf in
            buf[0] = zero &+ UInt8(year / 1000)
            buf[1] = zero &+ UInt8((year / 100) % 10)
            buf[2] = zero &+ UInt8((year / 10) % 10)
            buf[3] = zero &+ UInt8(year % 10)
            buf[4] = 45 // '-'
            buf[5] = zero &+ UInt8(month / 10)
            buf[6] = zero &+ UInt8(month % 10)
            buf[7] = 45 // '-'
            buf[8] = zero &+ UInt8(day / 10)
            buf[9] = zero &+ UInt8(day % 10)
            buf[10] = 84 // 'T'
            buf[11] = zero &+ UInt8(hour / 10)
            buf[12] = zero &+ UInt8(hour % 10)
            buf[13] = 58 // ':'
            buf[14] = zero &+ UInt8(minute / 10)
            buf[15] = zero &+ UInt8(minute % 10)
            buf[16] = 58 // ':'
            buf[17] = zero &+ UInt8(second / 10)
            buf[18] = zero &+ UInt8(second % 10)
            buf[19] = 46 // '.'
            buf[20] = zero &+ UInt8(ms / 100)
            buf[21] = zero &+ UInt8((ms / 10) % 10)
            buf[22] = zero &+ UInt8(ms % 10)
            buf[23] = 90 // 'Z'
            return 24
        }
    }

    public func load() -> WorkspaceSnapshot? {
        try? loadIfPresent()
    }

    /// Absence is the *only* reason to create a new workspace. In particular, a
    /// protected or undecodable file is not a fresh install; leave it untouched.
    func loadIfPresent() throws -> WorkspaceSnapshot? {
        try commitGate.locked { fd, stamp in
            let loaded = try loadUnderCommitLock()
            guard loaded != nil || stamp.isEmpty else { throw OfflineLockError.notDurable }
            // A restored private manifest may arrive without the device-local lock file.
            observedPrivacyStamp = (stamp.isEmpty && (loaded?.privacyGeneration ?? 0) > 0)
                ? try commitGate.advance(fd) : stamp
            return loaded
        }
    }

    private func loadUnderCommitLock() throws -> WorkspaceSnapshot? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        lastEncodedWorkspaceBytes = Int64(data.count)
        var loaded = try decoder.decode(WorkspaceSnapshot.self, from: data)
        durablePrivacyGeneration = loaded.privacyGeneration
        durableRevisions = Set(loaded.offlineRecords.values.map(\.revision))
        durableRetiredIDs = Set(loaded.retiredOfflineIDs.keys)
        durablePrivateIDs = Set(loaded.offlineRecords.keys).union(durableRetiredIDs)
        discardRevisions(loaded.offlineCleanup.subtracting(durableRevisions))
        savedRevision = loaded.navigationRevision ?? 0
        if let bytes = try? Data(contentsOf: navigationURL),
           let nav = try? decoder.decode(WorkspaceNavigation.self, from: bytes),
           nav.spaceID == loaded.space.id, nav.revision > savedRevision {
            latestNavigation = nav
            nav.apply(to: &loaded)
        }
        return loaded
    }

    func saveNavigation(_ nav: WorkspaceNavigation) throws {
        guard nav.revision > savedRevision, nav.revision > (latestNavigation?.revision ?? 0) else { return }
        var nav = nav
        // Preserve views recorded before an unclean exit until a full checkpoint.
        if let previous = latestNavigation, previous.spaceID == nav.spaceID {
            nav.viewed.merge(previous.viewed, uniquingKeysWith: max)
        }
        try encoder.encode(nav).write(to: navigationURL, options: .atomic)
        latestNavigation = nav
    }

    func stageOfflineRecord(_ record: OfflineDocumentRecord) throws {
        try commitGate.locked { _, stamp in
            guard observedPrivacyStamp == stamp else { throw OfflineLockError.changed }
            try offlineFiles.install(record)
        }
    }

    func verifyDurableOfflineRecord(id: String, owner: String, revision: UUID) throws {
        try commitGate.locked { _, stamp in
            guard observedPrivacyStamp == stamp else { throw OfflineLockError.changed }
            try verifyPrivateManifest(id: id, owner: owner, revision: revision)
        }
    }

    private func verifyPrivateManifest(id: String, owner: String, revision: UUID) throws {
        let snap = try decoder.decode(WorkspaceSnapshot.self, from: Data(contentsOf: fileURL))
        guard let record = snap.offlineRecords[id], record.owner == owner,
              record.revision == revision, record.status == .pendingCloudRemoval,
              !snap.documents.contains(where: { $0.id == id }) else { throw OfflineLockError.notDurable }
        _ = try offlineFiles.read(record)
    }

    public func scheduleSave(_ snapshot: WorkspaceSnapshot, debounceNanoseconds: UInt64 = 250_000_000) {
        guard snapshot.privacyGeneration >= durablePrivacyGeneration,
              snapshot.privacyGeneration >= (latestPendingSnapshot?.privacyGeneration ?? 0) else { return }
        latestPendingSnapshot = snapshot
        pendingSaveTask?.cancel()
        pendingSaveTask = Task {
            try? await Task.sleep(nanoseconds: debounceNanoseconds)
            guard !Task.isCancelled else { return }
            self.pendingSaveTask = nil
            if let snap = self.latestPendingSnapshot {
                self.latestPendingSnapshot = nil
                self.writeAtomic(snap)
            }
        }
    }

    public func flushNow(_ snapshot: WorkspaceSnapshot) {
        _ = flushConfirmed(snapshot)
    }

    /// Unlike ordinary background saves, a graceful quit must know whether the
    /// atomic write succeeded before it can tell AppKit to exit.
    func flushConfirmed(_ snapshot: WorkspaceSnapshot) -> Bool {
        guard snapshot.privacyGeneration >= durablePrivacyGeneration,
              snapshot.privacyGeneration >= (latestPendingSnapshot?.privacyGeneration ?? 0) else { return false }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        latestPendingSnapshot = nil
        return writeAtomic(snapshot)
    }

    @discardableResult
    private func writeAtomic(_ snapshot: WorkspaceSnapshot) -> Bool {
        (try? commitGate.locked { fd, stamp in
            if let observedPrivacyStamp {
                // Treat even a numerically higher proposed generation from a stale base as stale.
                guard observedPrivacyStamp == stamp else { return false }
            } else {
                // Direct first save into a new/legacy sandbox is supported; a private
                // workspace must first be loaded to acquire its actual current policy.
                guard stamp.isEmpty else { return false }
                if let data = try? Data(contentsOf: fileURL),
                   let header = try? decoder.decode(PrivacyHeader.self, from: data),
                   (header.privacyGeneration ?? 0) > 0 { return false }
                observedPrivacyStamp = stamp
            }
            let retired = Set(snapshot.retiredOfflineIDs.keys)
            let privateIDs = Set(snapshot.offlineRecords.keys).union(retired)
            // Privacy is monotonic, even when two asynchronous callers reserve the same generation.
            guard snapshot.privacyGeneration >= durablePrivacyGeneration,
                  durablePrivateIDs.isSubset(of: privateIDs), durableRetiredIDs.isSubset(of: retired),
                  Set(snapshot.offlineRecords.keys).isDisjoint(with: retired),
                  privateIDs.isEmpty || !snapshot.documents.contains(where: { privateIDs.contains($0.id) }) else { return false }
            for record in snapshot.offlineRecords.values where record.staged != nil && !initializedRevisions.contains(record.revision) {
                try offlineFiles.install(record)
                initializedRevisions.insert(record.revision)
            }
            // An older debounced content save can finish after a tab switch.
            var current = snapshot
            latestNavigation?.apply(to: &current)
            let data = try encoder.encode(current)
            lastEncodedWorkspaceBytes = Int64(data.count)
            if snapshot.privacyGeneration != durablePrivacyGeneration {
                observedPrivacyStamp = try commitGate.advance(fd)
            }
            try data.write(to: fileURL, options: .atomic)
            durablePrivacyGeneration = snapshot.privacyGeneration
            durablePrivateIDs = privateIDs
            durableRetiredIDs = retired
            let revisions = Set(snapshot.offlineRecords.values.map(\.revision))
            discardRevisions(durableRevisions.union(snapshot.offlineCleanup).subtracting(revisions))
            cleanedRetirements.formIntersection(snapshot.offlineCleanup)
            durableRevisions = revisions
            initializedRevisions.formIntersection(revisions)
            savedRevision = current.navigationRevision ?? 0
            if let nav = latestNavigation, nav.spaceID != current.space.id || nav.revision <= savedRevision {
                try? FileManager.default.removeItem(at: navigationURL)
                latestNavigation = nil
            }
            return true
        }) == true
    }

    private struct Counts {
        let revision: DocumentCountRevision
        let blocks: Int, pages: Int, words: Int, chars: Int
    }
    // Cache numbers, not document bodies or plaintext. An edit to one document
    // must not cause every character in every other document to be segmented.
    private var countsByDocumentID: [String: Counts] = [:]
    private(set) var lastStatsDocumentScans = 0

    private static func countDocument(_ doc: RoweDocument) -> Counts {
        var blockCount = 0, pageCount = 0, wordCount = 0, charCount = 0
        func walk(_ blocks: [Block]) {
            for block in blocks {
                blockCount += 1
                if block.textStyle == .pageRegular || block.textStyle == .pageCard {
                    pageCount += 1
                }
                let (bWords, bChars) = Self.countWordsAndChars(in: block.content)
                charCount += bChars
                wordCount += bWords
                if let table = block.tableData {
                    for row in table.cells {
                        for cell in row {
                            let (cWords, cChars) = Self.countWordsAndChars(in: cell.rawContent)
                            charCount += cChars
                            wordCount += cWords
                        }
                    }
                }
                if let collection = block.collectionData {
                    for row in collection.rows {
                        for val in row.values.values {
                            let (vWords, vChars) = Self.countWordsAndChars(in: val)
                            charCount += vChars
                            wordCount += vWords
                        }
                    }
                }
                if !block.subblocks.isEmpty {
                    walk(block.subblocks)
                }
            }
        }

        let title = Self.countWordsAndChars(in: doc.title)
        walk(doc.blocks)
        return Counts(revision: doc.countRevision, blocks: blockCount, pages: pageCount,
                      words: wordCount + title.words, chars: charCount + title.chars)
    }

    public func computeStats(
        for documents: [RoweDocument],
        isSignedIn: Bool = false,
        avatarBase64: String? = nil
    ) -> WorkspaceStats {
        var next: [String: Counts] = [:]
        next.reserveCapacity(documents.count)
        var activeCount = 0, blockCount = 0, pageCount = 0, wordCount = 0, charCount = 0
        lastStatsDocumentScans = 0
        for doc in documents where !doc.isTrashed {
            let counts: Counts
            if let cached = countsByDocumentID[doc.id], cached.revision === doc.countRevision {
                counts = cached
            } else {
                counts = Self.countDocument(doc)
                lastStatsDocumentScans += 1
            }
            next[doc.id] = counts
            activeCount += 1
            blockCount += counts.blocks
            pageCount += counts.pages
            wordCount += counts.words
            charCount += counts.chars
        }
        countsByDocumentID = next

        let fileSize = lastEncodedWorkspaceBytes > 0
            ? lastEncodedWorkspaceBytes
            : ((try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0)
        let readingMinutes = max(1, Int(ceil(Double(wordCount) / 220.0)))
        let cloudBytes: Int64
        if isSignedIn {
            let docsBytes = max(fileSize, Int64(charCount * 2))
            let avatarBytes = Int64(avatarBase64?.utf8.count ?? 0)
            cloudBytes = docsBytes + avatarBytes
        } else {
            cloudBytes = 0
        }

        return WorkspaceStats(
            storageBytes: max(fileSize, Int64(charCount * 2)),
            cloudStorageBytes: cloudBytes,
            documentCount: activeCount,
            blockCount: blockCount,
            pageCount: pageCount,
            wordCount: wordCount,
            characterCount: charCount,
            estimatedReadingMinutes: wordCount == 0 ? 0 : readingMinutes
        )
    }

    private static func countWordsAndChars(in text: String) -> (words: Int, chars: Int) {
        var words = 0
        var chars = 0
        var inWord = false
        for ch in text {
            chars += 1
            if ch.isWhitespace || ch.isNewline {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return (words, chars)
    }
}
