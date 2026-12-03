import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

enum MacPinMediaFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case media = "Photos"
    case text = "Notes"
    case link = "Links"

    var id: String { rawValue }
}

struct PinboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    @State private var selectedFilter: MacPinMediaFilter = .all
    @State private var selectedTag: String? = nil
    @State private var searchText: String = ""
    @State private var bubbleCoordinator = MacPinBubbleCoordinator()
    @State private var activeDetailPinId: String? = nil
    @State private var isDropTargeted: Bool = false
    @State private var keyMonitor: Any? = nil

    private var allPins: [RoweDocument] {
        store.allPins()
    }

    private var topTags: [(tag: String, count: Int)] {
        Array(store.allPinTags().prefix(18))
    }

    private var filteredPins: [RoweDocument] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allPins.filter { doc in
            guard let pin = doc.pinMetadata else { return false }
            switch selectedFilter {
            case .all: break
            case .media: if pin.kind != .media { return false }
            case .text: if pin.kind != .text { return false }
            case .link: if pin.kind != .link { return false }
            }
            if let selectedTag, !pin.effectiveTags.contains(selectedTag) {
                return false
            }
            if !q.isEmpty {
                let haystack = [
                    pin.text,
                    pin.link?.title ?? "",
                    pin.link?.domain ?? "",
                    pin.link?.summary ?? "",
                    pin.extractedOCRText ?? "",
                    pin.effectiveTags.map { "#\($0)" }.joined(separator: " ")
                ].joined(separator: " ").lowercased()
                if !haystack.contains(q) { return false }
            }
            return true
        }
    }

    var body: some View {
        let pins = filteredPins
        let isFiltered = selectedFilter != .all || selectedTag != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        GeometryReader { geo in
            let cols = adaptiveColumns(for: geo.size.width)
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    headerBar
                    filterStrip

                    ScrollView {
                        if pins.isEmpty {
                            emptyStateView(isFiltered: isFiltered)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 72)
                        } else {
                            PinboardMasonryLayout(columns: cols, spacing: 14) {
                                ForEach(pins) { doc in
                                    if let pin = doc.pinMetadata {
                                        MacPinMasonryCard(
                                            doc: doc,
                                            pin: pin,
                                            isHighlighted: store.highlightedPinId == doc.id,
                                            onTap: {
                                                HapticsManager.shared.tap()
                                                activeDetailPinId = doc.id
                                            },
                                            onConvertToDoc: {
                                                _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                                            },
                                            onDelete: {
                                                HapticsManager.shared.destructive()
                                                store.deletePin(id: doc.id)
                                            }
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 14)
                            .padding(.bottom, 108)
                            .animation(
                                store.settings.reduceAnimations ? .easeInOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.84),
                                value: pins.map(\.id)
                            )
                        }
                    }
                }

                MacPinComposerOverlay(store: store, coordinator: bubbleCoordinator)
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                        .background(Color.accentColor.opacity(0.06))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.image, .fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
                handleBoardDrop(providers)
                return true
            }
        }
        .sheet(isPresented: Binding(
            get: { activeDetailPinId != nil },
            set: { if !$0 { activeDetailPinId = nil } }
        )) {
            if let id = activeDetailPinId,
               let doc = store.documents.first(where: { $0.id == id && $0.isPinboardItem }) {
                MacPinDetailSheet(store: store, doc: doc) {
                    activeDetailPinId = nil
                }
            }
        }
        .onAppear {
            installBoardKeyMonitor()
            if let highlight = store.highlightedPinId {
                activeDetailPinId = highlight
                store.highlightedPinId = nil
            }
        }
        .onDisappear {
            removeBoardKeyMonitor()
        }
        .onChange(of: store.highlightedPinId) { _, newId in
            if let newId {
                activeDetailPinId = newId
                store.highlightedPinId = nil
            }
        }
    }

    private func adaptiveColumns(for width: CGFloat) -> Int {
        if width >= 1220 { return 5 }
        if width >= 940 { return 4 }
        return 3
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text("Pinboard")
                .font(.system(size: 24, weight: .bold))

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("Search pins, #tags, or OCR…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .frame(width: 210)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            Menu {
                Button("Export as Markdown…") { exportPinboard(format: "md") }
                Button("Export as Plain Text…") { exportPinboard(format: "txt") }
                Button("Export as HTML Gallery…") { exportPinboard(format: "html") }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 30, height: 30)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 32)
            .help("Export Pinboard")
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private var filterStrip: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(MacPinMediaFilter.allCases) { kind in
                    let isActive = selectedFilter == kind
                    Button {
                        HapticsManager.shared.toggle()
                        selectedFilter = kind
                    } label: {
                        Text(kind.rawValue)
                            .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(isActive ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(isActive ? Color.accentColor : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !topTags.isEmpty {
                Divider().frame(height: 16).opacity(0.35)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(topTags, id: \.tag) { entry in
                            let isActive = selectedTag == entry.tag
                            Button {
                                HapticsManager.shared.toggle()
                                selectedTag = isActive ? nil : entry.tag
                            } label: {
                                Text("#\(entry.tag)")
                                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func emptyStateView(isFiltered: Bool) -> some View {
        if isFiltered {
            RoweIsometricEmptyStateView(
                kind: .searchEmpty,
                title: "No pins matched.",
                subtitleHeadline: "Try clearing a filter or tag.",
                message: "Nothing on your Pinboard matched the active filter.",
                actionTitle: "Reset Filters",
                isPaused: store.settings.reduceAnimations
            ) {
                selectedFilter = .all
                selectedTag = nil
                searchText = ""
            }
        } else {
            RoweIsometricEmptyStateView(
                kind: .pinboardEmpty,
                title: "Your Pinboard is clear.",
                subtitleHeadline: "Drop images, paste (⌘V), or open the bubble.",
                message: "Everything auto-tags on device with Apple Intelligence and indexes photo text via Vision OCR.",
                actionTitle: "Create First Pin",
                isPaused: store.settings.reduceAnimations
            ) {
                bubbleCoordinator.open()
            }
        }
    }

    private func exportPinboard(format: String) {
        Task { @MainActor in
            let content: String
            switch format {
            case "txt": content = await store.exportPinboardPlainText()
            case "html": content = await store.exportPinboardHTML()
            default: content = await store.exportPinboardMarkdown()
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Rowe-Pinboard.\(format)"
            if panel.runModal() == .OK, let url = panel.url {
                try? content.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    private func handleBoardDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: url) {
                            _ = store.createPin(attachments: [att])
                        } else if url.scheme?.hasPrefix("http") == true {
                            _ = store.createPin(linkURL: url.absoluteString)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let nsImg = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: nsImg) {
                            _ = store.createPin(attachments: [att])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String? = (item as? String) ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    Task { @MainActor in
                        _ = store.createPin(text: text)
                    }
                }
            }
        }
    }

    private func installBoardKeyMonitor() {
        removeBoardKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased()
            // Avoid stealing shortcuts while typing inside a TextField/TextEditor unless composer is closed.
            let isTypingInField = (NSApp.keyWindow?.firstResponder as? NSTextView) != nil

            if mods == .command && key == "n" && !bubbleCoordinator.isExpanded && activeDetailPinId == nil {
                bubbleCoordinator.open()
                return nil
            }
            if mods == .command && key == "v" && !isTypingInField && activeDetailPinId == nil {
                if handleClipboardPaste() {
                    return nil
                }
            }
            return event
        }
    }

    private func removeBoardKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleClipboardPaste() -> Bool {
        let pb = NSPasteboard.general
        if let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], !imgs.isEmpty {
            let attachments = imgs.compactMap { MacPinImageEncoder.makeAttachment(from: $0) }
            if !attachments.isEmpty {
                if bubbleCoordinator.isExpanded {
                    bubbleCoordinator.draftAttachments.append(contentsOf: attachments)
                } else {
                    HapticsManager.shared.boundarySnap()
                    _ = store.createPin(attachments: attachments)
                }
                return true
            }
        }
        if let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            if !bubbleCoordinator.isExpanded {
                HapticsManager.shared.boundarySnap()
                _ = store.createPin(text: str)
                return true
            }
        }
        return false
    }
}

// MARK: - macOS Masonry Card

private struct MacPinMasonryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let onTap: () -> Void
    let onConvertToDoc: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = pin.attachments.first {
                ZStack(alignment: .topTrailing) {
                    Color(hex: first.dominantHex ?? (colorScheme == .dark ? "#222326" : "#EAEAE6"))
                        .aspectRatio(CGFloat(first.aspectRatio), contentMode: .fit)
                        .overlay {
                            if let data = Data(base64Encoded: first.imageBase64), let nsImg = NSImage(data: data) {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                        .clipped()

                    if pin.attachments.count > 1 {
                        HStack(spacing: 3) {
                            Image(systemName: "square.stack.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("\(pin.attachments.count)")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.black.opacity(0.62)))
                        .padding(8)
                    }
                }
            }

            if hasBodyContent {
                VStack(alignment: .leading, spacing: 6) {
                    if let link = pin.link {
                        HStack(spacing: 4) {
                            Image(systemName: "link")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(link.domain)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let title = link.title, !title.isEmpty {
                            Text(title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(3)
                        }
                    }

                    let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        Text(trimmed)
                            .font(.system(size: pin.kind == .text ? 14 : 12.5, weight: pin.kind == .text ? .medium : .regular))
                            .lineLimit(pin.kind == .text ? 9 : 3)
                    }

                    if !pin.effectiveTags.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(pin.effectiveTags.prefix(3), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                                    .lineLimit(1)
                            }
                        }
                    } else if pin.isTaggingInFlight {
                        Text("Tagging…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(11)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.72 : 0.96))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isHighlighted ? Color.accentColor : Color.primary.opacity(isHovered ? 0.18 : 0.09),
                    lineWidth: isHighlighted ? 2.0 : 0.9
                )
        )
        .shadow(color: .black.opacity(isHovered ? 0.14 : 0.06), radius: isHovered ? 12 : 6, y: isHovered ? 5 : 2)
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .onHover { isHovered = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(perform: onTap)
        .contextMenu {
            if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                Button("Open Link") { NSWorkspace.shared.open(url) }
            }
            Button("Convert to Document", action: onConvertToDoc)
            if !pin.text.isEmpty {
                Button("Copy Text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pin.text, forType: .string)
                }
            }
            Divider()
            Button("Delete Pin", role: .destructive, action: onDelete)
        }
    }

    private var hasBodyContent: Bool {
        !pin.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pin.link != nil
            || !pin.effectiveTags.isEmpty
            || pin.isTaggingInFlight
    }
}

// MARK: - macOS Pin Detail Sheet

private struct MacPinDetailSheet: View {
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let onClose: () -> Void

    @State private var noteDraft: String = ""
    @State private var newTagDraft: String = ""

    private var livePin: PinMetadata? {
        store.documents.first(where: { $0.id == doc.id })?.pinMetadata
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pin Details")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Convert to Document") {
                    _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                    onClose()
                }
                Button("Delete", role: .destructive) {
                    store.deletePin(id: doc.id)
                    onClose()
                }
                Button("Done", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(16)

            Divider().opacity(0.3)

            ScrollView {
                if let pin = livePin {
                    VStack(alignment: .leading, spacing: 16) {
                        if !pin.attachments.isEmpty {
                            ScrollView(.horizontal, showsIndicators: true) {
                                HStack(spacing: 12) {
                                    ForEach(pin.attachments) { att in
                                        if let data = Data(base64Encoded: att.imageBase64), let nsImg = NSImage(data: data) {
                                            Image(nsImage: nsImg)
                                                .resizable()
                                                .scaledToFit()
                                                .frame(maxHeight: 280)
                                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                    }
                                }
                            }
                        }

                        if let link = pin.link {
                            VStack(alignment: .leading, spacing: 4) {
                                if let title = link.title, !title.isEmpty {
                                    Text(title).font(.system(size: 15, weight: .semibold))
                                }
                                if let summary = link.summary, !summary.isEmpty {
                                    Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                if let url = URL(string: link.urlString) {
                                    Button(link.urlString) { NSWorkspace.shared.open(url) }
                                        .buttonStyle(.link)
                                        .font(.system(size: 12.5))
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("NOTE")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            TextEditor(text: $noteDraft)
                                .font(.system(size: 14))
                                .frame(minHeight: 72, maxHeight: 160)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                                .onChange(of: noteDraft) { _, updated in
                                    store.updatePin(id: doc.id) { $0.text = updated }
                                }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("TAGS")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(pin.effectiveTags, id: \.self) { tag in
                                    HStack(spacing: 4) {
                                        Text("#\(tag)")
                                            .font(.system(size: 12, weight: .medium))
                                        Button {
                                            store.removePinTag(id: doc.id, tag: tag)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                                }
                            }
                            HStack(spacing: 8) {
                                TextField("Add tag…", text: $newTagDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 200)
                                    .onSubmit(commitTag)
                                Button("Add", action: commitTag)
                            }
                        }

                        if let ocr = pin.extractedOCRText, !ocr.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("DETECTED IMAGE TEXT (OCR)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Copy OCR") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(ocr, forType: .string)
                                    }
                                    .font(.system(size: 12))
                                }
                                Text(ocr)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .frame(width: 560, height: 540)
        .onAppear {
            noteDraft = livePin?.text ?? ""
        }
    }

    private func commitTag() {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.addPinTag(id: doc.id, tag: cleaned)
        newTagDraft = ""
    }
}
