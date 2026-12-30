import AppKit
import SwiftUI
import RoweCore

/// SwiftUI and AppKit both know how to extract an actual Image from a Label,
/// including inside native context menus. Use a static frame there; the title
/// retains localization, VoiceOver naming, and title-only / icon-only styles.
struct RoweMacIconLabel: View {
    @Environment(\.roweIconPack) private var pack
    let title: Text
    let systemName: String
    let size: CGFloat

    init(_ title: Text, icon systemName: String, size: CGFloat = 13) {
        self.title = title
        self.systemName = systemName
        self.size = size
    }

    var body: some View {
        Label { title } icon: { image }
    }

    private var image: Image {
        // Leave system symbolism under SwiftUI's font, weight and menu sizing.
        if pack != .sfSymbols,
           let rest = RoweIconRenderer.nsImage(systemName: systemName, size: size, pack: pack) {
            return Image(nsImage: rest)
        }
        return Image(systemName: systemName)
    }
}

/// Locks used native point sizing and SF's shape-to-shape replacement before
/// packs were supported on these two controls. Keep those exact optics for SF
/// rather than passing it through RoweIcon's macOS scale adjustment.
struct RoweMacLockIndicator: View {
    @Environment(\.roweIconPack) private var pack
    let name: String
    let size: CGFloat
    let reduceMotion: Bool

    var body: some View {
        if pack == .sfSymbols {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        } else {
            RoweIcon(name, size: size, weight: .semibold)
                .contentTransition(reduceMotion ? .identity : .opacity)
        }
    }
}
