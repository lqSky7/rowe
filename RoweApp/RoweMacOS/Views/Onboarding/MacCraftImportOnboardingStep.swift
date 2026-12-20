import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RoweCore

public struct MacCraftImportOnboardingStep: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var cursorNormalized: CGPoint = .zero
    var onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)?
    var onContinue: () -> Void

    @State private var isScanning = false
    @State private var isImporting = false
    @State private var preview: CraftImportPreview?
    @State private var importResult: CraftImportResult?
    @State private var options = CraftImportOptions()
    @State private var searchText = ""
    @State private var selectedPreviewDocId: String? = nil
    @State private var selectedFolderFilter: String = "__all__"
    @State private var isDropTargeted = false

    private let importer = CraftImportService()

    public init(
        store: WorkspaceStore,
        cursorNormalized: CGPoint = .zero,
        onImportStateChanged: ((_ isBusy: Bool, _ isDone: Bool) -> Void)? = nil,
        onContinue: @escaping () -> Void
    ) {
        self.store = store
        self.cursorNormalized = cursorNormalized
        self.onImportStateChanged = onImportStateChanged
        self.onContinue = onContinue
    }

    private var filteredDocs: [CraftPreviewDocument] {
        guard let preview else { return [] }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return preview.documents.filter { doc in
            if selectedFolderFilter != "__all__" && doc.folderName != selectedFolderFilter {
                return false
            }
            if q.isEmpty { return true }
            return doc.title.localizedCaseInsensitiveContains(q)
                || (doc.folderName?.localizedCaseInsensitiveContains(q) ?? false)
                || doc.previewSnippet.localizedCaseInsensitiveContains(q)
        }
    }

    private var highlightedDoc: CraftPreviewDocument? {
        if let id = selectedPreviewDocId, let found = filteredDocs.first(where: { $0.id == id }) {
            return found
        }
        return filteredDocs.first
    }

    private var mascotMood: RoweMascotMood {
        if importResult != nil { return .celebrating }
        if isScanning || isImporting { return .excited }
        return .helper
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
                fullScreenStudioBody(preview)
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
    }

    // MARK: - Full-Screen Split-Pane Craft Import Studio

    @ViewBuilder
    private func fullScreenStudioBody(_ preview: CraftImportPreview) -> some View {
        VStack(spacing: 0) {
            // Top Studio Toolbar
            HStack(spacing: 14) {
                RoweOnboardingMascotView(
                    mood: mascotMood,
                    cursorNormalized: cursorNormalized,
                    size: 38,
                    reduceAnimations: store.settings.reduceAnimations
                )
                .frame(width: 52, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Import from Craft")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    HStack(spacing: 8) {
                        Label("\(preview.totalDocumentCount) docs", systemImage: "doc.text")
                        if preview.totalNestedPageCount > 0 {
                            Label("\(preview.totalNestedPageCount) nested", systemImage: "doc.on.doc")
                        }
                        Label("\(preview.allTasks.count) tasks", systemImage: "checkmark.circle")
                        if !preview.folders.isEmpty {
                            Label("\(preview.folders.count) folders", systemImage: "folder")
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                LiquidGlassSegmentedControl(
                    items: CraftImportPreset.allCases,
                    selection: $options.preset,
                    height: 30,
                    title: \.rawValue
                )
                .frame(width: 340)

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

                Button {
                    runImport(preview: preview)
                } label: {
                    HStack(spacing: 6) {
                        if isImporting {
                            RoweIsometricLoader(size: 13, tint: colorScheme == .dark ? .black : .white)
                        }
                        Text(isImporting ? "Importing…" : importButtonTitle(preview))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.primary))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isImporting || (options.preset == .selective && options.selectedDocumentIds.isEmpty))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
            }

            // Optional diagnostic banner (e.g., local cache strips task checkboxes)
            if let diag = preview.diagnosticMessage, !diag.isEmpty {
                HStack(spacing: 8) {
                    RoweIcon("info.circle.fill", size: 13)
                        .foregroundStyle(.secondary)
                    Text(diag)
                        .font(.system(size: 12))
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
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.045))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.75)
                }
            }

            // Full-Height Master-Detail Split View
            HStack(spacing: 0) {
                // LEFT PANE: Document List + Filters + Option Pills
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            RoweIcon("magnifyingglass", size: 12)
                                .foregroundStyle(.secondary)
                            TextField("Search \(preview.totalDocumentCount) Craft docs…", text: $searchText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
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
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.055)))

                        // Option pills row
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                pillToggle("Tickmarked · \(preview.totalCompletedTasks)", isOn: $options.includeCompletedTasks)
                                pillToggle("Crossed · \(preview.totalCanceledTasks)", isOn: $options.includeCanceledTasks)
                                pillToggle("Nested · \(preview.totalNestedPageCount)", isOn: $options.preserveNestedPages)
                                pillToggle("Folders · \(preview.folders.count)", isOn: $options.preserveFolders)
                            }
                        }
                    }
                    .padding(12)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.75)
                    }

                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredDocs) { doc in
                                let isHighlighted = highlightedDoc?.id == doc.id
                                let isChecked = options.preset != .selective || options.selectedDocumentIds.contains(doc.id)
                                HStack(spacing: 8) {
                                    if options.preset == .selective {
                                        Button {
                                            if options.selectedDocumentIds.contains(doc.id) {
                                                options.selectedDocumentIds.remove(doc.id)
                                            } else {
                                                options.selectedDocumentIds.insert(doc.id)
                                            }
                                        } label: {
                                            RoweIcon(isChecked ? "checkmark.circle.fill" : "circle", size: 15)
                                                .foregroundStyle(isChecked ? Color.accentColor : Color.secondary.opacity(0.45))
                                                .frame(width: 22, height: 22)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(doc.title)
                                            .font(.system(size: 13, weight: isHighlighted ? .semibold : .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            if let f = doc.folderName {
                                                Text(f)
                                            }
                                            if doc.subpageCount > 0 {
                                                Text("\(doc.subpageCount) nested")
                                            }
                                            if doc.totalTaskCount > 0 {
                                                Text("\(doc.totalTaskCount) tasks")
                                            }
                                            if doc.folderName == nil && doc.subpageCount == 0 && doc.totalTaskCount == 0 {
                                                Text(doc.sourceKind.rawValue)
                                            }
                                        }
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(isHighlighted ? Color.primary.opacity(0.09) : Color.clear)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedPreviewDocId = doc.id
                                }
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(width: 340)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.75)
                }

                // RIGHT PANE: Full-Height Rich Document / Tasks Preview
                Group {
                    if options.preset == .allTasks {
                        allTasksPreviewPane(preview)
                    } else if let doc = highlightedDoc {
                        documentPreviewPane(doc)
                    } else {
                        VStack(spacing: 8) {
                            RoweIcon("doc.text", size: 28)
                                .foregroundStyle(.tertiary)
                            Text("Select a document to preview")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importButtonTitle(_ preview: CraftImportPreview) -> String {
        switch options.preset {
        case .everything: return "Import Everything"
        case .allDocs: return "Import \(preview.totalDocumentCount) Docs"
        case .allTasks: return "Import \(preview.allTasks.count) Tasks"
        case .selective: return "Import \(options.selectedDocumentIds.count) Selected"
        }
    }

    // MARK: - Rich Document Preview Pane

    @ViewBuilder
    private func documentPreviewPane(_ previewDoc: CraftPreviewDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let rootDoc = previewDoc.documents.first {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if let f = previewDoc.folderName {
                                Label(f, systemImage: "folder")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
                            Text(previewDoc.sourceKind.rawValue)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                            if previewDoc.subpageCount > 0 {
                                Label("\(previewDoc.subpageCount) nested", systemImage: "doc.on.doc")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            if previewDoc.totalTaskCount > 0 {
                                Label("\(previewDoc.pendingTaskCount) open · \(previewDoc.completedTaskCount) done · \(previewDoc.canceledTaskCount) crossed", systemImage: "checkmark.circle")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(rootDoc.displayTitle)
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)

                        if !rootDoc.tags.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(rootDoc.tags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                                }
                            }
                        }
                    }

                    Divider().opacity(0.45)

                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(rootDoc.blocks) { block in
                            previewBlockRow(block, allDocs: previewDoc.documents)
                        }
                    }
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.primary.opacity(0.02))
    }

    @ViewBuilder
    private func previewBlockRow(_ block: Block, allDocs: [RoweDocument]) -> some View {
        switch block.kind {
        case .line:
            Divider().padding(.vertical, 4)
        case .code:
            Text(block.content)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
        case .image:
            if let b64 = block.imageBase64,
               let data = Data(base64Encoded: b64),
               let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Label(block.content.isEmpty ? "Image" : block.content, systemImage: "photo")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
            }
        case .table:
            if let table = block.tableData {
                VStack(spacing: 0) {
                    ForEach(Array(table.cells.enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell.rawContent)
                                    .font(.system(size: 12, weight: rIdx == 0 ? .semibold : .regular))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(7)
                            }
                        }
                        .background(rIdx == 0 ? Color.primary.opacity(0.06) : Color.clear)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
            }
        default:
            if block.isSubdocumentBlock {
                let childTitle = allDocs.first(where: { $0.id == block.subdocumentId })?.displayTitle ?? block.content
                HStack(spacing: 9) {
                    RoweIcon(block.textStyle == .pageCard ? "rectangle.on.rectangle" : "doc.plaintext", size: 13.5, weight: .semibold)
                        .foregroundStyle(block.textStyle == .pageCard ? Color.accentColor : Color.secondary)
                    Text(childTitle.isEmpty ? "Untitled Page" : childTitle)
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(block.textStyle == .pageCard ? "Card" : "Page")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, block.textStyle == .pageCard ? 12 : 8)
                .background(
                    RoundedRectangle(cornerRadius: block.textStyle == .pageCard ? 12 : 9, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: block.textStyle == .pageCard ? 12 : 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                )
            } else if block.isTask {
                let state = block.task?.state ?? .pending
                HStack(alignment: .top, spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(state == .completed ? Color.accentColor : (state == .canceled ? Color.red.opacity(0.82) : Color.clear))
                            .frame(width: 16, height: 16)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(state == .pending ? Color.primary.opacity(0.32) : .clear, lineWidth: 1.25))
                        if state == .completed {
                            RoweIcon("checkmark", size: 9.5, weight: .bold).foregroundStyle(.white)
                        } else if state == .canceled {
                            RoweIcon("xmark", size: 9, weight: .bold).foregroundStyle(.white)
                        }
                    }
                    .padding(.top, 2)
                    Text(block.content)
                        .font(.system(size: 14))
                        .strikethrough(state != .pending, color: state == .canceled ? Color.red.opacity(0.8) : .secondary)
                        .foregroundStyle(state == .pending ? .primary : .secondary)
                }
                .padding(.leading, CGFloat(block.indentLevel) * 18)
            } else if !block.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fontSize: CGFloat = switch block.textStyle {
                case .title: 22
                case .subtitle: 18
                case .heading: 16
                case .caption: 12
                default: 14
                }
                let weight: Font.Weight = (block.textStyle == .title || block.textStyle == .subtitle || block.textStyle == .heading || block.textStyle == .strong) ? .semibold : .regular
                Text(block.listStyle == .bullet ? "•  \(block.content)" : block.content)
                    .font(.system(size: fontSize, weight: weight))
                    .foregroundStyle(block.textStyle == .caption ? .secondary : .primary)
                    .lineSpacing(3)
                    .padding(.leading, CGFloat(block.indentLevel) * 18)
                    .padding(block.decoration == .block ? 10 : 0)
                    .frame(maxWidth: block.decoration == .block ? .infinity : nil, alignment: .leading)
                    .background(block.decoration == .block ? RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)) : nil)
            }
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
                Text("All Craft Tasks")
                    .font(.system(size: 26, weight: .bold, design: .rounded))

                if preview.allTasks.isEmpty {
                    Text("No tasks detected in this source. If you scanned Craft's local search cache, export your Space as Markdown or TextBundle from Craft to include all pending, tickmarked, and crossed tasks.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                } else {
                    taskGroupSection("Pending (\(pending.count))", tasks: pending)
                    if options.includeCompletedTasks {
                        taskGroupSection("Tickmarked / Completed (\(completed.count))", tasks: completed)
                    }
                    if options.includeCanceledTasks {
                        taskGroupSection("Crossed / Canceled (\(canceled.count))", tasks: canceled)
                    }
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.primary.opacity(0.02))
    }

    @ViewBuilder
    private func taskGroupSection(_ title: String, tasks: [CraftPreviewTask]) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(tasks) { t in
                    HStack(spacing: 10) {
                        RoweIcon(t.state == .completed ? "checkmark.circle.fill" : (t.state == .canceled ? "xmark.circle.fill" : "circle"), size: 15)
                            .foregroundStyle(t.state == .completed ? Color.accentColor : (t.state == .canceled ? Color.red.opacity(0.85) : Color.secondary))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.content)
                                .font(.system(size: 13.5))
                                .strikethrough(t.state != .pending, color: t.state == .canceled ? Color.red.opacity(0.8) : .secondary)
                            if let origin = t.originDocumentTitle, !origin.isEmpty {
                                Text(origin).font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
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
                // Card 1: Local Craft App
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

                // Card 2: Export / TextBundle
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
            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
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
            .foregroundStyle(isOn.wrappedValue ? .primary : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isOn.wrappedValue ? 0.12 : 0.04))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(isOn.wrappedValue ? 0.18 : 0.08), lineWidth: 0.75))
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
                selectedPreviewDocId = scanned.documents.first?.id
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
                selectedPreviewDocId = scanned.documents.first?.id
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
