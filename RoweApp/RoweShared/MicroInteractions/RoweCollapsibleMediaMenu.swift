import SwiftUI

// MARK: - RoweCollapsibleMediaMenu (Kitesmotion Collapsible Media Menu)

/// Kitesmotion-inspired dark-smoked glass media menu that morphs smoothly between
/// compact circular icon buttons and an expanded labeled menu with a gliding
/// `matchedGeometryEffect` hover capsule and multi-part spring-snap icons.
public struct RoweCollapsibleMediaMenu: View {
    public var reduceMotion: Bool
    public var hapticEnabled: Bool
    public var onCopy: () -> Void
    public var onSave: () -> Void
    public var onFullSize: () -> Void

    @Namespace private var menuNS
    @State private var isExpanded = false
    @State private var hoveredRow: String? = nil
    @State private var triggerCopy = 0
    @State private var triggerSave = 0
    @State private var triggerFullSize = 0
    @State private var didCopy = false
    @State private var didSave = false

    public init(
        reduceMotion: Bool = false,
        hapticEnabled: Bool = true,
        onCopy: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onFullSize: @escaping () -> Void
    ) {
        self.reduceMotion = reduceMotion
        self.hapticEnabled = hapticEnabled
        self.onCopy = onCopy
        self.onSave = onSave
        self.onFullSize = onFullSize
    }

    public var body: some View {
        Group {
            if isExpanded {
                expandedMenu
            } else {
                collapsedPill
            }
        }
        .animation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion), value: isExpanded)
    }

    private var collapsedPill: some View {
        HStack(spacing: 4) {
            collapsedIconButton(
                id: "copy",
                icon: didCopy ? "checkmark" : "doc.on.doc",
                trigger: triggerCopy,
                helpText: "Copy Image"
            ) {
                triggerCopy += 1
                performCopy()
            }

            collapsedIconButton(
                id: "save",
                icon: didSave ? "checkmark" : "arrow.down.to.line",
                trigger: triggerSave,
                helpText: "Save Image"
            ) {
                triggerSave += 1
                performSave()
            }

            collapsedIconButton(
                id: "full",
                icon: "arrow.up.left.and.arrow.down.right",
                trigger: triggerFullSize,
                helpText: "Full Size"
            ) {
                triggerFullSize += 1
                RoweMicroFeedback.tap(enabled: hapticEnabled)
                onFullSize()
            }

            Button {
                RoweMicroFeedback.tap(enabled: hapticEnabled)
                withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                    isExpanded = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Expand Menu")
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.76))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                )
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
    }

    private func collapsedIconButton(
        id: String,
        icon: String,
        trigger: Int,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            RoweKineticIcon(icon, size: 13, weight: .semibold, trigger: trigger, reduceMotion: reduceMotion)
                .foregroundStyle(.white)
                .matchedGeometryEffect(id: "media-icon-\(id)", in: menuNS)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        #if os(macOS)
        .onHover { hovering in
            if hovering {
                if id == "copy" { triggerCopy += 1 }
                else if id == "save" { triggerSave += 1 }
                else if id == "full" { triggerFullSize += 1 }
            }
        }
        #endif
    }

    private var expandedMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            expandedRow(
                id: "copy",
                title: didCopy ? "Copied" : "Copy Image",
                icon: didCopy ? "checkmark" : "doc.on.doc",
                trigger: triggerCopy
            ) {
                triggerCopy += 1
                performCopy()
                collapseAfterDelay()
            }

            expandedRow(
                id: "save",
                title: didSave ? "Saved" : "Download",
                icon: didSave ? "checkmark" : "arrow.down.to.line",
                trigger: triggerSave
            ) {
                triggerSave += 1
                performSave()
                collapseAfterDelay()
            }

            expandedRow(
                id: "full",
                title: "Full Size",
                icon: "arrow.up.left.and.arrow.down.right",
                trigger: triggerFullSize
            ) {
                triggerFullSize += 1
                RoweMicroFeedback.tap(enabled: hapticEnabled)
                withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                    isExpanded = false
                }
                onFullSize()
            }
        }
        .padding(6)
        .frame(width: 158)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                )
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        #if os(macOS)
        .onHover { hovering in
            if !hovering {
                hoveredRow = nil
            }
        }
        #endif
    }

    private func expandedRow(
        id: String,
        title: String,
        icon: String,
        trigger: Int,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredRow == id
        return Button(action: action) {
            HStack(spacing: 10) {
                RoweKineticIcon(icon, size: 13.5, weight: .semibold, trigger: trigger, reduceMotion: reduceMotion)
                    .foregroundStyle(.white)
                    .matchedGeometryEffect(id: "media-icon-\(id)", in: menuNS)
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .matchedGeometryEffect(id: "mediaHoverPill", in: menuNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { hovering in
            withAnimation(RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                hoveredRow = hovering ? id : (hoveredRow == id ? nil : hoveredRow)
            }
            if hovering {
                if id == "copy" { triggerCopy += 1 }
                else if id == "save" { triggerSave += 1 }
                else if id == "full" { triggerFullSize += 1 }
            }
        }
        #endif
    }

    private func performCopy() {
        RoweMicroFeedback.snap(enabled: hapticEnabled)
        onCopy()
        withAnimation(RoweMotion.iconSnap(reduceMotion: reduceMotion)) {
            didCopy = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(RoweMotion.iconSnap(reduceMotion: reduceMotion)) {
                didCopy = false
            }
        }
    }

    private func performSave() {
        RoweMicroFeedback.snap(enabled: hapticEnabled)
        onSave()
        withAnimation(RoweMotion.iconSnap(reduceMotion: reduceMotion)) {
            didSave = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(RoweMotion.iconSnap(reduceMotion: reduceMotion)) {
                didSave = false
            }
        }
    }

    private func collapseAfterDelay() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 320_000_000)
            withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                isExpanded = false
            }
        }
    }
}
