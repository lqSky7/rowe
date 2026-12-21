import AppKit
import SwiftUI
import RoweCore

/// Completely overhauled macOS Connections view matching the pure two-card editorial layout:
/// a serene spotlight switcher card paired with a dominant atmospheric gradient card.
struct ConnectionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    @State private var selectedKind: ConnectionKind = .mcp
    @State private var spotlightIDs: [ConnectionKind: String] = [:]
    @State private var lastConnectionIDs: [ConnectionKind: [String]] = [:]
    @State private var activeEditor: ConnectionEditorMode?
    @State private var showAllPopover = false
    @State private var copiedId: String?

    private enum ConnectionEditorMode: Identifiable {
        case create(ConnectionItem)
        case edit(ConnectionItem)

        var id: String {
            switch self {
            case .create(let c): return "create-\(c.id)"
            case .edit(let c): return "edit-\(c.id)"
            }
        }
    }

    private var accent: Color {
        Color(hex: store.settings.accentColor.hex)
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var canvasBackground: Color {
        isDark
            ? Color(red: 0.06, green: 0.065, blue: 0.08)
            : Color(red: 0.96, green: 0.965, blue: 0.98)
    }

    private var mcpConnections: [ConnectionItem] {
        store.connections.filter { $0.kind == .mcp }
    }

    private var apiConnections: [ConnectionItem] {
        store.connections.filter { $0.kind == .api }
    }

    private var activeConnections: [ConnectionItem] {
        selectedKind == .mcp ? mcpConnections : apiConnections
    }

    private var spotlightConnection: ConnectionItem? {
        let connections = activeConnections
        let resolved = WorkspaceNavigationPolicy.connectionID(
            selected: spotlightIDs[selectedKind], previous: lastConnectionIDs[selectedKind] ?? [], current: connections.map(\.id)
        )
        return connections.first { $0.id == resolved }
    }


    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()

            VStack(spacing: 12) {
                minimalTopBar

                if !store.isSignedIn {
                    subtleStatusLine(
                        icon: "person.crop.circle.badge.exclamationmark",
                        text: "Sign in to your Rowe account to mint real synced \(selectedKind.rawValue) URLs.",
                        tint: .orange
                    )
                    .padding(.horizontal, 28)
                } else if let err = store.connectionOperationError, !err.isEmpty {
                    subtleStatusLine(
                        icon: "exclamationmark.triangle.fill",
                        text: err,
                        tint: .red
                    )
                    .padding(.horizontal, 28)
                }

                // Pure two-card canvas filling the window with generous breathing room
                GeometryReader { geo in
                    let isWide = geo.size.width >= 760
                    if isWide {
                        HStack(spacing: 20) {
                            spotlightSwitcherCard
                                .frame(width: min(max(geo.size.width * 0.38, 320), 420))
                                .frame(maxHeight: .infinity)
                            bottomGradientHeroCard
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: 1120, maxHeight: min(max(geo.size.height - 20, 440), 620))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        VStack(spacing: 16) {
                            spotlightSwitcherCard
                            bottomGradientHeroCard
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.connections.map(\.id))
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: selectedKind)
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: spotlightConnection?.id)

            if let mode = activeEditor {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            activeEditor = nil
                        }
                    }

                switch mode {
                case .create(let draft):
                    ConnectionDetailsPopover(
                        store: store,
                        connection: draft,
                        isNewInitial: true,
                        onDelete: nil,
                        onClose: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                activeEditor = nil
                            }
                        }
                    )
                    .transition(.roweConvergeUnblur)

                case .edit(let existing):
                    ConnectionDetailsPopover(
                        store: store,
                        connection: existing,
                        isNewInitial: false,
                        onDelete: {
                            HapticsManager.shared.destructive()
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.deleteConnection(id: existing.id)
                                activeEditor = nil
                            }
                        },
                        onClose: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                activeEditor = nil
                            }
                        }
                    )
                    .transition(.roweConvergeUnblur)
                }
            }
        }
        .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: activeEditor?.id)
        .task {
            await store.syncConnectionsAndFoldersFromBackend()
        }
        .onChange(of: activeConnections.map(\.id), initial: true) { previous, current in
            // Keep the ID through a temporarily empty sync snapshot.
            guard let resolved = WorkspaceNavigationPolicy.connectionID(
                selected: spotlightIDs[selectedKind], previous: lastConnectionIDs[selectedKind] ?? previous, current: current
            ) else { return }
            spotlightIDs[selectedKind] = resolved
            lastConnectionIDs[selectedKind] = current
        }
    }

    private func openDraft(kind: ConnectionKind) {
        HapticsManager.shared.tap()
        selectedKind = kind
        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
            activeEditor = .create(store.makeDraftConnection(kind: kind))
        }
    }

    // MARK: - Minimal Top Bar

    private var minimalTopBar: some View {
        let totalCount = activeConnections.count
        return RowePageHeader(
            title: "Connections",
            subtitle: totalCount == 0
                ? "No \(selectedKind.rawValue) endpoints"
                : "\(totalCount) \(selectedKind.rawValue) \(totalCount == 1 ? "endpoint" : "endpoints")",
            isSidebarVisible: store.isLeftSidebarVisible,
            reduceMotion: reduceMotion
        ) {
            HStack(spacing: 14) {
                minimalKindTab(.mcp)
                minimalKindTab(.api)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .roweGlassCapsule(interactive: false)

            if activeConnections.count > 1 {
                circularTopButton(icon: "list.bullet", helpText: "All Connections") {
                    HapticsManager.shared.tap()
                    showAllPopover.toggle()
                }
                .popover(isPresented: $showAllPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(selectedKind.rawValue) Connections")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.top, 6)

                        ForEach(Array(activeConnections.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                HapticsManager.shared.tap()
                                spotlightIDs[selectedKind] = item.id
                                showAllPopover = false
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                    activeEditor = .edit(item)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(Color.primary.opacity(0.06)))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(scopeSummary(for: item))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                    .frame(width: 260)
                }
            }

            circularTopButton(icon: "plus", helpText: "New \(selectedKind.rawValue) Connection") {
                openDraft(kind: selectedKind)
            }
        }
    }

    private func circularTopButton(icon: String, helpText: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoweIcon(icon, size: 13.5, weight: .medium)
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.09) : Color.white)
                        .shadow(color: Color.black.opacity(isDark ? 0.0 : 0.045), radius: 7, y: 2)
                )
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .help(helpText)
    }

    private func minimalKindTab(_ kind: ConnectionKind) -> some View {
        let isSelected = selectedKind == kind
        return Button {
            guard selectedKind != kind else { return }
            HapticsManager.shared.tap()
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                selectedKind = kind

            }
        } label: {
            Text(kind.rawValue)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular, design: .rounded))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.75))
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private func subtleStatusLine(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            RoweIcon(icon, size: 12.5, weight: .semibold)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 1120)
        .background(
            Capsule()
                .fill(tint.opacity(isDark ? 0.14 : 0.08))
        )
    }

    // MARK: - Card 1: Spotlight Switcher Card

    private var spotlightSwitcherCard: some View {
        let _ = store.lastConnectionSecretRevision
        let item = spotlightConnection
        let selectedEndpointID = item?.id

        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item?.name ?? "No \(selectedKind.rawValue) yet")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.map { "#\(shortConnectionCode($0))" } ?? "#READY-TO-MINT")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !activeConnections.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(activeConnections.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = item.id == selectedEndpointID
                                Button {
                                    HapticsManager.shared.tap()
                                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        spotlightIDs[selectedKind] = item.id
                                    }
                                } label: {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                        .frame(width: 29, height: 29)
                                        .background(
                                            Circle()
                                                .fill(
                                                    isSelected
                                                        ? (isDark ? Color.white.opacity(0.18) : Color.white)
                                                        : Color.primary.opacity(isDark ? 0.06 : 0.04)
                                                )
                                                .shadow(
                                                    color: Color.black.opacity(isSelected && !isDark ? 0.08 : 0.0),
                                                    radius: 6,
                                                    y: 2
                                                )
                                        )
                                }
                                .buttonStyle(RowePressScaleButtonStyle())
                            }
                        }
                        .padding(2)
                    }
                    .frame(maxWidth: 145, alignment: .trailing)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 18) {
                RoweIsometricArtwork(
                    kind: selectedKind == .mcp ? .mcpNode : .apiNode,
                    size: 116
                )
                .frame(maxWidth: .infinity, alignment: .center)

                VStack(alignment: .leading, spacing: 6) {
                    if let item {
                        let status = connectionStatus(for: item)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(status.color)
                                .frame(width: 7.5, height: 7.5)
                            Text(status.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                        }

                        Text("\(scopeSummary(for: item)) · \(item.permission.rawValue)\n\(item.accessMode.displayName)")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(red: 0.95, green: 0.42, blue: 0.34))
                                .frame(width: 7.5, height: 7.5)
                            Text("Ready to Connect")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                        }

                        Text("Create a scoped \(selectedKind.rawValue) endpoint to connect your tools.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    }
                }
            }

            Spacer(minLength: 0)

            if let item {
                HStack(spacing: 8) {
                    Text(item.endpointURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        HapticsManager.shared.tap()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.endpointURL, forType: .string)
                        copiedId = item.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            if copiedId == item.id { copiedId = nil }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            RoweIcon(copiedId == item.id ? "checkmark" : "doc.on.doc", size: 11, weight: .semibold)
                            Text(copiedId == item.id ? "Copied" : "Copy")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(copiedId == item.id ? Color.green : .primary.opacity(0.8))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.06) : Color.white)
                .shadow(color: Color.black.opacity(isDark ? 0.0 : 0.045), radius: 18, y: 6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture {
            if let item {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    activeEditor = .edit(item)
                }
            } else {
                openDraft(kind: selectedKind)
            }
        }
    }

    // MARK: - Card 2: Dominant Atmospheric Gradient Card

    private var bottomGradientHeroCard: some View {
        let isMCP = selectedKind == .mcp
        let badgeIcons = isMCP
            ? ["sparkles", "terminal", "doc.text"]
            : ["network", "bolt.fill", "curlybraces"]

        return Button {
            openDraft(kind: selectedKind)
        } label: {
            ZStack {
                editorialHeroGradientBackground(isMCP: isMCP)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isMCP ? "Rowe MCP" : "Rowe API")
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.95))
                            Text(
                                activeConnections.isEmpty
                                    ? (isMCP ? "Live SSE · OAuth 2.1" : "Scoped REST · Bearer")
                                    : "\(activeConnections.count) active · \(isMCP ? "OAuth 2.1" : "REST")"
                            )
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.78))
                        }

                        Spacer()

                        Button {
                            HapticsManager.shared.tap()
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                selectedKind = isMCP ? .api : .mcp

                            }
                        } label: {
                            HStack(spacing: 6) {
                                Capsule()
                                    .fill(Color.white.opacity(isMCP ? 0.92 : 0.38))
                                    .frame(width: isMCP ? 30 : 12, height: 2.5)
                                Capsule()
                                    .fill(Color.white.opacity(isMCP ? 0.38 : 0.92))
                                    .frame(width: isMCP ? 12 : 30, height: 2.5)
                            }
                            .padding(.vertical, 8)
                            .padding(.leading, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 40)

                    HStack(spacing: 12) {
                        Text(isMCP ? "Built for agents" : "Built for workflows")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.90))

                        HStack(spacing: -8) {
                            ForEach(Array(badgeIcons.enumerated()), id: \.offset) { index, symbol in
                                ZStack {
                                    Circle()
                                        .fill(Color.white.opacity(isDark ? 0.18 : 0.32))
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(0.76), lineWidth: 1.1)
                                        )
                                    RoweIcon(symbol, size: 12.5, weight: .semibold)
                                        .foregroundStyle(Color.white)
                                }
                                .frame(width: 30, height: 30)
                                .zIndex(Double(badgeIcons.count - index))
                            }
                        }
                    }
                    .padding(.bottom, 20)

                    HStack(alignment: .bottom, spacing: 18) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isMCP ? "Connect, Sync,\nand Automate" : "Query, Trigger,\nand Build")
                                .font(.system(size: 32, weight: .light, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .lineSpacing(2)
                            Text(isMCP ? "MCP Endpoints" : "API Endpoints")
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.white)
                        }
                        .multilineTextAlignment(.leading)

                        Spacer(minLength: 12)

                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(isDark ? 0.10 : 0.12))
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.84), lineWidth: 1.3)
                                )
                            RoweIcon("arrow.up.right", size: 22, weight: .medium)
                                .foregroundStyle(Color.white)
                        }
                        .frame(width: 64, height: 64)
                    }
                }
                .padding(30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.45), lineWidth: 0.75)
            )
            .shadow(
                color: isDark
                    ? Color.black.opacity(0.30)
                    : Color(red: 0.90, green: 0.68, blue: 0.36).opacity(0.24),
                radius: 22,
                y: 10
            )
        }
        .buttonStyle(RowePressScaleButtonStyle())
    }

    @ViewBuilder
    private func editorialHeroGradientBackground(isMCP: Bool) -> some View {
        if isDark {
            ZStack {
                LinearGradient(
                    stops: isMCP
                        ? [
                            .init(color: Color(red: 0.11, green: 0.15, blue: 0.27), location: 0.0),
                            .init(color: Color(red: 0.17, green: 0.19, blue: 0.31), location: 0.36),
                            .init(color: Color(red: 0.27, green: 0.22, blue: 0.27), location: 0.68),
                            .init(color: Color(red: 0.44, green: 0.30, blue: 0.17), location: 1.0)
                        ]
                        : [
                            .init(color: Color(red: 0.10, green: 0.17, blue: 0.26), location: 0.0),
                            .init(color: Color(red: 0.15, green: 0.22, blue: 0.30), location: 0.38),
                            .init(color: Color(red: 0.28, green: 0.22, blue: 0.25), location: 0.70),
                            .init(color: Color(red: 0.46, green: 0.27, blue: 0.19), location: 1.0)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [Color(red: 0.42, green: 0.54, blue: 0.88).opacity(0.25), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 340
                )

                RadialGradient(
                    colors: [Color(red: 0.88, green: 0.58, blue: 0.26).opacity(0.30), .clear],
                    center: .bottomLeading,
                    startRadius: 10,
                    endRadius: 360
                )
            }
        } else {
            ZStack {
                LinearGradient(
                    stops: isMCP
                        ? [
                            .init(color: Color(red: 0.77, green: 0.84, blue: 0.98), location: 0.0),
                            .init(color: Color(red: 0.86, green: 0.89, blue: 0.97), location: 0.26),
                            .init(color: Color(red: 0.95, green: 0.90, blue: 0.83), location: 0.56),
                            .init(color: Color(red: 0.96, green: 0.80, blue: 0.55), location: 0.84),
                            .init(color: Color(red: 0.94, green: 0.73, blue: 0.42), location: 1.0)
                        ]
                        : [
                            .init(color: Color(red: 0.76, green: 0.87, blue: 0.97), location: 0.0),
                            .init(color: Color(red: 0.85, green: 0.91, blue: 0.96), location: 0.28),
                            .init(color: Color(red: 0.95, green: 0.90, blue: 0.85), location: 0.58),
                            .init(color: Color(red: 0.96, green: 0.77, blue: 0.60), location: 0.86),
                            .init(color: Color(red: 0.93, green: 0.68, blue: 0.50), location: 1.0)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [Color.white.opacity(0.34), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 320
                )

                RadialGradient(
                    colors: [Color(red: 0.98, green: 0.74, blue: 0.36).opacity(0.38), .clear],
                    center: .bottomLeading,
                    startRadius: 15,
                    endRadius: 360
                )
            }
        }
    }

    // MARK: - Helpers

    private func scopeSummary(for item: ConnectionItem) -> String {
        if item.documentScope == .selectedFolders {
            let count = item.selectedFolderIds.count
            return count == 1 ? "1 folder" : "\(count) folders"
        }
        return item.documentScope.rawValue
    }

    private func shortConnectionCode(_ item: ConnectionItem) -> String {
        let cleaned = item.id.replacingOccurrences(of: "-", with: "").uppercased()
        return String(cleaned.prefix(10))
    }

    private func connectionStatus(for item: ConnectionItem) -> (title: String, color: Color) {
        let hasFreshSecret = store.lastIssuedConnectionSecrets[item.id] != nil
        if hasFreshSecret {
            return (item.kind == .mcp ? "Secret Ready" : "Token Ready", Color(red: 0.20, green: 0.78, blue: 0.35))
        }
        if !item.isSyncedWithServer {
            return ("Offline Draft", Color(red: 0.95, green: 0.42, blue: 0.34))
        }
        if item.accessMode == .publicAccess {
            return ("Public Endpoint", Color(red: 0.20, green: 0.78, blue: 0.35))
        }
        return ("Live Endpoint", Color(red: 0.20, green: 0.78, blue: 0.35))
    }
}

private struct ConnectionsBadgeFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
            totalWidth = max(totalWidth, x - horizontalSpacing)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : totalWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

private struct ConnectionDetailsPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @State var connection: ConnectionItem
    @State private var isNew: Bool
    var onDelete: (() -> Void)?
    var onClose: () -> Void

    @State private var copiedURL = false
    @State private var copiedClientId = false
    @State private var copiedSecret = false
    @State private var copiedSnippet = false
    @State private var isWorking = false
    @State private var nameDebounceTask: Task<Void, Never>?

    init(
        store: WorkspaceStore,
        connection: ConnectionItem,
        isNewInitial: Bool,
        onDelete: (() -> Void)?,
        onClose: @escaping () -> Void
    ) {
        self.store = store
        _connection = State(initialValue: connection)
        _isNew = State(initialValue: isNewInitial)
        self.onDelete = onDelete
        self.onClose = onClose
    }

    private var canCreate: Bool {
        !connection.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking
    }

    private var currentSecretToken: String? {
        let _ = store.lastConnectionSecretRevision
        return store.lastIssuedConnectionSecrets[connection.id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isNew ? "New \(connection.kind.rawValue) Connection" : connection.name)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    onClose()
                } label: {
                    RoweIcon("xmark.circle.fill", size: 17)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.3)

            ViewThatFits(in: .vertical) {
                popoverFieldsContent
                ScrollView {
                    popoverFieldsContent
                }
                .frame(maxHeight: 490)
            }

            Divider().opacity(0.3)

            if isNew {
                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") {
                        HapticsManager.shared.tap()
                        onClose()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)

                    Button {
                        HapticsManager.shared.tap()
                        Task { await createNow() }
                    } label: {
                        HStack(spacing: 6) {
                            if isWorking {
                                RoweIsometricLoader(size: 14, tint: colorScheme == .dark ? .black : .white)
                            }
                            Text(isWorking ? "Creating…" : "Create Connection")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(canCreate ? 1.0 : 0.4)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canCreate)
                }
                .padding(.top, 2)
            } else {
                HStack {
                    if let onDelete {
                        Button(role: .destructive) {
                            onDelete()
                        } label: {
                            Label("Delete \(connection.kind.rawValue)", systemImage: "trash")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button("Done") {
                        HapticsManager.shared.tap()
                        onClose()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .padding(.top, 2)
            }
        }
        .padding(18)
        .frame(width: 500)
        .background(RoweNativeGlassBackdrop(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.85)
        )
        .shadow(color: .black.opacity(0.24), radius: 22, y: 10)
    }

    @ViewBuilder
    private var popoverFieldsContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            detailRow(icon: "character.cursor.ibeam", label: "Name") {
                TextField("Name", text: $connection.name)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .onChange(of: connection.name) { _, _ in
                        guard !isNew else { return }
                        nameDebounceTask?.cancel()
                        nameDebounceTask = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled else { return }
                            await persistExistingUpdate()
                        }
                    }
            }

            if connection.kind == .api || isNew {
                detailRow(icon: "link", label: connection.kind == .mcp ? "MCP server URL" : "Endpoint URL") {
                    Button {
                        HapticsManager.shared.tap()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(connection.endpointURL, forType: .string)
                        copiedURL = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            copiedURL = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(copiedURL ? "Copied URL!" : connection.endpointURL)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(copiedURL ? .green : .secondary)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                            RoweIcon(copiedURL ? "checkmark" : "doc.on.doc", size: 10.5)
                                .foregroundStyle(copiedURL ? .green : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            detailRow(icon: "doc.text", label: "Documents") {
                RoweGlassMenuPicker(
                    items: ConnectionDocumentScope.allCases,
                    selection: $connection.documentScope,
                    titleForItem: \.rawValue
                ) { _ in
                    if !isNew {
                        Task { await persistExistingUpdate() }
                    }
                }
            }

            if connection.documentScope == .selectedFolders {
                selectedFoldersPicker
            }

            detailRow(icon: "lock", label: "Permission") {
                RoweGlassMenuPicker(
                    items: ConnectionPermission.allCases,
                    selection: $connection.permission,
                    titleForItem: \.rawValue
                ) { _ in
                    if !isNew {
                        Task { await persistExistingUpdate() }
                    }
                }
            }

            detailRow(icon: "shield", label: "Access Mode") {
                RoweGlassMenuPicker(
                    items: ConnectionAccessMode.availableModes(for: connection.kind),
                    selection: $connection.accessMode,
                    titleForItem: \.displayName
                ) { _ in
                    if !isNew {
                        Task { await persistExistingUpdate() }
                    }
                }
            }

            Text(connection.accessMode.subtitleDescription)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !isNew {
                if connection.kind == .mcp {
                    mcpCredentialsSection
                } else {
                    if connection.accessMode == .tokenRequired {
                        tokenSection
                    }
                    clientSnippetSection
                }
            }
        }
    }

    private var selectedFoldersPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Allowed Folders")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            if store.folders.isEmpty {
                Text("No folders created yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.folders) { folder in
                        let isSelected = connection.selectedFolderIds.contains(folder.id)
                        Button {
                            HapticsManager.shared.tap()
                            if isSelected {
                                connection.selectedFolderIds.removeAll { $0 == folder.id }
                            } else {
                                connection.selectedFolderIds.append(folder.id)
                            }
                            if !isNew {
                                Task { await persistExistingUpdate() }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                RoweIcon(isSelected ? "checkmark.circle.fill" : "circle", size: 15)
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .font(.system(size: 13))
                                Text(folder.name)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    private var mcpCredentialsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            copyableFieldBox(
                label: "MCP server URL",
                value: connection.endpointURL,
                copied: copiedURL
            ) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(connection.endpointURL, forType: .string)
                copiedURL = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedURL = false }
            }

            if connection.accessMode != .publicAccess {
                copyableFieldBox(
                    label: "Client ID",
                    value: connection.oauthClientId,
                    copied: copiedClientId
                ) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(connection.oauthClientId, forType: .string)
                    copiedClientId = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedClientId = false }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Client secret")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            HapticsManager.shared.tap()
                            Task {
                                isWorking = true
                                await store.rotateConnectionSecret(id: connection.id)
                                if let refreshed = store.connections.first(where: { $0.id == connection.id }) {
                                    connection = refreshed
                                }
                                isWorking = false
                            }
                        } label: {
                            Text(isWorking ? "Rotating…" : (connection.hasSecret ? "Rotate Secret" : "Generate Secret"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking || !store.isSignedIn)
                    }

                    if let secret = currentSecretToken {
                        HStack(spacing: 8) {
                            Text(secret)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                HapticsManager.shared.tap()
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(secret, forType: .string)
                                copiedSecret = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedSecret = false }
                            } label: {
                                RoweIcon(copiedSecret ? "checkmark" : "doc.on.doc", size: 11, weight: .semibold)
                                    .foregroundStyle(copiedSecret ? .green : .secondary)
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.green.opacity(0.10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.green.opacity(0.25), lineWidth: 0.75)
                                )
                        )
                        Text("Shown once on this device. Save it now or rotate later if needed.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else if connection.hasSecret {
                        Text("\(connection.tokenPrefix ?? "rowe_cs_")•••••••• (click Rotate Secret to reveal a new secret)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                    } else if !store.isSignedIn {
                        Text("Sign in to generate an OAuth client secret.")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func copyableFieldBox(label: String, value: String, copied: Bool, onCopy: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(value)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button {
                    HapticsManager.shared.tap()
                    onCopy()
                } label: {
                    RoweIcon(copied ? "checkmark" : "doc.on.doc", size: 11, weight: .semibold)
                        .foregroundStyle(copied ? .green : .secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
        }
    }

    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Bearer Secret Token", systemImage: "key.fill")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    Task {
                        isWorking = true
                        await store.rotateConnectionSecret(id: connection.id)
                        if let refreshed = store.connections.first(where: { $0.id == connection.id }) {
                            connection = refreshed
                        }
                        isWorking = false
                    }
                } label: {
                    Text(isWorking ? "Rotating…" : (connection.hasSecret ? "Rotate Token" : "Generate Token"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(isWorking || !store.isSignedIn)
            }

            if let secret = currentSecretToken {
                HStack(spacing: 8) {
                    Text(secret)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        HapticsManager.shared.tap()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(secret, forType: .string)
                        copiedSecret = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedSecret = false
                        }
                    } label: {
                        Text(copiedSecret ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(copiedSecret ? .green : .primary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.green.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.green.opacity(0.25), lineWidth: 0.75)
                        )
                )
                Text("Shown once on this device. Save it now or rotate later if needed.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if connection.hasSecret {
                Text("Active secret: \(connection.tokenPrefix ?? "rowe_…")•••••••• (click Rotate Token to reveal a new secret)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if !store.isSignedIn {
                Text("Sign in to generate a server-verified Bearer token.")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private var clientSnippetSection: some View {
        let snippet = connection.clientSetupSnippet(secretToken: currentSecretToken)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(connection.kind == .mcp ? "Agent / Client Config" : "REST Example", systemImage: "terminal")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet, forType: .string)
                    copiedSnippet = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedSnippet = false
                    }
                } label: {
                    Label(copiedSnippet ? "Copied" : "Copy Setup", systemImage: copiedSnippet ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(copiedSnippet ? .green : Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            Text(snippet)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )

            if connection.kind == .mcp {
                Text("Agents automatically receive Rowe's live tool catalog, schema instructions, and full `rowe://docs/agent-guide` documentation upon connecting.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func createNow() async {
        isWorking = true
        if store.isSignedIn {
            if let synced = await store.pushConnectionToBackend(connection, isCreate: true, rotateSecret: false) {
                connection = synced
            } else {
                store.saveConnection(connection)
            }
        } else {
            store.saveConnection(connection)
        }
        isWorking = false
        withAnimation {
            isNew = false
        }
    }

    private func persistExistingUpdate() async {
        if store.isSignedIn {
            if let synced = await store.pushConnectionToBackend(connection, isCreate: !connection.isSyncedWithServer, rotateSecret: false) {
                connection = synced
            }
        } else {
            store.updateConnection(connection)
        }
    }

    private func detailRow<Content: View>(icon: String, label: String, @ViewBuilder trailing: () -> Content) -> some View {
        HStack(spacing: 10) {
            RoweIcon(icon, size: 12.5)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(label)
                .font(.system(size: 13))
            Spacer()
            trailing()
        }
        .padding(.vertical, 3)
    }
}
