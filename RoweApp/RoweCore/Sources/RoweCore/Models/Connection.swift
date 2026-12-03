import Foundation

public enum ConnectionKind: String, Codable, CaseIterable, Sendable {
    case mcp = "MCP"
    case api = "API"
}

public enum ConnectionPermission: String, Codable, CaseIterable, Sendable {
    case readOnly = "Read Only"
    case readAndWrite = "Read and Write"
}

public enum ConnectionAccessMode: String, Codable, CaseIterable, Sendable {
    case tokenRequired = "Token Required"
    case publicAccess = "Public"
    case oauthSignIn = "OAuth (Sign-In Required)"

    public var subtitleDescription: String {
        switch self {
        case .tokenRequired:
            return "Requires a unique Bearer secret token tied to this connection"
        case .publicAccess:
            return "Secret account-bound URL with no extra header (keep URL private)"
        case .oauthSignIn:
            return "Redirects clients like ChatGPT/Claude Web through Rowe OAuth login"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "Local Only" {
            self = .oauthSignIn
        } else if let mode = Self(rawValue: raw) {
            self = mode
        } else {
            self = .tokenRequired
        }
    }
}

public enum ConnectionDocumentScope: String, Codable, CaseIterable, Sendable {
    case allDocuments = "All Documents"
    case dailyNotesAndTasks = "Tasks Only"
    case pinboardOnly = "Pinboard Only"
    case selectedFolders = "Selected Folders"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        if rawValue == "All Daily Notes and Tasks" {
            self = .dailyNotesAndTasks
        } else if let scope = Self(rawValue: rawValue) {
            self = scope
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown connection document scope: \(rawValue)")
        }
    }
}

public struct ConnectionItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var kind: ConnectionKind
    public var name: String
    public var endpointURL: String
    public var documentScope: ConnectionDocumentScope
    public var selectedFolderIds: [String]
    public var permission: ConnectionPermission
    public var accessMode: ConnectionAccessMode
    public var tokenPrefix: String?
    public var hasSecret: Bool
    public var isSyncedWithServer: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: ConnectionKind,
        name: String,
        endpointURL: String,
        documentScope: ConnectionDocumentScope = .allDocuments,
        selectedFolderIds: [String] = [],
        permission: ConnectionPermission = .readAndWrite,
        accessMode: ConnectionAccessMode = .tokenRequired,
        tokenPrefix: String? = nil,
        hasSecret: Bool = false,
        isSyncedWithServer: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.endpointURL = endpointURL
        self.documentScope = documentScope
        self.selectedFolderIds = selectedFolderIds
        self.permission = permission
        self.accessMode = accessMode
        self.tokenPrefix = tokenPrefix
        self.hasSecret = hasSecret
        self.isSyncedWithServer = isSyncedWithServer
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, endpointURL, documentScope, selectedFolderIds
        case permission, accessMode, tokenPrefix, hasSecret, isSyncedWithServer, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(ConnectionKind.self, forKey: .kind) ?? .mcp
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Connection"
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        documentScope = try c.decodeIfPresent(ConnectionDocumentScope.self, forKey: .documentScope) ?? .allDocuments
        selectedFolderIds = try c.decodeIfPresent([String].self, forKey: .selectedFolderIds) ?? []
        permission = try c.decodeIfPresent(ConnectionPermission.self, forKey: .permission) ?? .readAndWrite
        accessMode = try c.decodeIfPresent(ConnectionAccessMode.self, forKey: .accessMode) ?? .tokenRequired
        tokenPrefix = try c.decodeIfPresent(String.self, forKey: .tokenPrefix)
        hasSecret = try c.decodeIfPresent(Bool.self, forKey: .hasSecret) ?? false
        isSyncedWithServer = try c.decodeIfPresent(Bool.self, forKey: .isSyncedWithServer) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    /// Generates a ready-to-paste JSON snippet (MCP clients like Cursor/Claude/Agents) or curl command (API).
    public func clientSetupSnippet(secretToken: String? = nil) -> String {
        let tokenPlaceholder = secretToken ?? (tokenPrefix.map { "\($0)••••••••" } ?? "YOUR_BEARER_TOKEN")
        let slugKey = name
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let serverKey = slugKey.isEmpty ? "rowe" : slugKey

        if kind == .api {
            switch accessMode {
            case .publicAccess:
                return """
                # Manifest + Live REST Docs
                curl "\(endpointURL)"
                # List Today's Tasks
                curl "\(endpointURL)/tasks?date=today"
                """
            case .tokenRequired:
                return """
                curl -H "Authorization: Bearer \(tokenPlaceholder)" \\
                     "\(endpointURL)/tasks?date=today"
                """
            case .oauthSignIn:
                return """
                curl -H "Authorization: Bearer YOUR_ROWE_ACCESS_JWT" \\
                     "\(endpointURL)/tasks?date=today"
                """
            }
        }

        // MCP Streamable HTTP JSON configuration (Cursor, Claude Desktop, VS Code, Windsurf, etc.)
        switch accessMode {
        case .publicAccess:
            return """
            {
              "mcpServers": {
                "\(serverKey)": {
                  "type": "http",
                  "url": "\(endpointURL)"
                }
              }
            }
            """
        case .tokenRequired:
            return """
            {
              "mcpServers": {
                "\(serverKey)": {
                  "type": "http",
                  "url": "\(endpointURL)",
                  "headers": {
                    "Authorization": "Bearer \(tokenPlaceholder)"
                  }
                }
              }
            }
            """
        case .oauthSignIn:
            return """
            Remote MCP URL (OAuth 2.0 + PKCE):
            \(endpointURL)

            Paste directly into ChatGPT Connectors / Claude Web / Cursor — you'll be prompted to sign in with your Rowe account.
            """
        }
    }
}
