import Foundation
import zlib

public struct AuthUser: Codable, Hashable, Sendable {
    public let id: String
    public let email: String
    public let displayName: String
    public let avatarBase64: String?
    public let avatarMime: String?

    public init(id: String, email: String, displayName: String, avatarBase64: String? = nil, avatarMime: String? = nil) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.avatarBase64 = avatarBase64
        self.avatarMime = avatarMime
    }
}

public struct AuthSession: Codable, Hashable, Sendable {
    public var serverURL: String
    public var accessToken: String
    public var refreshToken: String
    public var user: AuthUser
    public var accessTokenExpiresAt: Date?

    public init(
        serverURL: String,
        accessToken: String,
        refreshToken: String,
        user: AuthUser,
        accessTokenExpiresAt: Date? = nil
    ) {
        self.serverURL = serverURL
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.user = user
        self.accessTokenExpiresAt = accessTokenExpiresAt ?? Self.jwtExpirationDate(for: accessToken)
    }

    /// Returns true when the access token is expired or within `leeway` seconds of expiring
    /// (defaults to 24 hours so long-lived 30-day tokens silently renew well ahead of expiry,
    /// while shorter tokens renew once <20% of their lifetime or <2m remains).
    public func isAccessTokenExpiringSoon(now: Date = Date()) -> Bool {
        guard let exp = accessTokenExpiresAt ?? Self.jwtExpirationDate(for: accessToken) else {
            return false
        }
        let remaining = exp.timeIntervalSince(now)
        // Refresh proactively whenever less than 24h remain (for 30d tokens) or < 2m remain (for short tokens).
        return remaining <= 86_400
    }

    public static func jwtExpirationDate(for jwt: String) -> Date? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = obj["exp"] as? TimeInterval else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }
}

public struct AuthAPIResponse: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Int64
    public let user: AuthUser
    public let vault: VaultKeyEnvelope?
}

public struct SyncDocumentDTO: Codable, Sendable {
    public var id: String
    public var spaceId: String
    public var folderId: String?
    public var title: String
    public var isLocked: Bool
    public var payloadJson: String?
    public var encryptedPayload: String?
    public var isStarred: Bool
    public var isTrashed: Bool
    public var version: Int64
    public var baseVersion: Int64?
    public var updatedAt: Date?
    public var deletedAt: Date?
    /// Server-only, permanent deletion fence. Absent on older servers and ordinary deletes.
    public var offlinePurged: Bool?

    public init(
        id: String,
        spaceId: String,
        folderId: String? = nil,
        title: String,
        isLocked: Bool,
        payloadJson: String? = nil,
        encryptedPayload: String? = nil,
        isStarred: Bool = false,
        isTrashed: Bool = false,
        version: Int64 = 1,
        baseVersion: Int64? = nil,
        updatedAt: Date? = nil,
        deletedAt: Date? = nil,
        offlinePurged: Bool? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.folderId = folderId
        self.title = title
        self.isLocked = isLocked
        self.payloadJson = payloadJson
        self.encryptedPayload = encryptedPayload
        self.isStarred = isStarred
        self.isTrashed = isTrashed
        self.version = version
        self.baseVersion = baseVersion
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.offlinePurged = offlinePurged
    }
}

public struct OfflineDocumentPurgeReceipt: Decodable, Sendable {
    public let id: String
    public let userId: String
    public let offlinePurged: Bool
    public let version: Int64
    public let serverTime: Int64

    func validated(for documentID: String) throws -> Self {
        guard id == documentID, !userId.isEmpty, offlinePurged, version > 0, serverTime > 0 else {
            throw BackendError.decodingFailed
        }
        return self
    }
}

public struct SyncBatchResponse: Codable, Sendable {
    public let serverTime: Int64
    public let documents: [SyncDocumentDTO]
    public let conflicts: [SyncDocumentDTO]?
    public let remoteUpdates: [SyncDocumentDTO]?
    public let watermarkSafe: Bool?
    public let hasMoreRemoteChanges: Bool?
    public var etag: String?
    public var notModified: Bool?

    public init(
        serverTime: Int64,
        documents: [SyncDocumentDTO],
        conflicts: [SyncDocumentDTO]? = nil,
        remoteUpdates: [SyncDocumentDTO]? = nil,
        watermarkSafe: Bool? = nil,
        hasMoreRemoteChanges: Bool? = nil,
        etag: String? = nil,
        notModified: Bool? = nil
    ) {
        self.serverTime = serverTime
        self.documents = documents
        self.conflicts = conflicts
        self.remoteUpdates = remoteUpdates
        self.watermarkSafe = watermarkSafe
        self.hasMoreRemoteChanges = hasMoreRemoteChanges
        self.etag = etag
        self.notModified = notModified
    }
}

public struct SingleDocumentSyncResponse: Codable, Sendable {
    public let document: SyncDocumentDTO
    public let serverTime: Int64?
    public let watermarkSafe: Bool?
}

public struct RemoteSyncEvent: Codable, Sendable {
    public let type: String
    public let docId: String?
    public let serverTime: Int64
}

public enum BackendError: Error, LocalizedError, Sendable {
    case invalidURL
    case serverError(String)
    case unauthorized
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid server URL"
        case .serverError(let msg): msg
        case .unauthorized: "Session expired — please sign in again"
        case .decodingFailed: "Unexpected response from server"
        }
    }
}

/// Async HTTP client for RoweServer (Auth, Zero-Knowledge Vault Envelope, Delta Sync, SSE Hooks, and Focus State).
public actor RoweBackendClient {
    private let session: URLSession
    private let sseSession: URLSession
    private var gzipSupportedServers: Set<String> = []

    private nonisolated static func makeFastEncoder() -> JSONEncoder {
        RoweDatabaseActor.makeFastJSONEncoder()
    }

    private nonisolated static func makeFastDecoder() -> JSONDecoder {
        RoweDatabaseActor.makeFastJSONDecoder()
    }

    private static func makeStreamingSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.timeoutIntervalForRequest = 38
        cfg.timeoutIntervalForResource = 0
        cfg.waitsForConnectivity = true
        cfg.httpAdditionalHeaders = ["Accept-Encoding": "identity"]
        return URLSession(configuration: cfg)
    }

    public init(session: URLSession = .shared) {
        self.session = session
        self.sseSession = Self.makeStreamingSession()
    }

    private var platformDeviceName: String {
        #if os(iOS)
        return "Rowe iOS"
        #else
        return "Rowe macOS"
        #endif
    }

    public func register(serverURL: String, email: String, password: String, displayName: String) async throws -> AuthAPIResponse {
        struct Body: Encodable {
            let email: String
            let password: String
            let displayName: String
            let device: String
        }
        return try await request(
            serverURL: serverURL,
            path: "/api/v1/auth/register",
            method: "POST",
            bearer: nil,
            body: Body(email: email, password: password, displayName: displayName, device: platformDeviceName)
        )
    }

    public func login(serverURL: String, email: String, password: String) async throws -> AuthAPIResponse {
        struct Body: Encodable {
            let email: String
            let password: String
            let device: String
        }
        return try await request(
            serverURL: serverURL,
            path: "/api/v1/auth/login",
            method: "POST",
            bearer: nil,
            body: Body(email: email, password: password, device: platformDeviceName)
        )
    }

    public func refresh(serverURL: String, refreshToken: String) async throws -> AuthAPIResponse {
        struct Body: Encodable {
            let refreshToken: String
            let device: String
        }
        return try await request(
            serverURL: serverURL,
            path: "/api/v1/auth/refresh",
            method: "POST",
            bearer: nil,
            body: Body(refreshToken: refreshToken, device: platformDeviceName)
        )
    }

    public struct ProfileFetchResult: Sendable {
        public let user: AuthUser?
        public let vault: VaultKeyEnvelope?
        public let etag: String?
        public let notModified: Bool
    }

    public func me(serverURL: String, accessToken: String) async throws -> (user: AuthUser, vault: VaultKeyEnvelope?) {
        let res = try await meConditional(serverURL: serverURL, accessToken: accessToken, ifNoneMatch: nil)
        guard let user = res.user else { throw BackendError.decodingFailed }
        return (user, res.vault)
    }

    public func meConditional(serverURL: String, accessToken: String, ifNoneMatch: String?) async throws -> ProfileFetchResult {
        struct Resp: Decodable, Sendable {
            let user: AuthUser
            let vault: VaultKeyEnvelope?
        }
        let base = Self.normalizeServerURL(serverURL)
        guard !base.isEmpty, let url = URL(string: base + "/api/v1/auth/me") else {
            throw BackendError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let ifNoneMatch, !ifNoneMatch.isEmpty {
            req.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BackendError.serverError("No HTTP response")
        }
        if http.value(forHTTPHeaderField: "X-Rowe-Accepts-Gzip") == "1" {
            gzipSupportedServers.insert(base)
        }
        let responseETag = http.value(forHTTPHeaderField: "ETag")
        if http.statusCode == 304 {
            return ProfileFetchResult(user: nil, vault: nil, etag: responseETag ?? ifNoneMatch, notModified: true)
        }
        if http.statusCode == 401 {
            throw BackendError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            if let errObj = try? JSONDecoder().decode([String: String].self, from: data),
               let msg = errObj["error"] {
                throw BackendError.serverError(msg)
            }
            throw BackendError.serverError("Server returned status \(http.statusCode)")
        }
        do {
            let decoded: Resp = try await Self.decodeOffActor(Resp.self, from: data)
            return ProfileFetchResult(user: decoded.user, vault: decoded.vault, etag: responseETag, notModified: false)
        } catch {
            throw BackendError.decodingFailed
        }
    }

    public func updateAvatar(serverURL: String, accessToken: String, avatarBase64: String) async throws -> AuthUser {
        struct Body: Encodable { let avatarBase64: String }
        struct Resp: Decodable { let user: AuthUser }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/auth/avatar",
            method: "PUT",
            bearer: accessToken,
            body: Body(avatarBase64: avatarBase64)
        )
        return resp.user
    }

    public func deleteAvatar(serverURL: String, accessToken: String) async throws -> AuthUser {
        struct Resp: Decodable { let user: AuthUser }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/auth/avatar",
            method: "DELETE",
            bearer: accessToken,
            body: Optional<String>.none
        )
        return resp.user
    }

    public func logout(serverURL: String, refreshToken: String) async {
        struct Body: Encodable { let refreshToken: String }
        struct Ack: Decodable { let ok: Bool }
        let _: Ack? = try? await request(
            serverURL: serverURL,
            path: "/api/v1/auth/logout",
            method: "POST",
            bearer: nil,
            body: Body(refreshToken: refreshToken)
        )
    }

    public func putVault(serverURL: String, accessToken: String, envelope: VaultKeyEnvelope) async throws -> VaultKeyEnvelope? {
        struct Resp: Decodable { let vault: VaultKeyEnvelope? }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/vault",
            method: "PUT",
            bearer: accessToken,
            body: envelope
        )
        return resp.vault
    }

    public func getVault(serverURL: String, accessToken: String) async throws -> VaultKeyEnvelope? {
        struct Resp: Decodable { let vault: VaultKeyEnvelope? }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/vault",
            method: "GET",
            bearer: accessToken,
            body: Optional<String>.none
        )
        return resp.vault
    }

    public func syncPush(
        serverURL: String,
        accessToken: String,
        documents: [SyncDocumentDTO],
        deviceId: String? = nil,
        sinceMs: Int64? = nil,
        fastPush: Bool = false,
        compactAck: Bool = true
    ) async throws -> SyncBatchResponse {
        struct Body: Encodable {
            let documents: [SyncDocumentDTO]
            let sinceMs: Int64?
            let fastPush: Bool
            let compactAck: Bool
        }
        return try await request(
            serverURL: serverURL,
            path: "/api/v1/sync/push",
            method: "POST",
            bearer: accessToken,
            deviceId: deviceId,
            timeoutInterval: 60,
            body: Body(documents: documents, sinceMs: sinceMs, fastPush: fastPush, compactAck: compactAck)
        )
    }

    public func syncPull(
        serverURL: String,
        accessToken: String,
        sinceMs: Int64 = 0,
        ifNoneMatch: String? = nil
    ) async throws -> SyncBatchResponse {
        let base = Self.normalizeServerURL(serverURL)
        guard !base.isEmpty, let url = URL(string: base + "/api/v1/sync/pull?since=\(sinceMs)") else {
            throw BackendError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let ifNoneMatch, !ifNoneMatch.isEmpty {
            req.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BackendError.serverError("No HTTP response")
        }
        if http.value(forHTTPHeaderField: "X-Rowe-Accepts-Gzip") == "1" {
            gzipSupportedServers.insert(base)
        }
        let responseETag = http.value(forHTTPHeaderField: "ETag")

        if http.statusCode == 304 {
            return SyncBatchResponse(
                serverTime: sinceMs,
                documents: [],
                etag: responseETag ?? ifNoneMatch,
                notModified: true
            )
        }
        if http.statusCode == 401 {
            throw BackendError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            if let errObj = try? JSONDecoder().decode([String: String].self, from: data),
               let msg = errObj["error"] {
                throw BackendError.serverError(msg)
            }
            throw BackendError.serverError("Server returned status \(http.statusCode)")
        }

        do {
            var decoded: SyncBatchResponse = try await Self.decodeOffActor(SyncBatchResponse.self, from: data)
            decoded.etag = responseETag
            decoded.notModified = false
            return decoded
        } catch {
            throw BackendError.decodingFailed
        }
    }

    public func getDocument(
        serverURL: String,
        accessToken: String,
        id: String,
        sinceMs: Int64? = nil
    ) async throws -> SingleDocumentSyncResponse {
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw BackendError.invalidURL
        }
        let query = (sinceMs ?? 0) > 0 ? "?since=\(sinceMs!)" : ""
        return try await request(
            serverURL: serverURL,
            path: "/api/v1/documents/\(encodedId)\(query)",
            method: "GET",
            bearer: accessToken,
            timeoutInterval: 20,
            body: Optional<String>.none
        )
    }

    public func deleteDocument(serverURL: String, accessToken: String, id: String, deviceId: String? = nil) async throws {
        struct Ack: Decodable { let ok: Bool }
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw BackendError.invalidURL
        }
        let _: Ack = try await request(
            serverURL: serverURL,
            path: "/api/v1/documents/\(encodedId)",
            method: "DELETE",
            bearer: accessToken,
            deviceId: deviceId,
            body: Optional<String>.none
        )
    }

    /// Never fall back to a regular delete: it is not a durable denial of future writes.
    /// The caller also binds the receipt's userId to its captured account/server journal.
    @discardableResult
    public func purgeOfflineDocument(
        serverURL: String, accessToken: String, id: String, deviceId: String? = nil
    ) async throws -> OfflineDocumentPurgeReceipt {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard !id.isEmpty, id != ".", id != "..", id.utf8.count <= 256,
              id.unicodeScalars.allSatisfy(allowed.contains) else { throw BackendError.invalidURL }
        let receipt: OfflineDocumentPurgeReceipt = try await request(
            serverURL: serverURL, path: "/api/v1/documents/\(id)/offline",
            method: "DELETE", bearer: accessToken, deviceId: deviceId, body: Optional<String>.none
        )
        return try receipt.validated(for: id)
    }

    // MARK: - Focus Behavior Sync

    public struct FocusStateEnvelope: Codable, Sendable {
        public let stateJson: String?
        public let updatedAt: Int64
    }

    public func getFocusState(serverURL: String, accessToken: String) async throws -> FocusBehaviorState? {
        let env: FocusStateEnvelope = try await request(
            serverURL: serverURL,
            path: "/api/v1/focus/state",
            method: "GET",
            bearer: accessToken,
            body: Optional<String>.none
        )
        guard let raw = env.stateJson, !raw.isEmpty, let data = raw.data(using: .utf8) else {
            return nil
        }
        return try? Self.makeFastDecoder().decode(FocusBehaviorState.self, from: data)
    }

    public func putFocusState(serverURL: String, accessToken: String, state: FocusBehaviorState, deviceId: String? = nil) async throws -> Int64 {
        struct Body: Encodable, Sendable {
            let stateJson: String
            let updatedAt: Int64
        }
        let encoded = try Self.makeFastEncoder().encode(state)
        let jsonStr = String(data: encoded, encoding: .utf8) ?? "{}"
        let env: FocusStateEnvelope = try await request(
            serverURL: serverURL,
            path: "/api/v1/focus/state",
            method: "PUT",
            bearer: accessToken,
            deviceId: deviceId,
            body: Body(stateJson: jsonStr, updatedAt: Int64(state.updatedAt.timeIntervalSince1970 * 1000))
        )
        return env.updatedAt
    }

    public func communityBoard(serverURL: String, accessToken: String, period: RoweBoardPeriod, offset: Int) async throws -> RoweBoardPage {
        try await request(serverURL: serverURL, path: "/api/v1/leaderboard?period=\(period.rawValue)&offset=\(offset)",
                          method: "GET", bearer: accessToken, body: Optional<String>.none)
    }

    public func joinCommunityBoard(serverURL: String, accessToken: String, alias: String) async throws {
        struct Joining: Encodable { let alias: String; let consent: Bool }
        let result: RoweBoardMembership = try await request(serverURL: serverURL, path: "/api/v1/leaderboard/membership",
            method: "PUT", bearer: accessToken, body: Joining(alias: alias, consent: true))
        guard result.joined else { throw BackendError.decodingFailed }
    }

    public func setBoardBadgeSharing(serverURL: String, accessToken: String, share: Bool) async throws {
        struct Choice: Encodable { let share: Bool }
        struct Result: Decodable { let sharesWornBadge: Bool }
        let result: Result = try await request(serverURL: serverURL, path: "/api/v1/leaderboard/badge-sharing",
            method: "PUT", bearer: accessToken, body: Choice(share: share))
        guard result.sharesWornBadge == share else { throw BackendError.decodingFailed }
    }

    public func leaveCommunityBoard(serverURL: String, accessToken: String) async throws {
        let result: RoweBoardMembership = try await request(serverURL: serverURL, path: "/api/v1/leaderboard/membership",
            method: "DELETE", bearer: accessToken, body: Optional<String>.none)
        guard !result.joined else { throw BackendError.decodingFailed }
    }

    public func getAchievements(serverURL: String, accessToken: String) async throws -> RoweAchievementLedger {
        try await request(serverURL: serverURL, path: "/api/v1/achievements", method: "GET",
                          bearer: accessToken, body: Optional<String>.none)
    }

    public func mergeAchievements(serverURL: String, accessToken: String, ledger: RoweAchievementLedger, deviceId: String) async throws -> RoweAchievementLedger {
        try await request(serverURL: serverURL, path: "/api/v1/achievements", method: "PUT",
                          bearer: accessToken, deviceId: deviceId, body: ledger)
    }

    // MARK: - Folders & Server-Backed Connections Sync

    public struct SyncFolderDTO: Codable, Sendable {
        public let id: String
        public let name: String
        public let iconName: String
        public let sortOrder: Double
        public let updatedAt: Date?

        public init(id: String, name: String, iconName: String, sortOrder: Double, updatedAt: Date? = nil) {
            self.id = id
            self.name = name
            self.iconName = iconName
            self.sortOrder = sortOrder
            self.updatedAt = updatedAt
        }
    }

    public struct ConnectionDTO: Codable, Sendable {
        public let id: String
        public let kind: String
        public let name: String
        public let endpointURL: String
        public let documentScope: String
        public let selectedFolderIds: [String]?
        public let permission: String
        public let accessMode: String
        public let tokenPrefix: String?
        public let hasSecret: Bool?
        public let createdAt: Date?

        public func toItem() -> ConnectionItem {
            let resolvedKind = ConnectionKind(rawValue: kind) ?? .mcp
            let defaultMode: ConnectionAccessMode = (resolvedKind == .mcp) ? .oauthSignIn : .tokenRequired
            return ConnectionItem(
                id: id,
                kind: resolvedKind,
                name: name,
                endpointURL: endpointURL,
                documentScope: ConnectionDocumentScope(rawValue: documentScope) ?? .allDocuments,
                selectedFolderIds: selectedFolderIds ?? [],
                permission: ConnectionPermission(rawValue: permission) ?? .readAndWrite,
                accessMode: ConnectionAccessMode(rawValue: accessMode) ?? defaultMode,
                tokenPrefix: (tokenPrefix?.isEmpty == false) ? tokenPrefix : nil,
                hasSecret: hasSecret ?? false,
                isSyncedWithServer: true,
                createdAt: createdAt ?? Date()
            )
        }
    }

    public struct ConnectionMutationResponse: Decodable, Sendable {
        public let connection: ConnectionDTO
        public let secretToken: String?
    }

    public func listFolders(serverURL: String, accessToken: String) async throws -> [SyncFolderDTO] {
        struct Resp: Decodable { let folders: [SyncFolderDTO] }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/folders",
            method: "GET",
            bearer: accessToken,
            body: Optional<String>.none
        )
        return resp.folders
    }

    @discardableResult
    public func putFolders(serverURL: String, accessToken: String, folders: [Folder]) async throws -> [SyncFolderDTO] {
        struct Body: Encodable { let folders: [SyncFolderDTO] }
        struct Resp: Decodable { let folders: [SyncFolderDTO] }
        let dtos = folders.map {
            SyncFolderDTO(id: $0.id, name: $0.name, iconName: $0.iconName, sortOrder: Double($0.sortOrder), updatedAt: Date())
        }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/folders",
            method: "PUT",
            bearer: accessToken,
            body: Body(folders: dtos)
        )
        return resp.folders
    }

    public func listConnections(serverURL: String, accessToken: String) async throws -> [ConnectionItem] {
        struct Resp: Decodable { let connections: [ConnectionDTO] }
        let resp: Resp = try await request(
            serverURL: serverURL,
            path: "/api/v1/connections",
            method: "GET",
            bearer: accessToken,
            body: Optional<String>.none
        )
        return resp.connections.map { $0.toItem() }
    }

    public func createConnection(serverURL: String, accessToken: String, item: ConnectionItem) async throws -> (connection: ConnectionItem, secretToken: String?) {
        struct Body: Encodable {
            let id: String
            let kind: String
            let name: String
            let documentScope: String
            let selectedFolderIds: [String]
            let permission: String
            let accessMode: String
        }
        let resp: ConnectionMutationResponse = try await request(
            serverURL: serverURL,
            path: "/api/v1/connections",
            method: "POST",
            bearer: accessToken,
            body: Body(
                id: item.id,
                kind: item.kind.rawValue,
                name: item.name,
                documentScope: item.documentScope.rawValue,
                selectedFolderIds: item.selectedFolderIds,
                permission: item.permission.rawValue,
                accessMode: item.accessMode.rawValue
            )
        )
        let secret = (resp.secretToken?.isEmpty == false) ? resp.secretToken : nil
        return (resp.connection.toItem(), secret)
    }

    public func updateConnection(serverURL: String, accessToken: String, item: ConnectionItem, rotateSecret: Bool = false) async throws -> (connection: ConnectionItem, secretToken: String?) {
        struct Body: Encodable {
            let kind: String
            let name: String
            let documentScope: String
            let selectedFolderIds: [String]
            let permission: String
            let accessMode: String
            let rotateSecret: Bool
        }
        guard let encodedId = item.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw BackendError.invalidURL
        }
        let resp: ConnectionMutationResponse = try await request(
            serverURL: serverURL,
            path: "/api/v1/connections/\(encodedId)",
            method: "PUT",
            bearer: accessToken,
            body: Body(
                kind: item.kind.rawValue,
                name: item.name,
                documentScope: item.documentScope.rawValue,
                selectedFolderIds: item.selectedFolderIds,
                permission: item.permission.rawValue,
                accessMode: item.accessMode.rawValue,
                rotateSecret: rotateSecret
            )
        )
        let secret = (resp.secretToken?.isEmpty == false) ? resp.secretToken : nil
        return (resp.connection.toItem(), secret)
    }

    public func deleteConnection(serverURL: String, accessToken: String, id: String) async throws {
        struct Ack: Decodable { let ok: Bool }
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw BackendError.invalidURL
        }
        let _: Ack = try await request(
            serverURL: serverURL,
            path: "/api/v1/connections/\(encodedId)",
            method: "DELETE",
            bearer: accessToken,
            body: Optional<String>.none
        )
    }

    /// Opens a long-lived Server-Sent Events (SSE) stream to receive instant cross-device sync hooks.
    public func streamSyncEvents(
        serverURL: String,
        accessToken: String,
        deviceId: String? = nil,
        onConnected: (@Sendable () async -> Void)? = nil,
        onHeartbeat: (@Sendable () async -> Void)? = nil,
        onEvent: @escaping @Sendable (RemoteSyncEvent) async -> Void
    ) async throws {
        let base = Self.normalizeServerURL(serverURL)
        guard !base.isEmpty, let url = URL(string: base + "/api/v1/sync/events") else {
            throw BackendError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        // Server sends `: ping` every 15s; 38s timeout detects half-open/stalled sockets quickly.
        req.timeoutInterval = 38
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let deviceId, !deviceId.isEmpty {
            req.setValue(deviceId, forHTTPHeaderField: "X-Rowe-Device-Id")
        }

        // Use dedicated ephemeral streaming URLSession + raw byte-level LF reader (no AsyncLineSequence lookahead buffering)
        let (bytes, response) = try await sseSession.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BackendError.serverError("No HTTP response")
        }
        if http.statusCode == 401 {
            throw BackendError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw BackendError.serverError("SSE stream returned status \(http.statusCode)")
        }
        if http.value(forHTTPHeaderField: "X-Rowe-Accepts-Gzip") == "1" {
            gzipSupportedServers.insert(base)
        }

        await onConnected?()

        var lineBuffer: [UInt8] = []
        lineBuffer.reserveCapacity(256)
        let eventDecoder = Self.makeFastDecoder()
        var lastHeartbeatReportedUptime: TimeInterval = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            if byte == 0x0A { // '\n'
                if lineBuffer.last == 0x0D { lineBuffer.removeLast() } // strip '\r'
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                let nowUptime = ProcessInfo.processInfo.systemUptime
                let isDataLine = line.hasPrefix("data:")
                // Throttle heartbeat hops to @MainActor to at most once every 5s (or on actual data events)
                // so SSE comment/blank lines never bounce the main thread 2-3x per frame.
                if isDataLine || (nowUptime - lastHeartbeatReportedUptime) >= 5.0 {
                    lastHeartbeatReportedUptime = nowUptime
                    await onHeartbeat?()
                }
                guard isDataLine else { continue }
                let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard let data = jsonStr.data(using: .utf8),
                      let evt = try? eventDecoder.decode(RemoteSyncEvent.self, from: data) else {
                    continue
                }
                await onEvent(evt)
            } else {
                lineBuffer.append(byte)
            }
        }
    }

    public static func normalizeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.isEmpty && !trimmed.contains("://") {
            let isLocal = trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.0.0.1")
            trimmed = (isLocal ? "http://" : "https://") + trimmed
        }
        return trimmed
    }

    // MARK: - Transport

    private nonisolated static func encodeAndMaybeGzipOffActor<Body: Encodable & Sendable>(
        _ body: Body,
        allowGzip: Bool
    ) async throws -> (data: Data, isGzipped: Bool) {
        try await Task.detached(priority: .userInitiated) {
            let rawBody = try makeFastEncoder().encode(body)
            if allowGzip, rawBody.count > 2048, let gz = gzipCompress(rawBody), gz.count < rawBody.count {
                return (gz, true)
            }
            return (rawBody, false)
        }.value
    }

    private nonisolated static func decodeOffActor<Resp: Decodable & Sendable>(
        _ type: Resp.Type,
        from data: Data
    ) async throws -> Resp {
        // Small JSON responses decode directly without spawning a detached task;
        // multi-KB/multi-MB payloads decode off-actor on the cooperative pool.
        if data.count < 16_384 {
            return try makeFastDecoder().decode(Resp.self, from: data)
        }
        return try await Task.detached(priority: .userInitiated) {
            try makeFastDecoder().decode(Resp.self, from: data)
        }.value
    }

    private func request<Body: Encodable & Sendable, Resp: Decodable & Sendable>(
        serverURL: String,
        path: String,
        method: String,
        bearer: String?,
        deviceId: String? = nil,
        timeoutInterval: TimeInterval = 20,
        body: Body?
    ) async throws -> Resp {
        let base = Self.normalizeServerURL(serverURL)
        guard !base.isEmpty, let url = URL(string: base + path) else { throw BackendError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = timeoutInterval
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        if let bearer {
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let deviceId, !deviceId.isEmpty {
            req.setValue(deviceId, forHTTPHeaderField: "X-Rowe-Device-Id")
        }
        if let body {
            let allowGzip = gzipSupportedServers.contains(base)
            let encoded = try await Self.encodeAndMaybeGzipOffActor(body, allowGzip: allowGzip)
            req.httpBody = encoded.data
            if encoded.isGzipped {
                req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
            }
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw BackendError.serverError("No HTTP response")
        }
        if http.value(forHTTPHeaderField: "X-Rowe-Accepts-Gzip") == "1" {
            gzipSupportedServers.insert(base)
        }

        if http.statusCode == 401 {
            throw BackendError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            if let errObj = try? JSONDecoder().decode([String: String].self, from: data),
               let msg = errObj["error"] {
                throw BackendError.serverError(msg)
            }
            throw BackendError.serverError("Server returned status \(http.statusCode)")
        }

        do {
            return try await Self.decodeOffActor(Resp.self, from: data)
        } catch {
            throw BackendError.decodingFailed
        }
    }

    internal static func gzipCompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        let status = deflateInit2_(
            &stream,
            Z_BEST_SPEED,
            Z_DEFLATED,
            MAX_WBITS + 16,
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        let chunkSize = 32_768
        var compressed = Data()
        compressed.reserveCapacity(min(data.count, 65_536))
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success = data.withUnsafeBytes { rawPtr -> Bool in
            guard let base = rawPtr.bindMemory(to: Bytef.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
            stream.avail_in = uInt(data.count)
            while true {
                let writeOk = buffer.withUnsafeMutableBufferPointer { outPtr -> Int32 in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    compressed.append(buffer, count: produced)
                }
                if writeOk == Z_STREAM_END {
                    return true
                }
                if writeOk != Z_OK && !(writeOk == Z_BUF_ERROR && produced > 0) {
                    return false
                }
            }
        }
        return success ? compressed : nil
    }
}
