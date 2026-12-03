import SwiftUI
import UIKit
import RoweCore

enum PinMediaFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case media = "Photos"
    case text = "Notes"
    case link = "Links"

    var id: String { rawValue }
}

struct IOSPinboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var bubbleCoordinator: IOSPinBubbleCoordinator
    var onOpenDoc: (String) -> Void
    var onOpenSettings: @MainActor () -> Void
    var onOpenComposer: () -> Void

    @State private var selectedFilter: PinMediaFilter = .all
    @State private var selectedTag: String? = nil
    @State private var searchText: String = ""
    @State private var activeDetailPinId: String? = nil
    @State private var recentlyDeletedPinId: String? = nil
    @State private var exportShareText: String? = nil

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var allPins: [RoweDocument] {
        store.allPins()
    }

    private var topTags: [(tag: String, count: Int)] {
        Array(store.allPinTags().prefix(16))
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

        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    filterBar

                    if pins.isEmpty {
                        emptyStateView(isFiltered: isFiltered)
                            .padding(.top, 28)
                    } else {
                        PinboardMasonryLayout(columns: 2, spacing: 12) {
                            ForEach(pins) { doc in
                                if let pin = doc.pinMetadata {
                                    IOSPinMasonryCard(
                                        doc: doc,
                                        pin: pin,
                                        isHighlighted: store.highlightedPinId == doc.id,
                                        resolvedAccent: resolvedAccent,
                                        onTap: {
                                            IOSHaptics.shared.tap()
                                            activeDetailPinId = doc.id
                                        },
                                        onDelete: {
                                            IOSHaptics.shared.destructive()
                                            store.deletePin(id: doc.id)
                                            showUndoToast(for: doc.id)
                                        },
                                        onConvertToDoc: {
                                            if let created = store.convertPinToDocument(pinId: doc.id, openImmediately: false) {
                                                onOpenDoc(created.id)
                                            }
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .animation(
                            store.settings.reduceAnimations ? .easeInOut(duration: 0.14) : .spring(response: 0.38, dampingFraction: 0.84),
                            value: pins.map(\.id)
                        )
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { rect in
                            if rect.width > 120 {
                                bubbleCoordinator.topLeftSlotCenter = CGPoint(
                                    x: rect.minX + rect.width * 0.25,
                                    y: max(180, rect.minY + 72)
                                )
                            }
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 128)
            }
            .scrollDismissesKeyboard(.interactively)
            .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)

            if let deletedId = recentlyDeletedPinId {
                undoDeleteBanner(pinId: deletedId)
                    .padding(.bottom, 94)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle("Pinboard")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search pins, #tags, or photo text")
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New Pin", systemImage: "pin") {
                        onOpenComposer()
                    }
                    Divider()
                    Button("Export Markdown", systemImage: "doc.plaintext") {
                        Task {
                            let md = await store.exportPinboardMarkdown()
                            exportShareText = md
                        }
                    }
                    Button("Export HTML Gallery", systemImage: "globe") {
                        Task {
                            let html = await store.exportPinboardHTML()
                            exportShareText = html
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { activeDetailPinId != nil },
            set: { if !$0 { activeDetailPinId = nil } }
        )) {
            if let id = activeDetailPinId,
               let doc = store.documents.first(where: { $0.id == id && $0.isPinboardItem }) {
                IOSPinDetailSheet(
                    store: store,
                    doc: doc,
                    resolvedAccent: resolvedAccent,
                    onOpenConvertedDoc: { newDocId in
                        activeDetailPinId = nil
                        onOpenDoc(newDocId)
                    },
                    onDeleted: {
                        activeDetailPinId = nil
                        showUndoToast(for: id)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: Binding(
            get: { exportShareText != nil },
            set: { if !$0 { exportShareText = nil } }
        )) {
            if let text = exportShareText {
                IOSActivityShareSheet(items: [text])
                    .presentationDetents([.medium, .large])
            }
        }
        .onChange(of: store.highlightedPinId) { _, newId in
            if let newId {
                activeDetailPinId = newId
                store.highlightedPinId = nil
            }
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PinMediaFilter.allCases) { kind in
                        let isActive = selectedFilter == kind
                        Button {
                            IOSHaptics.shared.toggle()
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                selectedFilter = kind
                            }
                        } label: {
                            Text(kind.rawValue)
                                .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(isActive ? .white : .primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule().fill(isActive ? resolvedAccent : Color.primary.opacity(0.07))
                                )
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                }
                .padding(.horizontal, 14)
            }

            if !topTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(topTags, id: \.tag) { entry in
                            let isActive = selectedTag == entry.tag
                            Button {
                                IOSHaptics.shared.toggle()
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    selectedTag = isActive ? nil : entry.tag
                                }
                            } label: {
                                Text("#\(entry.tag)")
                                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? resolvedAccent : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(isActive ? resolvedAccent.opacity(0.16) : Color.primary.opacity(0.05))
                                    )
                            }
                            .buttonStyle(RowePressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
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
                subtitleHeadline: "Swipe up the glass bubble to pin.",
                message: "Drop photos, links, or quick thoughts. Everything auto-tags on device and stays searchable by OCR.",
                actionTitle: "Create First Pin",
                isPaused: store.settings.reduceAnimations
            ) {
                IOSHaptics.shared.tap()
                onOpenComposer()
            }
        }
    }

    private func undoDeleteBanner(pinId: String) -> some View {
        HStack(spacing: 12) {
            Text("Pin deleted")
                .font(.system(size: 14, weight: .medium))
            Spacer()
            Button("Undo") {
                IOSHaptics.shared.tap()
                store.restorePin(id: pinId)
                withAnimation { recentlyDeletedPinId = nil }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(resolvedAccent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .roweIOSGlassRoundedRect(radius: 18, interactive: true)
        .padding(.horizontal, 24)
    }

    private func showUndoToast(for pinId: String) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            recentlyDeletedPinId = pinId
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if recentlyDeletedPinId == pinId {
                withAnimation { recentlyDeletedPinId = nil }
            }
        }
    }
}

// MARK: - Masonry Card View

private struct IOSPinMasonryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let resolvedAccent: Color
    let onTap: () -> Void
    let onDelete: () -> Void
    let onConvertToDoc: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = pin.attachments.first {
                mediaPreview(first: first, totalCount: pin.attachments.count)
            } else if let previewB64 = pin.link?.previewImageBase64,
                      let data = Data(base64Encoded: previewB64),
                      let uiImg = UIImage(data: data) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxHeight: 130)
                    .clipped()
            }

            if hasCardBodyText {
                cardBody
                    .padding(11)
            }
        }
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    isHighlighted ? resolvedAccent : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                    lineWidth: isHighlighted ? 2.0 : 0.8
                )
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture(perform: onTap)
        .contextMenu {
            if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                Link(destination: url) {
                    Label("Open Link", systemImage: "safari")
                }
            }
            Button("Convert to Document", systemImage: "doc.text") {
                onConvertToDoc()
            }
            if !pin.text.isEmpty {
                Button("Copy Text", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = pin.text
                }
            }
            Divider()
            Button("Delete Pin", systemImage: "trash", role: .destructive) {
                onDelete()
            }
        }
    }

    private var cardSurface: Color {
        colorScheme == .dark ? Color(uiColor: .secondarySystemBackground) : Color(uiColor: .systemBackground)
    }

    private var hasCardBodyText: Bool {
        !pin.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pin.link != nil
            || !pin.effectiveTags.isEmpty
            || pin.isTaggingInFlight
    }

    private func mediaPreview(first: PinMediaAttachment, totalCount: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Color(hex: first.dominantHex ?? (colorScheme == .dark ? "#222326" : "#EAEAE6"))
                .aspectRatio(CGFloat(first.aspectRatio), contentMode: .fit)
                .overlay {
                    if let data = Data(base64Encoded: first.imageBase64), let uiImg = UIImage(data: data) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipped()

            if totalCount > 1 {
                HStack(spacing: 3) {
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("\(totalCount)")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(.black.opacity(0.62)))
                .padding(8)
            }
        }
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let link = pin.link {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(resolvedAccent)
                    Text(link.domain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let title = link.title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                }
            }

            let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                Text(trimmed)
                    .font(.system(size: pin.kind == .text ? 15 : 13.5, weight: pin.kind == .text ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(pin.kind == .text ? 8 : 3)
            }

            if !pin.effectiveTags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(pin.effectiveTags.prefix(3), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .lineLimit(1)
                    }
                }
            } else if pin.isTaggingInFlight {
                Text("Tagging…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Pin Detail Sheet

private struct IOSPinDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let resolvedAccent: Color
    let onOpenConvertedDoc: (String) -> Void
    let onDeleted: () -> Void

    @State private var noteDraft: String = ""
    @State private var newTagDraft: String = ""

    private var livePin: PinMetadata? {
        store.documents.first(where: { $0.id == doc.id })?.pinMetadata
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let pin = livePin {
                    VStack(alignment: .leading, spacing: 18) {
                        if !pin.attachments.isEmpty {
                            photoCarousel(pin.attachments)
                        }

                        if let link = pin.link {
                            linkSection(link)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Note")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            TextField("Add a caption or note…", text: $noteDraft, axis: .vertical)
                                .font(.system(size: 16))
                                .lineLimit(1...10)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
                                .onChange(of: noteDraft) { _, updated in
                                    store.updatePin(id: doc.id) { $0.text = updated }
                                }
                        }

                        tagsSection(pin)

                        if let ocr = pin.extractedOCRText, !ocr.isEmpty {
                            ocrSection(ocr)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Pin Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Convert to Document", systemImage: "doc.text") {
                            if let created = store.convertPinToDocument(pinId: doc.id, openImmediately: false) {
                                onOpenConvertedDoc(created.id)
                            }
                        }
                        Divider()
                        Button("Delete Pin", systemImage: "trash", role: .destructive) {
                            IOSHaptics.shared.destructive()
                            store.deletePin(id: doc.id)
                            onDeleted()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .onAppear {
                noteDraft = livePin?.text ?? ""
            }
        }
    }

    private func photoCarousel(_ attachments: [PinMediaAttachment]) -> some View {
        TabView {
            ForEach(attachments) { att in
                if let data = Data(base64Encoded: att.imageBase64), let uiImg = UIImage(data: data) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: attachments.count > 1 ? .always : .never))
        .frame(height: 300)
    }

    private func linkSection(_ link: PinLinkMetadata) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = link.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
            }
            if let summary = link.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            if let url = URL(string: link.urlString) {
                Link(destination: url) {
                    Label(link.domain, systemImage: "arrow.up.right.square")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(resolvedAccent)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func tagsSection(_ pin: PinMetadata) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pin.effectiveTags, id: \.self) { tag in
                        HStack(spacing: 5) {
                            Text("#\(tag)")
                                .font(.system(size: 13, weight: .medium))
                            Button {
                                IOSHaptics.shared.tap()
                                store.removePinTag(id: doc.id, tag: tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add tag…", text: $newTagDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(commitNewTag)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))

                Button("Add", action: commitNewTag)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(resolvedAccent)
                    .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func ocrSection(_ ocr: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Detected Image Text (OCR)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Button("Copy") {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = ocr
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(resolvedAccent)
            }
            Text(ocr)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    private func commitNewTag() {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.addPinTag(id: doc.id, tag: cleaned)
        newTagDraft = ""
        IOSHaptics.shared.tap()
    }
}

private struct IOSActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
