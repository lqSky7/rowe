import DistortionWavesKit
import SwiftUI
import UIKit
import RoweCore

/// Full-featured iOS Connections view with custom vector artwork, draft-safe creation
/// (closing without tapping Create never leaves a ghost connection), and spring+unblur motion.
struct IOSConnectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    @State private var activeEditor: ConnectionEditorMode?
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

    private var reduceMotion: Bool {
        store.settings.reduceAnimations
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("\(store.connections.count) Active")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                // Bespoke Vector Hero Card (no shader glow)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        ConnectionsHeroArtwork(accentColor: accent)
                            .frame(width: 82, height: 82)

                        VStack(alignment: .leading, spacing: 5) {
                            Text("Connect Rowe to Your Tools")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)
                            Text("Scoped MCP & REST endpoints with granular read/write access.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            IOSHaptics.shared.tap()
                            activeEditor = .create(store.makeDraftConnection(kind: .mcp))
                        } label: {
                            Label("Add MCP", systemImage: "cpu")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(RowePressScaleStyle())

                        Button {
                            IOSHaptics.shared.tap()
                            activeEditor = .create(store.makeDraftConnection(kind: .api))
                        } label: {
                            Label("Add API", systemImage: "network")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                )
                .padding(.horizontal, 18)

                if !store.isSignedIn {
                    iosBanner(
                        icon: "person.crop.circle.badge.exclamationmark",
                        text: "Sign in to mint real account-bound MCP & API URLs and sync connections across devices.",
                        tint: .orange
                    )
                    .padding(.horizontal, 18)
                } else if let err = store.connectionOperationError, !err.isEmpty {
                    iosBanner(
                        icon: "exclamationmark.triangle.fill",
                        text: err,
                        tint: .red
                    )
                    .padding(.horizontal, 18)
                }

                connectionSection(title: "MCP Connections", items: mcpConnections, kind: .mcp)
                connectionSection(title: "API Connections", items: apiConnections, kind: .api)
            }
            .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: store.connections.map(\.id))
            .padding(.bottom, 100)
        }
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: reduceMotion)
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.large)
        .task {
            await store.syncConnectionsAndFoldersFromBackend()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New MCP Connection", systemImage: "cpu") {
                        IOSHaptics.shared.tap()
                        activeEditor = .create(store.makeDraftConnection(kind: .mcp))
                    }
                    Button("New API Connection", systemImage: "network") {
                        IOSHaptics.shared.tap()
                        activeEditor = .create(store.makeDraftConnection(kind: .api))
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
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
    }

    private func iosBanner(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
                )
        )
    }

    private func connectionSection(title: String, items: [ConnectionItem], kind: ConnectionKind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    activeEditor = .create(store.makeDraftConnection(kind: kind))
                } label: {
                    Text("New")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 18)

            if items.isEmpty {
                Button {
                    IOSHaptics.shared.tap()
                    activeEditor = .create(store.makeDraftConnection(kind: kind))
                } label: {
                    HStack(spacing: 14) {
                        ConnectionKindVectorBadge(kind: kind, accentColor: accent, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No \(kind.rawValue) connections yet")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("Tap to configure a new \(kind.rawValue) endpoint")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.11), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            )
                    )
                }
                .buttonStyle(RowePressScaleStyle())
                .padding(.horizontal, 18)
                .transition(.roweUnblur)
            } else {
                VStack(spacing: 12) {
                    ForEach(items) { item in
                        connectionCard(item)
                            .transition(.roweUnblur)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func scopeSummary(for item: ConnectionItem) -> String {
        if item.documentScope == .selectedFolders {
            let count = item.selectedFolderIds.count
            return count == 1 ? "Selected Folders (1 folder)" : "Selected Folders (\(count) folders)"
        }
        return item.documentScope.rawValue
    }

    private func connectionCard(_ item: ConnectionItem) -> some View {
        let _ = store.lastConnectionSecretRevision
        let hasFreshSecret = store.lastIssuedConnectionSecrets[item.id] != nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ConnectionKindVectorBadge(kind: item.kind, accentColor: accent, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(scopeSummary(for: item))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                IOSHaptics.shared.tap()
                activeEditor = .edit(item)
            }

            // Endpoint URL pill with dedicated 44pt sibling copy button (never nested inside card button)
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(item.endpointURL)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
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
                    Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(copiedId == item.id ? Color.green : .secondary)
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.055)))

            IOSConnectionsBadgeFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                badge(item.permission.rawValue, icon: "lock")
                badge(item.accessMode.displayName, icon: "shield")
                if hasFreshSecret {
                    badge(item.kind == .mcp ? "Secret Ready" : "Token Ready", icon: "key.fill")
                } else if !item.isSyncedWithServer {
                    badge("Offline", icon: "icloud.slash")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                IOSHaptics.shared.tap()
                activeEditor = .edit(item)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }

    private func badge(_ text: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.system(size: 11.5, weight: .medium)).fixedSize()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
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
                    Image(systemName: copiedURL ? "checkmark" : "doc.on.doc")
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
                        Image(systemName: copiedClientId ? "checkmark" : "doc.on.doc")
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
                            Image(systemName: copiedSecret ? "checkmark" : "doc.on.doc")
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
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(folder.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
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
                        Image(systemName: copiedSecret ? "checkmark" : "doc.on.doc")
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
