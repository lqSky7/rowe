import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

/// Only Rowe task drags should light up calendar insertion targets (not URLs, selection text or file drops).
struct RoweCalendarDrag: Codable, Transferable {
    let blockID: String
    let session: UUID

    // Only this short-lived token is retained; a native cancellation has no model effect.
    @MainActor private(set) static var active: Self?

    @MainActor static func finish(_ session: UUID) {
        if active?.session == session { active = nil }
    }

    static let type = UTType(exportedAs: "app.rowe.calendar-task", conformingTo: .data)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: type) { (item: Self) in
            try JSONEncoder().encode(item)
        } importing: { data in
            try JSONDecoder().decode(Self.self, from: data)
        }
        .visibility(.ownProcess)
    }

    // The native onDrag start callback lets hover know the real source without mutating any document.
    @MainActor static func provider(id: String) -> NSItemProvider {
        let drag = RoweCalendarDrag(blockID: id, session: UUID())
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { finish in
            do { finish(try JSONEncoder().encode(drag), nil) }
            catch { finish(nil, error) }
            return nil
        }
        active = drag
        return provider
    }
}

/// Has no effect on row measurement. The native preview is the only copy which follows the pointer.
struct RoweTaskInsertionMark: View {
    let active: Bool
    let tint: Color
    let reduced: Bool

    var body: some View {
        Capsule()
            .fill(tint)
            .frame(height: 2)
            .padding(.horizontal, 8)
            .opacity(active ? 1 : 0)
            .animation(reduced ? nil : .easeOut(duration: 0.10), value: active)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
