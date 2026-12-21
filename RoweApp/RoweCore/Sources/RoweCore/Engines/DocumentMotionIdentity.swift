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

    /// Ordered IDs, not recycled indices: keep the selected/front *visible* item.
    public static func anchor(ordered: [String], visible: Set<String>, selected: Set<String>, recent: String?) -> String? {
        if let recent, visible.contains(recent), ordered.contains(recent) { return recent }
        return ordered.first { visible.contains($0) && selected.contains($0) } ?? ordered.first(where: visible.contains)
    }
}
