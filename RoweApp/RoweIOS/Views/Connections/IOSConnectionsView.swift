import DistortionWavesKit
import SwiftUI
import UIKit
import RoweCore

/// Completely overhauled iOS Connections screen matching the two-card editorial layout:
/// a compact spotlight switcher card on top and a dominant atmospheric gradient card filling the screen.
struct IOSConnectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    @State private var selectedKind: ConnectionKind = .mcp
    @State private var spotlightIDs: [ConnectionKind: String] = [:]
    @State private var lastConnectionIDs: [ConnectionKind: [String]] = [:]
    @State private var activeEditor: ConnectionEditorMode?
    @State private var showAllSheet = false
    @State private var copiedId: String?
    @State private var copyResetTask: Task<Void, Never>?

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
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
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


    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var canvasBackground: Color {
        isDark
            ? Color(red: 0.05, green: 0.055, blue: 0.07)
            : Color(red: 0.96, green: 0.965, blue: 0.98)
    }

    var body: some View {
        VStack(spacing: 14) {
            minimalTopBar

            if !store.isSignedIn {
                subtleStatusLine(
                    icon: "person.crop.circle.badge.exclamationmark",
                    text: "Sign in to mint synced \(selectedKind.rawValue) URLs",
                    tint: .orange
                )
            } else if let err = store.connectionOperationError, !err.isEmpty {
                subtleStatusLine(
                    icon: "exclamationmark.triangle.fill",
                    text: err,
                    tint: .red
                )
            }

            // Card 1: Compact top switcher card
            topSpotlightCard

            // Card 2: Dominant full-height atmospheric gradient card
            bottomGradientHeroCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: store.connections.map(\.id))
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: selectedKind)
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: spotlightConnection?.id)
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
        .sheet(item: $activeEditor) { mode in
            switch mode {
            case .create(let draft):
                IOSConnectionEditorSheet(
                    store: store,
                    connection: draft,
                    isNewInitial: true,
                    accent: accent,
                    onDelete: nil,
                    onClose: { activeEditor = nil }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            case .edit(let existing):
                IOSConnectionEditorSheet(
                    store: store,
                    connection: existing,
                    isNewInitial: false,
                    accent: accent,
                    onDelete: {
                        IOSHaptics.shared.destructive()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.deleteConnection(id: existing.id)
                        }
                        activeEditor = nil
                    },
                    onClose: { activeEditor = nil }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: $showAllSheet) {
            NavigationStack {
                List {
                    ForEach(Array(activeConnections.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            IOSHaptics.shared.tap()
                            spotlightIDs[selectedKind] = item.id
                            showAllSheet = false
                            activeEditor = .edit(item)
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Color.primary.opacity(0.06)))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(scopeSummary(for: item)) · \(item.permission.rawValue)")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if item.id == spotlightConnection?.id {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 7, height: 7)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .navigationTitle("\(selectedKind.rawValue) Connections")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showAllSheet = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showAllSheet = false
                            activeEditor = .create(store.makeDraftConnection(kind: selectedKind))
                        } label: {
                            RoweIcon("plus", size: 14, weight: .semibold)
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Minimal Floating Top Bar

    private var minimalTopBar: some View {
        HStack(spacing: 10) {
            circularTopButton(icon: "arrow.left") {
                IOSHaptics.shared.tap()
                dismiss()
            }

            Spacer()

            HStack(spacing: 16) {
                minimalKindTab(.mcp)
                minimalKindTab(.api)
            }

            Spacer()

            HStack(spacing: 8) {
                if activeConnections.count > 1 {
                    circularTopButton(icon: "list.bullet") {
                        IOSHaptics.shared.tap()
                        showAllSheet = true
                    }
                }
                circularTopButton(icon: "plus") {
                    IOSHaptics.shared.tap()
                    activeEditor = .create(store.makeDraftConnection(kind: selectedKind))
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func circularTopButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoweIcon(icon, size: 15, weight: .medium)
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.09) : Color.white)
                        .shadow(color: Color.black.opacity(isDark ? 0.0 : 0.045), radius: 8, y: 2)
                )
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func minimalKindTab(_ kind: ConnectionKind) -> some View {
        let isSelected = selectedKind == kind
        return Button {
            guard selectedKind != kind else { return }
            IOSHaptics.shared.tap()
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                selectedKind = kind

            }
        } label: {
            Text(kind.rawValue)
                .font(.system(size: 14, weight: isSelected ? .semibold : .regular, design: .rounded))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.75))
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private func subtleStatusLine(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            RoweIcon(icon, size: 12, weight: .semibold)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(tint.opacity(isDark ? 0.14 : 0.09))
        )
    }

    // MARK: - Card 1: Compact Top Switcher Card

    private var topSpotlightCard: some View {
        let _ = store.lastConnectionSecretRevision
        let item = spotlightConnection
        let selectedEndpointID = item?.id

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item?.name ?? "No \(selectedKind.rawValue) yet")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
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
                                    IOSHaptics.shared.tap()
                                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        spotlightIDs[selectedKind] = item.id
                                    }
                                } label: {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                        .frame(width: 30, height: 30)
                                        .background(
                                            Circle()
                                                .fill(
                                                    isSelected
                                                        ? (isDark ? Color.white.opacity(0.18) : Color.white)
                                                        : Color.primary.opacity(isDark ? 0.06 : 0.035)
                                                )
                                                .shadow(
                                                    color: Color.black.opacity(isSelected && !isDark ? 0.08 : 0.0),
                                                    radius: 6,
                                                    y: 2
                                                )
                                        )
                                }
                                .buttonStyle(RowePressScaleStyle())
                            }
                        }
                        .padding(2)
                    }
                    .frame(maxWidth: 160, alignment: .trailing)
                }
            }

            HStack(alignment: .center, spacing: 16) {
                RoweIsometricArtwork(
                    kind: selectedKind == .mcp ? .mcpNode : .apiNode,
                    size: 74
                )
                .frame(width: 78, height: 70)

                VStack(alignment: .leading, spacing: 5) {
                    if let item {
                        let status = connectionStatus(for: item)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(status.color)
                                .frame(width: 7, height: 7)
                            Text(status.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }

                        Text("\(scopeSummary(for: item)) · \(item.permission.rawValue)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        Button {
                            IOSHaptics.shared.tap()
                            UIPasteboard.general.string = item.endpointURL
                            copiedId = item.id
                            copyResetTask?.cancel()
                            copyResetTask = Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                guard !Task.isCancelled else { return }
                                if copiedId == item.id { copiedId = nil }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                RoweIcon(copiedId == item.id ? "checkmark" : "doc.on.doc", size: 11, weight: .semibold)
                                Text(copiedId == item.id ? "Copied URL" : "Copy URL")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(copiedId == item.id ? Color.green : .primary.opacity(0.75))
                            .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(red: 0.95, green: 0.42, blue: 0.34))
                                .frame(width: 7, height: 7)
                            Text("Ready to Connect")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }

                        Text("Tap below to mint a scoped \(selectedKind.rawValue) endpoint.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.065) : Color.white)
                .shadow(color: Color.black.opacity(isDark ? 0.0 : 0.04), radius: 18, y: 6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture {
            IOSHaptics.shared.tap()
            if let item {
                activeEditor = .edit(item)
            } else {
                activeEditor = .create(store.makeDraftConnection(kind: selectedKind))
            }
        }
    }

    // MARK: - Card 2: Dominant Full-Height Atmospheric Gradient Card

    private var bottomGradientHeroCard: some View {
        let isMCP = selectedKind == .mcp
        let badgeIcons = isMCP
            ? ["sparkles", "terminal", "doc.text"]
            : ["network", "bolt.fill", "curlybraces"]

        return Button {
            IOSHaptics.shared.tap()
            activeEditor = .create(store.makeDraftConnection(kind: selectedKind))
        } label: {
            ZStack {
                editorialHeroGradientBackground(isMCP: isMCP)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isMCP ? "Rowe MCP" : "Rowe API")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.95))
                            Text(
                                activeConnections.isEmpty
                                    ? (isMCP ? "Live SSE · OAuth 2.1" : "Scoped REST · Bearer")
                                    : "\(activeConnections.count) active · \(isMCP ? "OAuth 2.1" : "REST")"
                            )
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.76))
                        }

                        Spacer()

                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                selectedKind = isMCP ? .api : .mcp

                            }
                        } label: {
                            HStack(spacing: 6) {
                                Capsule()
                                    .fill(Color.white.opacity(isMCP ? 0.92 : 0.38))
                                    .frame(width: isMCP ? 28 : 12, height: 2.5)
                                Capsule()
                                    .fill(Color.white.opacity(isMCP ? 0.38 : 0.92))
                                    .frame(width: isMCP ? 12 : 28, height: 2.5)
                            }
                            .padding(.vertical, 8)
                            .padding(.leading, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 24)

                    HStack(spacing: 12) {
                        Text(isMCP ? "Built for agents" : "Built for workflows")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.90))

                        HStack(spacing: -8) {
                            ForEach(Array(badgeIcons.enumerated()), id: \.offset) { index, symbol in
                                ZStack {
                                    Circle()
                                        .fill(Color.white.opacity(isDark ? 0.18 : 0.32))
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(0.75), lineWidth: 1.1)
                                        )
                                    RoweIcon(symbol, size: 12.5, weight: .semibold)
                                        .foregroundStyle(Color.white)
                                }
                                .frame(width: 30, height: 30)
                                .zIndex(Double(badgeIcons.count - index))
                            }
                        }
                    }
                    .padding(.bottom, 18)

                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isMCP ? "Connect, Sync,\nand Automate" : "Query, Trigger,\nand Build")
                                .font(.system(size: 27, weight: .light, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .lineSpacing(1)
                            Text(isMCP ? "MCP Endpoints" : "API Endpoints")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.white)
                        }
                        .multilineTextAlignment(.leading)

                        Spacer(minLength: 8)

                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(isDark ? 0.10 : 0.12))
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.84), lineWidth: 1.25)
                                )
                            RoweIcon("arrow.up.right", size: 20, weight: .medium)
                                .foregroundStyle(Color.white)
                        }
                        .frame(width: 58, height: 58)
                    }
                }
                .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 34, style: .continuous)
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
        .buttonStyle(RowePressScaleStyle())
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
                    endRadius: 280
                )

                RadialGradient(
                    colors: [Color(red: 0.88, green: 0.58, blue: 0.26).opacity(0.30), .clear],
                    center: .bottomLeading,
                    startRadius: 10,
                    endRadius: 300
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
                    endRadius: 260
                )

                RadialGradient(
                    colors: [Color(red: 0.98, green: 0.74, blue: 0.36).opacity(0.38), .clear],
                    center: .bottomLeading,
                    startRadius: 15,
                    endRadius: 280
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

private struct IOSConnectionsBadgeFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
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

private struct IOSConnectionEditorSheet: View {
    @Bindable var store: WorkspaceStore
    @State var connection: ConnectionItem
    @State private var isNew: Bool
    let accent: Color
    var onDelete: (() -> Void)?
    var onClose: () -> Void

    @State private var copiedURL = false
    @State private var copiedClientId = false
    @State private var copiedSecret = false
    @State private var copiedSnippet = false
    @State private var copyTask: Task<Void, Never>?
    @State private var isWorking = false
    @State private var showDeleteConfirm = false
    @State private var showCreatedWave = false
    @State private var createdWaveRevealed = false
    @State private var wavePressure = DistortionWavePressure()

    init(
        store: WorkspaceStore,
        connection: ConnectionItem,
        isNewInitial: Bool,
        accent: Color,
        onDelete: (() -> Void)?,
        onClose: @escaping () -> Void
    ) {
        self.store = store
        _connection = State(initialValue: connection)
        _isNew = State(initialValue: isNewInitial)
        self.accent = accent
        self.onDelete = onDelete
        self.onClose = onClose
    }

    private var currentSecretToken: String? {
        let _ = store.lastConnectionSecretRevision
        return store.lastIssuedConnectionSecrets[connection.id]
    }

    private var connectionWaveStyle: DistortionWaveStyle {
        var style = DistortionWaveStyle.vertical
        style.palette = .ocean
        style.cornerRadius = 28
        style.anticipation = 0.22
        style.travel = 1.05
        style.rimFade = 1.05
        style.hairlineFade = 1.15
        style.pressureResponse = 1.0
        return style
    }

    var body: some View {
        ZStack {
            NavigationStack {
            Form {
                detailsSection
                scopePermissionsSection
                if !isNew {
                    if connection.kind == .mcp {
                        mcpCredentialsSection
                    } else {
                        if connection.accessMode == .tokenRequired {
                            tokenSection
                        }
                        clientConfigSection
                    }
                }
                if onDelete != nil && !isNew {
                    deleteSection
                }
            }
            .navigationTitle(isNew ? "New \(connection.kind.rawValue)" : "Edit \(connection.kind.rawValue)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isNew ? "Cancel" : "Done") { onClose() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        RoweIsometricLoader(size: 18)
                    } else {
                        Button(isNew ? "Create" : "Save") {
                            Task { await saveAction() }
                        }
                        .fontWeight(.semibold)
                        .distortionWavePressure(wavePressure)
                        .disabled(connection.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .confirmationDialog(
                "Delete Connection?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete \(connection.name)", role: .destructive) {
                    onDelete?()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Any AI assistant or automation using this endpoint will immediately lose access.")
            }
        }

            if showCreatedWave {
                GeometryReader { geo in
                    let topSource = CGRect(
                        x: max(geo.size.width - 120, geo.size.width * 0.65),
                        y: 12,
                        width: 96,
                        height: 36
                    )
                    DistortionWave(
                        isRevealed: createdWaveRevealed,
                        source: topSource,
                        pressure: wavePressure,
                        style: connectionWaveStyle,
                        onLaunch: { _ in
                            IOSHaptics.shared.taskComplete()
                        },
                        onFinish: {
                            withAnimation(.easeOut(duration: 0.22)) {
                                showCreatedWave = false
                                createdWaveRevealed = false
                            }
                        }
                    ) {
                        Color(uiColor: .systemBackground)
                    } revealed: {
                        VStack(spacing: 14) {
                            Spacer()
                            ConnectionsHeroArtwork(accentColor: accent)
                                .frame(width: 96, height: 96)
                            Text("\(connection.kind.rawValue) Ready")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)
                            Text("Your endpoint and credentials are ready below.")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .systemBackground))
                    }
                    .ignoresSafeArea()
                    .onAppear {
                        DispatchQueue.main.async {
                            createdWaveRevealed = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.95) {
                            if showCreatedWave {
                                withAnimation(.easeOut(duration: 0.22)) {
                                    showCreatedWave = false
                                    createdWaveRevealed = false
                                }
                            }
                        }
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var detailsSection: some View {
        Section("Connection Details") {
            TextField("Connection Name", text: $connection.name)
            if connection.kind == .api || isNew {
                Button {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = connection.endpointURL
                    copiedURL = true
                    scheduleCopyReset { copiedURL = false }
                } label: {
                    HStack {
                        Text(connection.kind == .mcp ? "MCP server URL" : "Endpoint URL")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(copiedURL ? "Copied!" : connection.endpointURL)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(copiedURL ? .green : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var scopePermissionsSection: some View {
        Section {
            Picker("Documents", selection: $connection.documentScope) {
                ForEach(ConnectionDocumentScope.allCases, id: \.self) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            if connection.documentScope == .selectedFolders {
                selectedFoldersRows
            }
            Picker("Permission", selection: $connection.permission) {
                ForEach(ConnectionPermission.allCases, id: \.self) { perm in
                    Text(perm.rawValue).tag(perm)
                }
            }
            Picker("Access Mode", selection: $connection.accessMode) {
                ForEach(ConnectionAccessMode.availableModes(for: connection.kind), id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
        } header: {
            Text("Scope & Permissions")
        } footer: {
            Text(connection.accessMode.subtitleDescription)
        }
    }

    @ViewBuilder
    private var mcpCredentialsSection: some View {
        Section {
            Button {
                IOSHaptics.shared.tap()
                UIPasteboard.general.string = connection.endpointURL
                copiedURL = true
                scheduleCopyReset { copiedURL = false }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(copiedURL ? "Copied MCP server URL!" : "MCP server URL")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(copiedURL ? .green : .primary)
                        Text(connection.endpointURL)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    RoweIcon(copiedURL ? "checkmark" : "doc.on.doc", size: 15)
                        .foregroundStyle(copiedURL ? .green : .secondary)
                }
            }

            if connection.accessMode != .publicAccess {
                Button {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = connection.oauthClientId
                    copiedClientId = true
                    scheduleCopyReset { copiedClientId = false }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(copiedClientId ? "Copied Client ID!" : "Client ID")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(copiedClientId ? .green : .primary)
                            Text(connection.oauthClientId)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        RoweIcon(copiedClientId ? "checkmark" : "doc.on.doc", size: 15)
                            .foregroundStyle(copiedClientId ? .green : .secondary)
                    }
                }

                if let secret = currentSecretToken {
                    Button {
                        IOSHaptics.shared.tap()
                        UIPasteboard.general.string = secret
                        copiedSecret = true
                        scheduleCopyReset { copiedSecret = false }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copiedSecret ? "Copied Client secret!" : "Client secret")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(copiedSecret ? .green : accent)
                                Text(secret)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            RoweIcon(copiedSecret ? "checkmark" : "doc.on.doc", size: 15)
                                .foregroundStyle(copiedSecret ? .green : .secondary)
                        }
                    }
                } else if connection.hasSecret {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Client secret")
                            .font(.subheadline.weight(.semibold))
                        Text("\(connection.tokenPrefix ?? "rowe_cs_")••••••••")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } else if !store.isSignedIn {
                    Text("Sign in to generate an OAuth client secret.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Button {
                    IOSHaptics.shared.tap()
                    Task {
                        isWorking = true
                        await store.rotateConnectionSecret(id: connection.id)
                        if let refreshed = store.connections.first(where: { $0.id == connection.id }) {
                            connection = refreshed
                        }
                        isWorking = false
                    }
                } label: {
                    Label(connection.hasSecret ? "Rotate Client Secret" : "Generate Client Secret", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isWorking || !store.isSignedIn)
            }
        } header: {
            Text(connection.accessMode == .publicAccess ? "Public MCP URL" : "MCP OAuth Credentials")
        } footer: {
            if connection.accessMode != .publicAccess {
                Text("Client secrets are shown once in plaintext for security. Rotate anytime to issue a new secret.")
            }
        }
    }

    @ViewBuilder
    private var selectedFoldersRows: some View {
        if store.folders.isEmpty {
            Text("No folders created yet.")
                .foregroundStyle(.secondary)
                .font(.caption)
        } else {
            ForEach(store.folders) { folder in
                let isSelected = connection.selectedFolderIds.contains(folder.id)
                Button {
                    IOSHaptics.shared.tap()
                    if isSelected {
                        connection.selectedFolderIds.removeAll { $0 == folder.id }
                    } else {
                        connection.selectedFolderIds.append(folder.id)
                    }
                } label: {
                    HStack {
                        RoweIcon("folder", size: 15)
                            .foregroundStyle(.secondary)
                        Text(folder.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        RoweIcon(isSelected ? "checkmark.circle.fill" : "circle", size: 15)
                            .foregroundStyle(isSelected ? accent : .secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tokenSection: some View {
        Section {
            if let secret = currentSecretToken {
                Button {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = secret
                    copiedSecret = true
                    scheduleCopyReset { copiedSecret = false }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(copiedSecret ? "Copied Token!" : "Tap to Copy Bearer Token")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(copiedSecret ? .green : accent)
                            Text(secret)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        RoweIcon(copiedSecret ? "checkmark" : "doc.on.doc", size: 15)
                            .foregroundStyle(copiedSecret ? .green : .secondary)
                    }
                }
            } else if connection.hasSecret {
                Text("Active token: \(connection.tokenPrefix ?? "rowe_…")••••••••")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else if !store.isSignedIn {
                Text("Sign in to your account to generate a Bearer secret.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button {
                IOSHaptics.shared.tap()
                Task {
                    isWorking = true
                    await store.rotateConnectionSecret(id: connection.id)
                    if let refreshed = store.connections.first(where: { $0.id == connection.id }) {
                        connection = refreshed
                    }
                    isWorking = false
                }
            } label: {
                Label(connection.hasSecret ? "Rotate Secret Token" : "Generate Secret Token", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isWorking || !store.isSignedIn)
        } header: {
            Text("Authentication Secret")
        } footer: {
            Text("Tokens are shown once in plaintext for security. Rotate anytime to issue a new token.")
        }
    }

    @ViewBuilder
    private var clientConfigSection: some View {
        let snippet = connection.clientSetupSnippet(secretToken: currentSecretToken)
        Section {
            Text(snippet)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Button {
                IOSHaptics.shared.tap()
                UIPasteboard.general.string = snippet
                copiedSnippet = true
                scheduleCopyReset { copiedSnippet = false }
            } label: {
                Label(copiedSnippet ? "Copied Setup!" : "Copy Setup Snippet", systemImage: copiedSnippet ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copiedSnippet ? .green : accent)
            }
        } header: {
            Text(connection.kind == .mcp ? "Agent / Client Config" : "REST Example")
        } footer: {
            if connection.kind == .mcp {
                Text("AI agents automatically receive Rowe's live tool catalog, dynamic instructions, and `rowe://docs/agent-guide` upon connecting.")
            }
        }
    }

    @ViewBuilder
    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Delete Connection", systemImage: "trash")
            }
        }
    }

    private func scheduleCopyReset(_ reset: @escaping @MainActor () -> Void) {
        copyTask?.cancel()
        copyTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            reset()
        }
    }

    private func saveAction() async {
        isWorking = true
        if isNew {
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
            showCreatedWave = true
        } else {
            if store.isSignedIn {
                if let synced = await store.pushConnectionToBackend(connection, isCreate: !connection.isSyncedWithServer, rotateSecret: false) {
                    connection = synced
                }
            } else {
                store.updateConnection(connection)
            }
            isWorking = false
            IOSHaptics.shared.tap()
            onClose()
        }
    }
}
