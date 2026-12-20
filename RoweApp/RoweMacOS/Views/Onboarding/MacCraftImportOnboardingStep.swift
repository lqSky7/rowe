import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RoweCore

public struct MacCraftImportOnboardingStep: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var onContinue: () -> Void

    @State private var isScanning = false
    @State private var isImporting = false
    @State private var preview: CraftImportPreview?
    @State private var importResult: CraftImportResult?
    @State private var options = CraftImportOptions()
    @State private var searchText = ""
    @State private var isDropTargeted = false

    private let importer = CraftImportService()

    public init(store: WorkspaceStore, onContinue: @escaping () -> Void) {
        self.store = store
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
            VStack(spacing: 5) {
                Text("Import from Craft")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Bring in your Craft documents, nested pages & cards, and all tasks — pending, tickmarked, and crossed.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if let result = importResult {
                resultSummaryCard(result)
            } else {
                sourceAndControlsBody
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 540)
        .onAppear {
            if preview == nil && !isScanning {
                scanLocalCraft()
            }
        }
    }

    @ViewBuilder
    private var sourceAndControlsBody: some View {
        VStack(spacing: 12) {
            // Source bar + Dropzone
            HStack(spacing: 10) {
                Button {
                    pickCraftExport()
                } label: {
                    HStack(spacing: 7) {
                        RoweIcon("folder.badge.plus", size: 13, weight: .semibold)
                        Text("Choose Craft Export / TextBundle…")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.09))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    scanLocalCraft()
                } label: {
                    HStack(spacing: 6) {
                        RoweIcon("arrow.clockwise", size: 12, weight: .semibold)
                        Text("Scan Local Craft")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isScanning)
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            if isScanning {
                HStack(spacing: 10) {
                    RoweIsometricLoader(size: 18, tint: .primary)
                    Text("Scanning Craft data…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 20)
            } else if let preview, (!preview.documents.isEmpty || !preview.standaloneTasks.isEmpty) {
                // Summary pill
                HStack(spacing: 10) {
                    Label("\(preview.totalDocumentCount) docs", systemImage: "doc.text")
                    if preview.totalNestedPageCount > 0 {
                        Label("\(preview.totalNestedPageCount) nested", systemImage: "doc.on.doc")
                    }
                    Label("\(preview.allTasks.count) tasks", systemImage: "checkmark.circle")
                    Spacer()
                    Text(preview.sourceDescription)
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )

                // Preset selector
                LiquidGlassSegmentedControl(
                    items: CraftImportPreset.allCases,
                    selection: $options.preset,
                    height: 30,
                    title: \.rawValue
                )

                // Selective document list
                if options.preset == .selective {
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
                                                    if let f = doc.folderName {
                                                        Text(f)
                                                    }
                                                    if doc.subpageCount > 0 {
                                                        Text("· \(doc.subpageCount) nested")
                                                    }
                                                    if doc.totalTaskCount > 0 {
                                                        Text("· \(doc.totalTaskCount) tasks")
                                                    }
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
                        .frame(maxHeight: 130)
                    }
                }

                // Basic toggles
                HStack(spacing: 14) {
                    Toggle("Tickmarked", isOn: $options.includeCompletedTasks)
                    Toggle("Crossed", isOn: $options.includeCanceledTasks)
                    Toggle("Nested Pages", isOn: $options.preserveNestedPages)
                    Toggle("Folders", isOn: $options.preserveFolders)
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

                Button {
                    runImport(preview: preview)
                } label: {
                    HStack(spacing: 8) {
                        if isImporting {
                            RoweIsometricLoader(size: 15, tint: colorScheme == .dark ? .black : .white)
                        }
                        Text(isImporting ? "Importing…" : "Import Selected from Craft")
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: 340)
                    .frame(height: 44)
                    .background(Capsule().fill(Color.primary))
                }
                .buttonStyle(.plain)
                .disabled(isImporting || (options.preset == .selective && options.selectedDocumentIds.isEmpty))
            } else {
                VStack(spacing: 8) {
                    if preview?.localAccessStatus == .needsFullDiskAccess {
                        Text("Grant Full Disk Access in Step 4 to auto-detect Craft's local cache, or choose a Craft Export / TextBundle folder above.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        Text("Drop a Craft Export folder, .textbundle, .zip, or .md/.json files here — or click Choose Craft Export above.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.vertical, 18)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.18))
                )
            }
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
        .frame(maxWidth: 380)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
        )
    }

    private func scanLocalCraft() {
        isScanning = true
        Task {
            let scanned = await importer.scanLocalCraft(spaceId: store.space.id)
            await MainActor.run {
                preview = scanned
                options.selectedDocumentIds = Set(scanned.documents.map(\.id))
                isScanning = false
            }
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
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { urls.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !urls.isEmpty { scanURLs(urls) }
        }
        return true
    }

    private func scanURLs(_ urls: [URL]) {
        isScanning = true
        Task {
            let scanned = await importer.scan(urls: urls, spaceId: store.space.id)
            await MainActor.run {
                preview = scanned
                options.selectedDocumentIds = Set(scanned.documents.map(\.id))
                isScanning = false
            }
        }
    }

    private func runImport(preview: CraftImportPreview) {
        isImporting = true
        Task {
            let result = await store.commitCraftImport(preview: preview, options: options)
            await MainActor.run {
                isImporting = false
                importResult = result
            }
        }
    }
}
