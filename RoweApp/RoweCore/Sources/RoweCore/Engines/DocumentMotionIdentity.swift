import Foundation

/// An open can return to precisely one library in one tab. Never reuse a stale
/// card just because navigation history contains a document with the same ID.
public struct DocumentCardTrip: Equatable, Sendable {
    public let document: String
    public let tab: String
    public let library: WorkspaceDestination

    public init?(document: String, tab: String, library: WorkspaceDestination, locked: Bool) {
        guard !locked else { return nil }
        switch library {
        case .allDocs, .folder, .tag: break
        default: return nil
        }
        self.document = document
        self.tab = tab
        self.library = library
    }

    public func presents(_ route: WorkspaceDestination, in activeTab: String) -> Bool {
        activeTab == tab && route == .document(document)
    }

    public func retains(_ route: WorkspaceDestination, in activeTab: String) -> Bool {
        activeTab == tab && (route == library || route == .document(document))
    }

    /// ScrollViewReader aligns the same unit point of the item and viewport.
    /// Solve that equation using the old layout instead of snapping to its top.
    public static func viewportAnchor(item: CGRect?, viewport: CGRect?) -> CGFloat {
        guard let item, let viewport, !item.isNull, !viewport.isNull,
              item.intersects(viewport), item.height > 0, viewport.height - item.height > 1 else { return 0 }
        let fraction = (item.minY - viewport.minY) / (viewport.height - item.height)
        return fraction.isFinite ? min(1, max(0, fraction)) : 0
    }

    /// Ordered IDs, not recycled indices: keep the selected/front *visible* item.
    public static func anchor(ordered: [String], visible: Set<String>, selected: Set<String>, recent: String?) -> String? {
        if let recent, visible.contains(recent), ordered.contains(recent) { return recent }
        return ordered.first { visible.contains($0) && selected.contains($0) } ?? ordered.first(where: visible.contains)
    }
}

/// Opening may update lastViewedAt and resort the library in the *same* run
/// loop. Freeze the frame sampled at the tap for that leg. On return, require
/// the current visible source: a cached frame must never stand in for one.
public struct DocumentFlightGeometry: Sendable {
    public let tapped: PinFlightOrigin
    public init(tapped: PinFlightOrigin) { self.tapped = tapped }
    public func resolve(returning: Bool, current: PinFlightOrigin?, eligible: Bool) -> PinFlightOrigin? {
        guard eligible else { return nil }
        return returning ? current : tapped
    }
}

/// Snapshot ownership is never a server credential. Store only the boundaries
/// needed to reject a different account, backend or signed-out library.
public struct DocumentFlightOwner: Equatable, Sendable {
    public let server: String
    public let sessionServer: String?
    public let user: String?
    public init(server: String, sessionServer: String?, user: String?) {
        self.server = server
        self.sessionServer = sessionServer
        self.user = user
    }
}

public struct DocumentPreviewRevision: Equatable, Sendable {
    private let id: String
    private let space: String
    private let folder: String?
    private let title: String
    private let modified: Date
    private let style: DocumentStyle
    private let starred: Bool

    public init(_ document: RoweDocument) {
        id = document.id
        space = document.spaceId
        folder = document.folderId
        title = document.title
        modified = document.updatedAt
        style = document.style
        starred = document.isStarred
    }
}

/// The width of a hosted page includes the two nested 28 pt horizontal
/// insets on each side. Additional space only changes the host's origin.
public enum DocumentTransitionLayout {
    public static func pageWidth(viewport: CGFloat, maximum: CGFloat) -> CGFloat {
        min(viewport, maximum + 4 * 28)
    }

    public static func anchor(visible: CGRect, pane: CGSize) -> CGPoint {
        guard pane.width > 0, pane.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: min(1, max(0, visible.midX / pane.width)),
                       y: min(1, max(0, visible.midY / pane.height)))
    }
}
