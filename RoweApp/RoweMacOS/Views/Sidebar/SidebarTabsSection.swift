import SwiftUI
import RoweCore

/// Clean open-documents switcher shown in the Workspace Sidebar only when multiple tabs/documents are open.
/// Uses fixed 30pt row heights so hovering to reveal the close button never shifts rows below.
struct SidebarTabsSection: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Bindable var store: WorkspaceStore
    @State private var hoveredTabId: String?

    private var reduceMotion: Bool {
        macMotionReduced
    }

    var body: some View {
        if store.tabs.count > 1 {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Open")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 2)

                ForEach(store.tabs) { tab in
                    let isActive = tab.id == store.activeTabId
                    let showClose = isActive || hoveredTabId == tab.id

                    // Sibling buttons, not a close button inside a row gesture. The
                    // switch action works identically for mouse, keyboard and VoiceOver.
                    ZStack(alignment: .trailing) {
                        RoweMacInteractionButton(selection: isActive) {
                            if let index = store.tabs.firstIndex(where: { $0.id == tab.id }) {
                                HapticsManager.shared.tap()
                                store.switchToTab(index: index)
                            }
                        } label: { glyph in
                            HStack(spacing: 8) {
                                glyph(iconForDestination(tab.destination), size: 15)
                                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                                    .frame(width: 16)
                                Text(store.tabTitle(for: tab.destination))
                                    .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                                    .foregroundStyle(isActive ? .primary : .secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 10)
                            .padding(.trailing, 38)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isActive ? .isSelected : [])

                        Button {
                            HapticsManager.shared.tap()
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.closeTab(id: tab.id)
                            }
                        } label: {
                            RoweIcon("xmark", size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 30)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text("Close " + store.tabTitle(for: tab.destination)))
                        .buttonStyle(RowePressScaleButtonStyle())
                        .opacity(showClose ? 1 : 0)
                        .allowsHitTesting(showClose)
                        .accessibilityHidden(!showClose)
                        .help("Close (⌘W)")
                    }
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                isActive
                                    ? Color.primary.opacity(0.09)
                                    : (hoveredTabId == tab.id ? Color.primary.opacity(0.045) : Color.clear)
                            )
                    }
                    .animation(CraftTheme.hoverEase(reduceMotion: reduceMotion), value: hoveredTabId)
                    .animation(CraftTheme.hoverEase(reduceMotion: reduceMotion), value: isActive)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredTabId = hovering ? tab.id : (hoveredTabId == tab.id ? nil : hoveredTabId)
                    }
                }

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
            }
            .transition(.roweUnblur)
        }
    }

    private func iconForDestination(_ dest: WorkspaceDestination) -> String {
        switch dest {
        case .allDocs: "doc.text"
        case .classes: "books.vertical"
        case .pinboard: "pin"
        case .tasks: "checkmark.circle"
        case .calendar: "calendar"
        case .connections: "cloud"
        case .sharedWithMe: "person.2"
        case .folder: "folder"
        case .tag: "number"
        case .trash: "trash"
        case .settings: "gearshape"
        case .document: "doc.plaintext"
        }
    }
}
