import AppKit
import SwiftUI
import RoweCore

struct ConnectionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @State private var activeEditor: ConnectionEditorMode?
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

    private var reduceMotion: Bool {
        store.settings.reduceAnimations
    }

    private var mcpConnections: [ConnectionItem] {
        store.connections.filter { $0.kind == .mcp }
    }

    private var apiConnections: [ConnectionItem] {
        store.connections.filter { $0.kind == .api }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                    .padding(.leading, store.isLeftSidebarVisible ? 20 : 58)
                    .padding(.trailing, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                    .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.isLeftSidebarVisible)

                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        heroBanner

                        if !store.isSignedIn {
                            serverStatusBanner(
                                icon: "person.crop.circle.badge.exclamationmark",
                                text: "Sign in to your Rowe account to mint real account-bound MCP & API URLs and sync connections across devices.",
                                tint: .orange
                            )
                        } else if let err = store.connectionOperationError, !err.isEmpty {
                            serverStatusBanner(
                                icon: "exclamationmark.triangle.fill",
                                text: err,
                                tint: .red
                            )
                        }

                        connectionSection(
                            title: "MCP Connections",
                            subtitle: "Model Context Protocol endpoints for AI assistants",
                            items: mcpConnections,
                            kind: .mcp
                        )

                        connectionSection(
                            title: "API Connections",
                            subtitle: "REST & Webhook endpoints for automations and shortcuts",
                            items: apiConnections,
                            kind: .api
                        )
                    }
                    .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.connections.map(\.id))
                    .frame(maxWidth: 1160, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 10)
                    .padding(.bottom, 48)
                    .frame(maxWidth: .infinity)
                }
            }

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
    }

    private func openDraft(kind: ConnectionKind) {
        HapticsManager.shared.tap()
        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
            activeEditor = .create(store.makeDraftConnection(kind: kind))
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassCircleButton(systemImage: "chevron.left", helpText: "Back") {
                store.goBack()
            }

            RoweGlassCircleMenu(
                systemImage: "plus",
                helpText: "New Connection",
                size: 32,
                items: [
                    RoweGlassActionMenuItem(title: "New MCP Connection", icon: "cpu") {
                        openDraft(kind: .mcp)
                    },
                    RoweGlassActionMenuItem(title: "New API Connection", icon: "network") {
                        openDraft(kind: .api)
                    }
                ]
            )

            Text("Connections")
                .font(.system(size: 16, weight: .semibold))

            Spacer()

            Text("\(store.connections.count) Active")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .roweGlassCapsule(interactive: false)
        }
    }

    private var heroBanner: some View {
        HStack(spacing: 24) {
            ConnectionsHeroArtwork(accentColor: accent)
                .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                Text("Connect Rowe to Your Tools")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Text("Expose scoped workspace access over MCP or REST API with granular read/write permissions.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)

                HStack(spacing: 10) {
                    GlassPillButton("Add MCP Server", systemImage: "cpu") {
                        openDraft(kind: .mcp)
                    }
                    GlassPillButton("Add API Endpoint", systemImage: "network") {
                        openDraft(kind: .api)
                    }
                }
                .padding(.top, 6)
            }

            Spacer(minLength: 0)
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }

    private func connectionSection(
        title: String,
        subtitle: String,
        items: [ConnectionItem],
        kind: ConnectionKind
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15.5, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                GlassPillButton("New", systemImage: "plus") {
                    openDraft(kind: kind)
                }
            }

            if items.isEmpty {
                Button {
                    openDraft(kind: kind)
                } label: {
                    HStack(spacing: 14) {
                        ConnectionKindVectorBadge(kind: kind, accentColor: accent, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No \(kind.rawValue) connections yet")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("Click to configure your first \(kind.rawValue) endpoint")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            )
                    )
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .transition(.roweUnblur)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 16)], spacing: 16) {
                    ForEach(items) { item in
                        connectionCard(item: item)
                            .transition(.roweUnblur)
                    }
                }
            }
        }
    }

    private func serverStatusBanner(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
                )
        )
    }

    private func scopeSummary(for item: ConnectionItem) -> String {
        if item.documentScope == .selectedFolders {
            let count = item.selectedFolderIds.count
            return count == 1 ? "Selected Folders (1 folder)" : "Selected Folders (\(count) folders)"
        }
        return item.documentScope.rawValue
    }

    private func connectionCard(item: ConnectionItem) -> some View {
        let _ = store.lastConnectionSecretRevision
        let hasFreshSecret = store.lastIssuedConnectionSecrets[item.id] != nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ConnectionKindVectorBadge(kind: item.kind, accentColor: accent, size: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(scopeSummary(for: item))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    activeEditor = .edit(item)
                }
            }

            // Endpoint URL pill with sibling quick-copy button (no nested Button inside Button)
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(item.endpointURL)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button {
                    HapticsManager.shared.tap()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.endpointURL, forType: .string)
                    copiedId = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedId == item.id { copiedId = nil }
                    }
                } label: {
                    Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(copiedId == item.id ? Color.green : .secondary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy Endpoint URL")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )

            Spacer(minLength: 0)

            ConnectionsBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                badgePill(item.permission.rawValue, icon: "lock")
                badgePill(item.accessMode.displayName, icon: "shield")
                if hasFreshSecret {
                    badgePill(item.kind == .mcp ? "Secret Ready" : "Token Ready", icon: "key.fill")
                } else if !item.isSyncedWithServer {
                    badgePill("Offline Draft", icon: "icloud.slash")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    activeEditor = .edit(item)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }

    private func badgePill(_ text: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .fixedSize()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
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
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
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
                            Image(systemName: copiedURL ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5))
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
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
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
                                Image(systemName: copiedSecret ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11, weight: .semibold))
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
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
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
            Image(systemName: icon)
                .font(.system(size: 12.5))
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
