import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RoweCore

public struct MacCraftImportOnboardingStep: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var cursorNormalized: CGPoint = .zero
    var cursorState: OnboardingCursorState? = nil
    var onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)?
    var onContinue: () -> Void

    @State private var isScanning = false
    @State private var isImporting = false
    @State private var preview: CraftImportPreview?
    @State private var importResult: CraftImportResult?
    @State private var options = CraftImportOptions()
    @State private var searchText = ""
    @State private var cachedFilteredDocs: [CraftPreviewDocument] = []
    @State private var isDropTargeted = false
    @State private var visibleCardLimit: Int = 60

    private let importer = CraftImportService()

    public init(
        store: WorkspaceStore,
        cursorNormalized: CGPoint = .zero,
        cursorState: OnboardingCursorState? = nil,
        onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)? = nil,
        onContinue: @escaping () -> Void
    ) {
        self.store = store
        self.cursorNormalized = cursorNormalized
        self.cursorState = cursorState
        self.onImportStateChanged = onImportStateChanged
        self.onContinue = onContinue
    }

    private var mascotMood: RoweMascotMood {
        if importResult != nil { return .celebrating }
        if isScanning || isImporting { return .excited }
        return .helper
    }

    private func recomputeFilteredDocs() {
        guard let preview else {
            cachedFilteredDocs = []
            return
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            cachedFilteredDocs = preview.documents
        } else {
            cachedFilteredDocs = preview.documents.filter { doc in
                doc.title.localizedCaseInsensitiveContains(q)
                    || (doc.folderName?.localizedCaseInsensitiveContains(q) ?? false)
                    || doc.previewSnippet.localizedCaseInsensitiveContains(q)
            }
        }
    }

    private struct LiveImportSummary {
        let docs: Int
        let totalDocs: Int
        let tasks: Int
        let pending: Int
        let completed: Int
        let canceled: Int
        let folders: Int

        var text: String {
            var parts: [String] = []
            if docs > 0 {
                parts.append(docs == totalDocs ? "\(docs) docs" : "\(docs) of \(totalDocs) docs")
            }
            if tasks > 0 {
                var breakdown: [String] = []
                if pending > 0 { breakdown.append("\(pending) open") }
                if completed > 0 { breakdown.append("\(completed) tickmarked") }
                if canceled > 0 { breakdown.append("\(canceled) crossed") }
                if breakdown.isEmpty {
                    parts.append("\(tasks) tasks")
                } else {
                    parts.append("\(tasks) tasks (\(breakdown.joined(separator: " · ")))")
                }
            }
            if folders > 0 {
                parts.append("\(folders) \(folders == 1 ? "folder" : "folders")")
            }
            if parts.isEmpty {
                return "Nothing selected to import"
            }
            return "Will import: " + parts.joined(separator: " · ")
        }
    }

    private func computeSummary(for preview: CraftImportPreview) -> LiveImportSummary {
        let pending = preview.totalPendingTasks
        let completed = options.includeCompletedTasks ? preview.totalCompletedTasks : 0
        let canceled = options.includeCanceledTasks ? preview.totalCanceledTasks : 0
        let totalTasks = pending + completed + canceled

        switch options.preset {
        case .everything:
            return LiveImportSummary(
                docs: preview.totalDocumentCount,
                totalDocs: preview.totalDocumentCount,
                tasks: totalTasks,
                pending: pending,
                completed: completed,
                canceled: canceled,
                folders: options.preserveFolders ? preview.folders.count : 0
            )
        case .allDocs:
            return LiveImportSummary(
                docs: preview.totalDocumentCount,
                totalDocs: preview.totalDocumentCount,
                tasks: 0,
                pending: 0,
                completed: 0,
                canceled: 0,
                folders: options.preserveFolders ? preview.folders.count : 0
            )
        case .allTasks:
            return LiveImportSummary(
                docs: 0,
                totalDocs: preview.totalDocumentCount,
                tasks: totalTasks,
                pending: pending,
                completed: completed,
                canceled: canceled,
                folders: 0
            )
        case .selective:
            let selectedDocs = preview.documents.filter { options.selectedDocumentIds.contains($0.id) }
            let selPending = selectedDocs.reduce(0) { $0 + $1.pendingTaskCount }
            let selCompleted = options.includeCompletedTasks ? selectedDocs.reduce(0) { $0 + $1.completedTaskCount } : 0
            let selCanceled = options.includeCanceledTasks ? selectedDocs.reduce(0) { $0 + $1.canceledTaskCount } : 0
            let selFolderCount = options.preserveFolders
                ? Set(selectedDocs.compactMap(\.folderName)).count
                : 0
            return LiveImportSummary(
                docs: selectedDocs.count,
                totalDocs: preview.totalDocumentCount,
                tasks: selPending + selCompleted + selCanceled,
                pending: selPending,
                completed: selCompleted,
                canceled: selCanceled,
                folders: selFolderCount
            )
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let result = importResult {
                Spacer()
                resultSummaryCard(result)
                Spacer()
            } else if isScanning {
                Spacer()
                VStack(spacing: 14) {
                    RoweOnboardingMascotView(
                        mood: .excited,
                        cursorNormalized: cursorNormalized,
                        cursorState: cursorState,
                        size: 72,
                        reduceAnimations: store.settings.reduceAnimations
                    )
                    Text("Scanning Craft workspace…")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text("Reading documents, nested pages & cards, and tasks.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if let preview, (!preview.documents.isEmpty || !preview.standaloneTasks.isEmpty) {
                galleryBody(preview)
            } else {
                Spacer()
                dualCardEntryBody
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 28)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if preview == nil && !isScanning {
                scanLocalCraft()
            }
        }
        .onChange(of: searchText) { _, _ in
            visibleCardLimit = 60
            recomputeFilteredDocs()
        }
    }

    // MARK: - In-Onboarding Lazy Preview Gallery

    @ViewBuilder
    private func galleryBody(_ preview: CraftImportPreview) -> some View {
        let docs = cachedFilteredDocs
        let displayedDocs = Array(docs.prefix(visibleCardLimit))
        let remainingCount = max(0, docs.count - displayedDocs.count)
        let summary = computeSummary(for: preview)

        VStack(spacing: 12) {
            // Compact Centered Onboarding Header
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    RoweOnboardingMascotView(
                        mood: mascotMood,
                        cursorNormalized: cursorNormalized,
                        cursorState: cursorState,
                        size: 46,
                        reduceAnimations: store.settings.reduceAnimations
                    )
                    .frame(width: 58, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Import from Craft")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)

                        HStack(spacing: 6) {
                            Text("\(preview.totalDocumentCount) docs")
                            if preview.totalNestedPageCount > 0 {
                                Text("· \(preview.totalNestedPageCount) nested")
                            }
                            Text("· \(preview.allTasks.count) tasks")
                            if !preview.folders.isEmpty {
                                Text("· \(preview.folders.count) \(preview.folders.count == 1 ? "folder" : "folders")")
                            }
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        pickCraftExport()
                    } label: {
                        HStack(spacing: 5) {
                            RoweIcon("folder.badge.plus", size: 12, weight: .semibold)
                            Text("Load Export…")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                LiquidGlassSegmentedControl(
                    items: CraftImportPreset.allCases,
                    selection: $options.preset,
                    height: 32,
                    title: \.rawValue
                )
                .frame(maxWidth: 420)

                // Compact search + option pills row
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        RoweIcon("magnifyingglass", size: 12)
                            .foregroundStyle(.secondary)
                        TextField("Search \(preview.totalDocumentCount) Craft docs…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                RoweIcon("xmark.circle.fill", size: 12)
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        if options.preset == .selective {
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
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .frame(maxWidth: 260)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.055)))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            pillToggle("Tickmarked · \(preview.totalCompletedTasks)", isOn: $options.includeCompletedTasks)
                            pillToggle("Crossed · \(preview.totalCanceledTasks)", isOn: $options.includeCanceledTasks)
                            pillToggle("Nested · \(preview.totalNestedPageCount)", isOn: $options.preserveNestedPages)
                            pillToggle("Folders · \(preview.folders.count)", isOn: $options.preserveFolders)
                        }
                    }
                }

                // Optional diagnostic banner
                if let diag = preview.diagnosticMessage, !diag.isEmpty {
                    HStack(spacing: 8) {
                        RoweIcon("info.circle.fill", size: 12.5)
                            .foregroundStyle(.secondary)
                        Text(diag)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Choose Markdown / TextBundle…") {
                            pickCraftExport()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                    )
                }
            }
            .frame(maxWidth: 920)
            .padding(.horizontal, 28)

            // Lazy 120Hz Grid (or Tasks Preview)
            Group {
                if options.preset == .allTasks {
                    allTasksPreviewPane(preview)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                        .frame(maxWidth: 820)
                        .padding(.horizontal, 28)
                } else if displayedDocs.isEmpty {
                    VStack(spacing: 8) {
                        RoweIcon("doc.text", size: 26)
                            .foregroundStyle(.tertiary)
                        Text("No documents match \"\(searchText)\"")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 14, alignment: .top)],
                                spacing: 14
                            ) {
                                ForEach(displayedDocs) { doc in
                                    let isIncluded = isDocumentIncluded(doc.id)
                                    CraftImportDocCardView(
                                        previewDoc: doc,
                                        isIncluded: isIncluded,
                                        colorScheme: colorScheme,
                                        onToggle: {
                                            toggleDocumentSelection(doc.id, in: preview)
                                        }
                                    )
                                }
                            }

                            if remainingCount > 0 {
                                Button {
                                    visibleCardLimit += 60
                                } label: {
                                    Text("Show more (\(remainingCount) remaining)")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule()
                                                .fill(Color.primary.opacity(0.08))
                                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 4)
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 8)
                        .padding(.bottom, 12)
                    }
                    .frame(maxWidth: 1120)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom Onboarding CTA Bar with unmistakable live import summary
            VStack(spacing: 8) {
                Text(summary.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.055)))

                Button {
                    runImport(preview: preview)
                } label: {
                    HStack(spacing: 8) {
                        if isImporting {
                            RoweIsometricLoader(size: 15, tint: colorScheme == .dark ? .black : .white)
                        }
                        Text(isImporting ? "Importing…" : importButtonTitle(preview))
                            .font(.system(size: 15.5, weight: .semibold))
                        if !isImporting {
                            RoweIcon("arrow.right", size: 14, weight: .semibold)
                        }
                    }
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(Color.primary))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 340)
                .disabled(isImporting || (options.preset == .selective && options.selectedDocumentIds.isEmpty))
                .opacity((options.preset == .selective && options.selectedDocumentIds.isEmpty) ? 0.45 : 1.0)

                Button("Continue without importing") {
                    onContinue()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func isDocumentIncluded(_ docId: String) -> Bool {
        switch options.preset {
        case .everything, .allDocs:
            return true
        case .allTasks:
            return false
        case .selective:
            return options.selectedDocumentIds.contains(docId)
        }
    }

    private func toggleDocumentSelection(_ docId: String, in preview: CraftImportPreview) {
        if options.preset == .allTasks {
            options.selectedDocumentIds = [docId]
            options.preset = .selective
        } else if options.preset != .selective {
            options.selectedDocumentIds = Set(preview.documents.map(\.id))
            options.selectedDocumentIds.remove(docId)
            options.preset = .selective
        } else if options.selectedDocumentIds.contains(docId) {
            options.selectedDocumentIds.remove(docId)
        } else {
            options.selectedDocumentIds.insert(docId)
        }
    }

    private func importButtonTitle(_ preview: CraftImportPreview) -> String {
        switch options.preset {
        case .everything: return "Import Everything"
        case .allDocs: return "Import \(preview.totalDocumentCount) Docs"
        case .allTasks:
            let count = preview.totalPendingTasks
                + (options.includeCompletedTasks ? preview.totalCompletedTasks : 0)
                + (options.includeCanceledTasks ? preview.totalCanceledTasks : 0)
            return "Import \(count) Tasks"
        case .selective: return "Import \(options.selectedDocumentIds.count) Selected"
        }
    }

    // MARK: - All Tasks Preview Pane

    @ViewBuilder
    private func allTasksPreviewPane(_ preview: CraftImportPreview) -> some View {
        let pending = preview.allTasks.filter { $0.state == .pending }
        let completed = preview.allTasks.filter { $0.state == .completed }
        let canceled = preview.allTasks.filter { $0.state == .canceled }

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("All Craft Tasks")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Spacer()
                    Text("Documents will not be imported in this mode")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                if preview.allTasks.isEmpty {
                    Text("No tasks detected in this source. If you scanned Craft's local search cache, export your Space as Markdown or TextBundle from Craft to include all pending, tickmarked, and crossed tasks.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                } else {
                    taskGroupSection("Pending (\(pending.count))", tasks: Array(pending.prefix(120)), totalCount: pending.count)
                    if options.includeCompletedTasks {
                        taskGroupSection("Tickmarked / Completed (\(completed.count))", tasks: Array(completed.prefix(120)), totalCount: completed.count)
                    }
                    if options.includeCanceledTasks {
                        taskGroupSection("Crossed / Canceled (\(canceled.count))", tasks: Array(canceled.prefix(120)), totalCount: canceled.count)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.primary.opacity(0.02))
    }

    @ViewBuilder
    private func taskGroupSection(_ title: String, tasks: [CraftPreviewTask], totalCount: Int) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(tasks) { t in
                    HStack(spacing: 10) {
                        RoweIcon(t.state == .completed ? "checkmark.circle.fill" : (t.state == .canceled ? "xmark.circle.fill" : "circle"), size: 14)
                            .foregroundStyle(t.state == .completed ? Color.accentColor : (t.state == .canceled ? Color.red.opacity(0.85) : Color.secondary))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.content)
                                .font(.system(size: 13))
                                .strikethrough(t.state != .pending, color: t.state == .canceled ? Color.red.opacity(0.8) : .secondary)
                            if let origin = t.originDocumentTitle, !origin.isEmpty {
                                Text(origin).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 3)
                }
                if totalCount > tasks.count {
                    Text("+ \(totalCount - tasks.count) more tasks will also be imported")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - Dual-Card Entry (Permission Recovery + Dropzone)

    @ViewBuilder
    private var dualCardEntryBody: some View {
        VStack(spacing: 18) {
            RoweOnboardingMascotView(
                mood: mascotMood,
                cursorNormalized: cursorNormalized,
                cursorState: cursorState,
                size: 64,
                reduceAnimations: store.settings.reduceAnimations
            )

            VStack(spacing: 5) {
                Text("Import from Craft")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Bring in documents, nested pages & cards, and all tasks — pending, tickmarked, and crossed.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        RoweIcon("internaldrive", size: 15, weight: .semibold)
                        Text("Local Craft App")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(
                        preview?.localAccessStatus == .needsFullDiskAccess
                            ? "macOS blocked auto-scan. Grant folder access directly or toggle Rowe off & on in Full Disk Access."
                            : "Auto-scan Craft's local cache on this Mac."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)

                    Spacer(minLength: 6)

                    if preview?.localAccessStatus == .needsFullDiskAccess {
                        Button {
                            grantCraftFolderAccess()
                        } label: {
                            Text("Grant Craft Folder Access…")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.primary))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 8) {
                            Button("Full Disk Access") { openFullDiskAccessSettings() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Button("Rescan") { scanLocalCraft() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button {
                            scanLocalCraft()
                        } label: {
                            Text("Scan Local Craft")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.primary.opacity(0.09)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
                )

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        RoweIcon("square.and.arrow.down.on.square", size: 15, weight: .semibold)
                        Text("Export / TextBundle")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("Recommended for 100% of tasks & nested cards. Drop a Craft Export folder, .textbundle, .zip, or .md / .json files here.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)

                    Spacer(minLength: 6)

                    Button {
                        pickCraftExport()
                    } label: {
                        Text("Choose Folder or Files…")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 0.9, dash: [5, 4]))
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.18))
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDrop(providers: providers)
                }
            }

            if let diag = preview?.diagnosticMessage, !diag.isEmpty {
                Text(diag)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Skip for Now") {
                onContinue()
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
        }
    }

    private func pillToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                if isOn.wrappedValue {
                    RoweIcon("checkmark", size: 9, weight: .bold)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn.wrappedValue ? (colorScheme == .dark ? Color.black : Color.white) : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isOn.wrappedValue ? Color.primary.opacity(0.88) : Color.primary.opacity(0.045))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(isOn.wrappedValue ? 0.0 : 0.12), lineWidth: 0.75))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func resultSummaryCard(_ result: CraftImportResult) -> some View {
        VStack(spacing: 16) {
            RoweOnboardingMascotView(
                mood: .celebrating,
                cursorNormalized: cursorNormalized,
                cursorState: cursorState,
                size: 72,
                reduceAnimations: store.settings.reduceAnimations
            )
            Text("Craft Import Complete")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            Text("\(result.importedDocuments) docs · \(result.importedNestedPages) nested pages/cards · \(result.importedFolders) folders\n\(result.totalTasks) tasks (\(result.importedPendingTasks) active · \(result.importedCompletedTasks) tickmarked · \(result.importedCanceledTasks) crossed)")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            Button {
                onContinue()
            } label: {
                Text("Continue")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(width: 240, height: 44)
                    .background(Capsule().fill(Color.primary))
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .padding(32)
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
                visibleCardLimit = 60
                recomputeFilteredDocs()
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
        if let url = modernURL, NSWorkspace.shared.open(url) { return }
        if let url = legacyURL { NSWorkspace.shared.open(url) }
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
                visibleCardLimit = 60
                recomputeFilteredDocs()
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

// MARK: - Isolated Card View (Zero Sibling Re-Renders on Hover)

private struct CraftImportDocCardView: View {
    let previewDoc: CraftPreviewDocument
    let isIncluded: Bool
    let colorScheme: ColorScheme
    let onToggle: () -> Void

    @State private var isHovered = false
    @State private var showHoverPreview = false

    private var cardSurfaceColor: Color {
        colorScheme == .dark ? Color(white: 0.12) : Color.white
    }

    private var rootDoc: RoweDocument? { previewDoc.documents.first }

    private var nonEmptyBlocks: [Block] {
        (rootDoc?.blocks ?? []).filter { blk in
            switch blk.kind {
            case .image, .table, .line: return true
            default:
                return blk.isSubdocumentBlock
                    || blk.isTask
                    || !blk.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    var body: some View {
        let blocks = nonEmptyBlocks
        let previewLines = Array(blocks.prefix(5))

        VStack(alignment: .leading, spacing: 8) {
            // Title
            Text(rootDoc?.displayTitle ?? previewDoc.title)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 26)

            // Compact text/block preview (zero sync image decoding!)
            if previewLines.isEmpty {
                Text(previewDoc.sourceKind == .localCache ? "No body text in local cache" : "No preview text")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            } else {
                VStack(alignment: .leading, spacing: 3.5) {
                    ForEach(previewLines) { blk in
                        compactLine(blk)
                    }
                }
                .frame(maxHeight: 94, alignment: .top)
                .clipped()
            }

            Spacer(minLength: 0)

            // Footer badges
            HStack(spacing: 6) {
                if !isIncluded {
                    Text("Excluded")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                if let folder = previewDoc.folderName {
                    HStack(spacing: 3) {
                        RoweIcon("folder", size: 9)
                        Text(folder).lineLimit(1)
                    }
                }
                if previewDoc.subpageCount > 0 {
                    HStack(spacing: 3) {
                        RoweIcon("doc.on.doc", size: 9)
                        Text("\(previewDoc.subpageCount)")
                    }
                }
                if previewDoc.totalTaskCount > 0 {
                    HStack(spacing: 3) {
                        RoweIcon("checkmark.circle", size: 9)
                        Text("\(previewDoc.totalTaskCount)")
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 148, maxHeight: 176, alignment: .topLeading)
        .background(cardSurfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHovered
                        ? Color.primary.opacity(0.28)
                        : (isIncluded ? Color.accentColor.opacity(0.45) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08)),
                    lineWidth: isHovered ? 1.25 : 0.9
                )
        )
        .overlay(alignment: .topTrailing) {
            ZStack {
                if isIncluded {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 20, height: 20)
                    RoweIcon("checkmark", size: 9.5, weight: .bold)
                        .foregroundStyle(.white)
                } else {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.4)
                        .frame(width: 20, height: 20)
                }
            }
            .padding(11)
        }
        .opacity(isIncluded ? 1.0 : 0.42)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .task(id: isHovered) {
            if isHovered {
                try? await Task.sleep(for: .milliseconds(320))
                if !Task.isCancelled && isHovered {
                    showHoverPreview = true
                }
            } else {
                try? await Task.sleep(for: .milliseconds(160))
                if !Task.isCancelled && !isHovered {
                    showHoverPreview = false
                }
            }
        }
        .onTapGesture {
            onToggle()
        }
        .popover(isPresented: $showHoverPreview, arrowEdge: .trailing) {
            hoverPreviewContent(blocks: blocks)
        }
    }

    @ViewBuilder
    private func compactLine(_ block: Block) -> some View {
        switch block.kind {
        case .line:
            Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.75)
        case .code:
            Text(block.content)
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        case .table:
            HStack(spacing: 4) {
                RoweIcon("tablecells", size: 9)
                Text("Table").lineLimit(1)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
        case .image:
            HStack(spacing: 4) {
                RoweIcon("photo", size: 9)
                Text(block.content.isEmpty ? "Image" : block.content).lineLimit(1)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
        default:
            if block.isSubdocumentBlock {
                HStack(spacing: 4) {
                    RoweIcon("doc.plaintext", size: 9)
                    Text(block.content.isEmpty ? "Nested Page" : block.content).lineLimit(1)
                }
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            } else if block.isTask {
                let state = block.task?.state ?? .pending
                HStack(spacing: 4) {
                    RoweIcon(state == .completed ? "checkmark.square.fill" : (state == .canceled ? "xmark.square" : "square"), size: 9)
                        .foregroundStyle(state == .completed ? Color.accentColor : (state == .canceled ? Color.red.opacity(0.8) : .secondary))
                    Text(block.content)
                        .font(.system(size: 10))
                        .strikethrough(state != .pending)
                        .foregroundStyle(state == .pending ? .primary : .secondary)
                        .lineLimit(1)
                }
            } else {
                Text(block.content)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func hoverPreviewContent(blocks: [Block]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rootDoc?.displayTitle ?? previewDoc.title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        if let folder = previewDoc.folderName {
                            Text(folder)
                        }
                        if previewDoc.subpageCount > 0 {
                            Text("· \(previewDoc.subpageCount) nested")
                        }
                        if previewDoc.totalTaskCount > 0 {
                            Text("· \(previewDoc.pendingTaskCount) open, \(previewDoc.completedTaskCount) done, \(previewDoc.canceledTaskCount) crossed")
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    onToggle()
                } label: {
                    Text(isIncluded ? "Included ✓" : "Excluded")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isIncluded ? .white : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(isIncluded ? Color.accentColor : Color.primary.opacity(0.10)))
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if blocks.isEmpty {
                        Text(previewDoc.sourceKind == .localCache
                             ? "Craft's local cache contains only metadata/title for this document. Export your Space as Markdown or TextBundle from Craft to import its full body and tasks."
                             : "This document has no body text.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                    } else {
                        ForEach(blocks.prefix(60)) { blk in
                            popoverBlockRow(blk)
                        }
                        if blocks.count > 60 {
                            Text("+ \(blocks.count - 60) more blocks")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 380, height: 420)
        .onHover { hovering in
            if hovering {
                isHovered = true
            }
        }
    }

    @ViewBuilder
    private func popoverBlockRow(_ block: Block) -> some View {
        switch block.kind {
        case .line:
            Divider().padding(.vertical, 2)
        case .code:
            Text(block.content)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        case .table:
            if let table = block.tableData {
                VStack(spacing: 0) {
                    ForEach(Array(table.cells.prefix(6).enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 6) {
                            ForEach(Array(row.prefix(4).enumerated()), id: \.offset) { _, cell in
                                Text(cell.rawContent)
                                    .font(.system(size: 10.5, weight: rIdx == 0 ? .semibold : .regular))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(rIdx == 0 ? Color.primary.opacity(0.06) : Color.clear)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
            }
        case .image:
            HStack(spacing: 6) {
                RoweIcon("photo", size: 12).foregroundStyle(.secondary)
                Text(block.content.isEmpty ? "Image" : block.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        default:
            if block.isSubdocumentBlock {
                let childTitle = previewDoc.documents.first(where: { $0.id == block.subdocumentId })?.displayTitle ?? block.content
                HStack(spacing: 6) {
                    RoweIcon(block.textStyle == .pageCard ? "rectangle.on.rectangle" : "doc.plaintext", size: 11.5, weight: .semibold)
                        .foregroundStyle(block.textStyle == .pageCard ? Color.accentColor : .secondary)
                    Text(childTitle.isEmpty ? "Untitled Page" : childTitle)
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.055)))
            } else if block.isTask {
                let state = block.task?.state ?? .pending
                HStack(alignment: .top, spacing: 7) {
                    RoweIcon(state == .completed ? "checkmark.square.fill" : (state == .canceled ? "xmark.square" : "square"), size: 12)
                        .foregroundStyle(state == .completed ? Color.accentColor : (state == .canceled ? Color.red.opacity(0.8) : .secondary))
                        .padding(.top, 2)
                    Text(block.content)
                        .font(.system(size: 12.5))
                        .strikethrough(state != .pending, color: state == .canceled ? Color.red.opacity(0.8) : .secondary)
                        .foregroundStyle(state == .pending ? .primary : .secondary)
                }
            } else {
                let isHeading = block.textStyle == .title || block.textStyle == .subtitle || block.textStyle == .heading
                Text(block.listStyle == .bullet ? "• \(block.content)" : block.content)
                    .font(.system(size: isHeading ? 13.5 : 12.5, weight: isHeading ? .semibold : .regular))
                    .foregroundStyle(block.textStyle == .caption ? .secondary : .primary)
                    .lineSpacing(2)
            }
        }
    }
}
