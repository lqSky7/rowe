import Foundation

public enum RoweBoardPeriod: String, CaseIterable, Codable, Sendable {
    case week, month, year
}

/// Only transient, public presentation data. Not persisted with the workspace or badge ledger.
public struct RoweBoardRow: Decodable, Hashable, Sendable {
    public let wornBadgeId: String?
    public let alias: String
    public let rank: Int
    public let activeDays: Int
    public let isMe: Bool
}

public struct RoweBoardPage: Decodable, Sendable {
    public let sharesWornBadge: Bool?
    public let joined: Bool
    public let period: RoweBoardPeriod
    public let startUTC: String
    public let endUTC: String // Exclusive UTC date.
    public let meOffset: Int
    public let offset: Int
    public let rows: [RoweBoardRow]
    public let me: RoweBoardRow?
    public let hasMore: Bool
    public static let size = 25
}

struct RoweBoardMembership: Decodable { let joined: Bool }

/// Bind actions to the account that displayed the control, never the person who signs in next.
public struct RoweBoardScope: Equatable, Sendable {
    private let server: String
    private let user: String

    public init(_ session: AuthSession) {
        server = session.serverURL
        user = session.user.id
    }
}
