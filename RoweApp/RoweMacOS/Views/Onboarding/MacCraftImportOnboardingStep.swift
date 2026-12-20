import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RoweCore

public struct MacCraftImportOnboardingStep: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)?
    var onContinue: () -> Void

    @State private var isScanning = false
    @State private var isImporting = false
    @State private var preview: CraftImportPreview?
    @State private var importResult: CraftImportResult?
    @State private var options = CraftImportOptions()
    @State private var searchText = ""
    @State private var isDropTargeted = false

    private let importer = CraftImportService()

    public init(
        store: WorkspaceStore,
        onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)? = nil,
        onContinue: @escaping () -> Void
    ) {
        self.store = store
        self.onImportStateChanged = onImportStateChanged
        self.onContinue = onContinue
    }

    private var filteredDocs: [CraftPreviewDocument] {
        guard let preview else { return [] }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return preview.documents }
        return preview.documents.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            ($0.folderName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    public var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("Import from Craft")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Bring in documents, nested pages & cards, and all tasks — pending, tickmarked, and crossed.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if let result = importResult {
                resultSummaryCard(result)
            } else if isScanning {
                VStack(spacing: 10) {
                    RoweIsometricLoader(size: 22, tint: .primary)
                    Text("Scanning Craft data…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
            } else if let preview, (!preview.documents.isEmpty || !preview.standaloneTasks.isEmpty) {
                loadedPreviewBody(preview)
            } else {
                dualCardEntryBody
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 560)
        .onAppear {
            if preview == nil && !isScanning {
                scanLocalCraft()
            }
        }
    }

    // MARK: - Dual-Card Entry (Permission Recovery + Drag-Drop)

    @ViewBuilder
    private var dualCardEntryBody: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // Card 1: Local Craft App
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        RoweIcon(preview?.localAccessStatus == .needsFullDiskAccess ? "internaldrive" : "app.badge.checkmark", size: 15, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text("Local Craft App")
                            .font(.system(size: 13.5, weight: .semibold))
                    }

                    Text(
                        preview?.localAccessStatus == .needsFullDiskAccess
                            ? "macOS blocked auto-scan. Grant folder access directly or toggle Rowe off & on in Full Disk Access."
                            : "Auto-scan Craft's local cache on this Mac."
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    VStack(spacing: 6) {
                        if preview?.localAccessStatus == .needsFullDiskAccess {
                            Button {
                                grantCraftFolderAccess()
                            } label: {
                                Text("Grant Craft Folder Access…")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(Color.primary))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 6) {
                                Button {
                                    openFullDiskAccessSettings()
                                } label: {
                                    Text("Full Disk Access")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    scanLocalCraft()
                                } label: {
                                    Text("Rescan")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            Button {
                                scanLocalCraft()
                            } label: {
                                HStack(spacing: 5) {
                                    RoweIcon("arrow.clockwise", size: 11, weight: .semibold)
                                    Text("Scan Local Craft")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.primary.opacity(0.09)))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        )
                )

                // Card 2: Craft Export / TextBundle Dropzone
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        RoweIcon("square.and.arrow.down.on.square", size: 15, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text("Export / TextBundle")
                            .font(.system(size: 13.5, weight: .semibold))
                    }

                    Text("Drop a Craft Export folder, .textbundle, .zip, or .md / .json files right onto this card.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button {
                        pickCraftExport()
                    } label: {
                        HStack(spacing: 5) {
                            RoweIcon("folder.badge.plus", size: 11.5, weight: .semibold)
                            Text("Choose Folder or Files…")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.09)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 0.9, dash: [5, 4])
                                )
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.18))
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDrop(providers: providers)
                }
            }

            if let diag = preview?.diagnosticMessage, !diag.isEmpty {
                HStack(spacing: 7) {
                    RoweIcon("info.circle", size: 12)
                        .foregroundStyle(.secondary)
                    Text(diag)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    // MARK: - Loaded Preview & Tactile Options

    @ViewBuilder
    private func loadedPreviewBody(_ preview: CraftImportPreview) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Label("\(preview.totalDocumentCount) docs", systemImage: "doc.text")
                if preview.totalNestedPageCount > 0 {
                    Label("\(preview.totalNestedPageCount) nested", systemImage: "doc.on.doc")
                }
                Label("\(preview.allTasks.count) tasks", systemImage: "checkmark.circle")
                Spacer()
                Button("Change Source") {
                    self.preview = nil
                    onImportStateChanged?(false, false)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            LiquidGlassSegmentedControl(
                items: CraftImportPreset.allCases,
                selection: $options.preset,
                height: 30,
                title: \.rawValue
            )

            if options.preset == .selective {
                selectiveChecklist(preview)
            }

            // Tactile pill toggles with live counts
            HStack(spacing: 6) {
                pillToggle("Tickmarked · \(preview.totalCompletedTasks)", isOn: $options.includeCompletedTasks)
                pillToggle("Crossed · \(preview.totalCanceledTasks)", isOn: $options.includeCanceledTasks)
                pillToggle("Nested · \(preview.totalNestedPageCount)", isOn: $options.preserveNestedPages)
                pillToggle("Folders · \(preview.folders.count)", isOn: $options.preserveFolders)
            }

            Button {
                runImport(preview: preview)
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        RoweIsometricLoader(size: 15, tint: colorScheme == .dark ? .black : .white)
                    }
                    Text(isImporting ? "Importing…" : "Import from Craft")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                .frame(maxWidth: 340)
                .frame(height: 44)
                .background(Capsule().fill(Color.primary))
            }
            .buttonStyle(.plain)
            .disabled(isImporting || (options.preset == .selective && options.selectedDocumentIds.isEmpty))
        }
    }

    private func pillToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                if isOn.wrappedValue {
                    RoweIcon("checkmark", size: 9.5, weight: .bold)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn.wrappedValue ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isOn.wrappedValue ? 0.12 : 0.04))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isOn.wrappedValue ? 0.18 : 0.08), lineWidth: 0.75)
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func selectiveChecklist(_ preview: CraftImportPreview) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                RoweIcon("magnifyingglass", size: 12)
                    .foregroundStyle(.secondary)
                TextField("Filter Craft documents…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                Button(options.selectedDocumentIds.count == preview.documents.count ? "None" : "All") {
                    if options.selectedDocumentIds.count == preview.documents.count {
                        options.selectedDocumentIds.removeAll()
                    } else {
                        options.selectedDocumentIds = Set(preview.documents.map(\.id))
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredDocs) { doc in
                        let isSelected = options.selectedDocumentIds.contains(doc.id)
                        Button {
                            if isSelected {
                                options.selectedDocumentIds.remove(doc.id)
                            } else {
                                options.selectedDocumentIds.insert(doc.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                RoweIcon(isSelected ? "checkmark.circle.fill" : "circle", size: 14)
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.5))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(doc.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if let f = doc.folderName { Text(f) }
                                        if doc.subpageCount > 0 { Text("· \(doc.subpageCount) nested") }
                                        if doc.totalTaskCount > 0 { Text("· \(doc.totalTaskCount) tasks") }
                                    }
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Color.primary.opacity(0.05) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 124)
        }
    }

    @ViewBuilder
    private func resultSummaryCard(_ result: CraftImportResult) -> some View {
        VStack(spacing: 12) {
            RoweIcon("checkmark.circle.fill", size: 32)
                .foregroundStyle(Color.accentColor)
            Text("Craft Import Complete")
                .font(.system(size: 17, weight: .bold, design: .rounded))
            Text("\(result.importedDocuments) docs · \(result.importedNestedPages) nested pages/cards · \(result.importedFolders) folders\n\(result.totalTasks) tasks (\(result.importedPendingTasks) active · \(result.importedCompletedTasks) tickmarked · \(result.importedCanceledTasks) crossed)")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .padding(20)
        .frame(maxWidth: 400)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
        )
    }

    // MARK: - Actions

    private func scanLocalCraft() {
        isScanning = true
        onImportStateChanged?(true, false)
        Task {
            let scanned = await importer.scanLocalCraft(spaceId: store.space.id)
            await MainActor.run {
                preview = scanned
                options.selectedDocumentIds = Set(scanned.documents.map(\.id))
                isScanning = false
                onImportStateChanged?(false, false)
            }
        }
    }

    private func grantCraftFolderAccess() {
        let panel = NSOpenPanel()
        panel.title = "Select Craft Data Folder"
        panel.message = "Click Open to let Rowe read your local Craft documents and caches."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let craftDataURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.lukilabs.lukiapp/Data", isDirectory: true)
        if FileManager.default.fileExists(atPath: craftDataURL.path) {
            panel.directoryURL = craftDataURL
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanURLs([url])
    }

    private func openFullDiskAccessSettings() {
        let modernURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        let legacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        if let url = modernURL, NSWorkspace.shared.open(url) {
            return
        }
        if let url = legacyURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func pickCraftExport() {
        let panel = NSOpenPanel()
        panel.title = "Select Craft Export Folder, TextBundle, Zip, or Documents"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        scanURLs(panel.urls)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    scanURLs([url])
                }
            }
        }
        return matched
    }

    private func scanURLs(_ urls: [URL]) {
        isScanning = true
        onImportStateChanged?(true, false)
        Task {
            let scanned = await importer.scan(urls: urls, spaceId: store.space.id)
            await MainActor.run {
                preview = scanned
                options.selectedDocumentIds = Set(scanned.documents.map(\.id))
                isScanning = false
                onImportStateChanged?(false, false)
            }
        }
    }

    private func runImport(preview: CraftImportPreview) {
        isImporting = true
        onImportStateChanged?(true, false)
        Task {
            let result = await store.commitCraftImport(preview: preview, options: options)
            await MainActor.run {
                isImporting = false
                importResult = result
                onImportStateChanged?(false, true)
            }
        }
    }
}
