import SwiftUI
import RoweCore

enum RoweMacIconPreviews: Equatable { case none, iconSe, allPacks }

@MainActor
struct RoweMacInteractionGlyph {
    let pulse: RoweMacIconPulse
    let pack: IconPackChoice
    let reduceMotion: Bool
    let legacyHover: Bool

    @ViewBuilder
    func callAsFunction(_ name: String, size: CGFloat, weight: Font.Weight = .medium,
                        legacySize: CGFloat? = nil) -> some View {
        if pack != .iconSe && !legacyHover {
            RoweIcon(name, size: legacySize ?? size, weight: weight)
        } else {
            RoweKineticIcon(name, size: size, weight: weight, trigger: pulse.epoch,
                            isActive: pulse.active, reduceMotion: reduceMotion, authoredOnly: !legacyHover)
        }
    }
}

/// One real Button; committed mouse, keyboard and accessibility actions all follow
/// the same path. For a navigation row the new selection owns the first pulse.
/// Re-selecting it replays without changing or re-sending the navigation action.
struct RoweMacInteractionButton<Label: View>: View {
    @Environment(\.roweIconPack) private var pack
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roweArtworkSuspended) private var suspended
    @RoweMacReducedMotion private var reduceMotion
    @State private var pulse = RoweMacIconPulse()

    let selection: Bool?
    let previews: RoweMacIconPreviews
    let hasIcon: Bool
    let hoverChanged: ((Bool) -> Void)?
    let action: () -> Void
    let label: (RoweMacInteractionGlyph) -> Label

    init(selection: Bool? = nil, previews: RoweMacIconPreviews = .none,
         hasIcon: Bool = true, hoverChanged: ((Bool) -> Void)? = nil,
         action: @escaping () -> Void, @ViewBuilder label: @escaping (RoweMacInteractionGlyph) -> Label) {
        self.selection = selection
        self.previews = previews
        self.hasIcon = hasIcon
        self.hoverChanged = hoverChanged
        self.action = action
        self.label = label
    }

    @ViewBuilder var body: some View {
        if previews == .none && hoverChanged == nil { button }
        else { button.onHover(perform: pointerChanged) }
    }

    private var button: some View {
        Button {
            if selection != false { requestCommit() }
            action()
        } label: {
            label(RoweMacInteractionGlyph(pulse: pulse, pack: pack, reduceMotion: reduceMotion,
                                          legacyHover: previews == .allPacks))
        }
        .onChange(of: selection) { _, now in
            guard let now, pack == .iconSe else { return }
            if now { requestCommit() } else { pulse.cancel() }
        }
        .onChange(of: pack) { _, _ in pulse.cancel() }
        .onChange(of: eligible) { _, allowed in if !allowed { pulse.cancel() } }
    }

    private var eligible: Bool {
        hasIcon && isEnabled && !reduceMotion && !suspended && scenePhase == .active
    }

    private func requestCommit() {
        guard eligible, pack == .iconSe else { return }
        pulse.commit()
    }

    private func pointerChanged(_ inside: Bool) {
        hoverChanged?(inside)
        guard inside else { pulse.exit(); return }
        guard eligible,
              previews == .allPacks || (previews == .iconSe && pack == .iconSe) else { return }
        pulse.enter(authored: pack == .iconSe)
    }
}
