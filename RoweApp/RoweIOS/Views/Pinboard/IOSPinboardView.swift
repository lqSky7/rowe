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

    private var isDark: Bool { colorScheme == .dark }

    private var resolvedAccentHex: String {
        store.settings.accentColor.resolvedHex(isDark: isDark)
    }

    private var resolvedAccent: Color {
        Color(hex: resolvedAccentHex)
    }

    private var onAccentForeground: Color {
        (DocumentStyle.isHexLight(resolvedAccentHex) || store.settings.accentColor.prefersDarkForeground(isDark: isDark))
            ? Color(hex: "#111317")
            : .white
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
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { barRect in
                            if pins.isEmpty && barRect.width > 120 {
                                let colW = max(120, (barRect.width - 28 - 12) * 0.5)
                                bubbleCoordinator.topLeftSlotRect = CGRect(
                                    x: barRect.minX + 14,
                                    y: max(156, barRect.maxY + 14),
                                    width: colW,
                                    height: 150
                                )
                            }
                        }

                    if pins.isEmpty {
                        emptyStateView(isFiltered: isFiltered)
                            .padding(.top, 28)
                    } else {
                        let layoutAnimationKey = pins.map { doc -> String in
                            let tagCount = doc.pinMetadata?.effectiveTags.count ?? 0
                            let tagging = doc.pinMetadata?.isTaggingInFlight == true ? 1 : 0
                            return "\(doc.id)-\(tagCount)-\(tagging)"
                        }
                        PinboardMasonryLayout(columns: 2, spacing: 12) {
                            ForEach(pins) { doc in
                                if let pin = doc.pinMetadata {
                                    let isInFlight = bubbleCoordinator.inFlightPinId == doc.id
                                    IOSPinMasonryCard(
                                        doc: doc,
                                        pin: pin,
                                        isHighlighted: store.highlightedPinId == doc.id,
                                        resolvedAccent: resolvedAccent,
                                        reduceMotion: store.settings.reduceAnimations,
                                        isInFlight: isInFlight,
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
                                    .opacity(isInFlight ? 0 : 1)
                                    .onGeometryChange(for: CGRect.self) { proxy in
                                        proxy.frame(in: .global)
                                    } action: { rect in
                                        if isInFlight && rect.width > 40 && rect.height > 20 {
                                            bubbleCoordinator.inFlightCardRect = rect
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .animation(
                            store.settings.reduceAnimations ? .easeInOut(duration: 0.14) : bubbleCoordinator.launchSpring,
                            value: layoutAnimationKey
                        )
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { rect in
                            if rect.width > 120 {
                                let innerW = rect.width - 28
                                let colW = max(120, (innerW - 12) * 0.5)
                                bubbleCoordinator.topLeftSlotRect = CGRect(
                                    x: rect.minX + 14,
                                    y: max(150, rect.minY),
                                    width: colW,
                                    height: 150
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
        // Camera permission is requested ONLY when the user explicitly clicks the Camera button.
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
                    onAccentForeground: onAccentForeground,
                    onOpenConvertedDoc: { newDocId in
                        activeDetailPinId = nil
                        onOpenDoc(newDocId)
                    },
                    onDeleted: {
                        activeDetailPinId = nil
                        showUndoToast(for: id)
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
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
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                selectedFilter = kind
                            }
                        } label: {
                            filterPillLabel(title: kind.rawValue, isActive: isActive)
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
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    selectedTag = isActive ? nil : entry.tag
                                }
                            } label: {
                                tagPillLabel(tag: entry.tag, isActive: isActive)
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
    private func filterPillLabel(title: String, isActive: Bool) -> some View {
        Text(title)
            .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
            .foregroundStyle(isActive ? onAccentForeground : .primary)
            .padding(.horizontal, 15)
            .padding(.vertical, 7.5)
            .background(
                Capsule()
                    .fill(isActive ? resolvedAccent : Color.primary.opacity(isDark ? 0.13 : 0.075))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(isActive ? 0 : (isDark ? 0.12 : 0.08)), lineWidth: 0.7)
            )
            .contentShape(Capsule())
    }

    @ViewBuilder
    private func tagPillLabel(tag: String, isActive: Bool) -> some View {
        Text("#\(tag)")
            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
            .foregroundStyle(isActive ? onAccentForeground : .primary.opacity(0.84))
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(isActive ? resolvedAccent : Color.primary.opacity(isDark ? 0.12 : 0.07))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(isActive ? 0 : (isDark ? 0.10 : 0.07)), lineWidth: 0.65)
            )
            .contentShape(Capsule())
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

// MARK: - Masonry Card View (Zero Main-Thread Image Decode)

private struct IOSPinMasonryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let resolvedAccent: Color
    let reduceMotion: Bool
    let isInFlight: Bool
    let onTap: () -> Void
    let onDelete: () -> Void
    let onConvertToDoc: () -> Void

    @State private var hasRevealed: Bool
    @State private var isGlowRunning: Bool
    @State private var glowIntensity: Double
    @State private var glowExpandScale: Double = 1.0
    @State private var glowFadeTask: Task<Void, Never>? = nil

    init(
        doc: RoweDocument,
        pin: PinMetadata,
        isHighlighted: Bool,
        resolvedAccent: Color,
        reduceMotion: Bool,
        isInFlight: Bool,
        onTap: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onConvertToDoc: @escaping () -> Void
    ) {
        self.doc = doc
        self.pin = pin
        self.isHighlighted = isHighlighted
        self.resolvedAccent = resolvedAccent
        self.reduceMotion = reduceMotion
        self.isInFlight = isInFlight
        self.onTap = onTap
        self.onDelete = onDelete
        self.onConvertToDoc = onConvertToDoc
        let isFresh = !reduceMotion && !isInFlight && Date().timeIntervalSince(pin.createdAt) < 2.0
        self._hasRevealed = State(initialValue: !isFresh)
        self._isGlowRunning = State(initialValue: pin.isTaggingInFlight)
        self._glowIntensity = State(initialValue: pin.isTaggingInFlight ? 1.0 : 0.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = pin.attachments.first {
                mediaPreview(first: first, totalCount: pin.attachments.count)
            } else if let previewB64 = pin.link?.previewImageBase64 {
                PinCachedCGImageView(
                    attachmentId: "link-\(doc.id)",
                    base64: previewB64,
                    maxPixel: 640,
                    contentMode: .fill
                )
                .frame(maxWidth: .infinity, maxHeight: 132)
                .clipped()
            }

            if hasCardBodyText {
                cardBody
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    isHighlighted ? resolvedAccent : Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08),
                    lineWidth: isHighlighted ? 2.0 : 0.8
                )
        )
        .overlay {
            if isGlowRunning && !isInFlight {
                IOSPinCardAppleGlowOverlay(
                    cornerRadius: 18,
                    intensity: glowIntensity,
                    expandScale: glowExpandScale,
                    isDark: colorScheme == .dark,
                    reduceMotion: reduceMotion
                )
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 8, y: 3)
        .opacity(hasRevealed ? 1 : 0)
        .blur(radius: hasRevealed ? 0 : 12)
        .scaleEffect(hasRevealed ? 1 : 0.93)
        .offset(y: hasRevealed ? 0 : 10)
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.80), value: pin.effectiveTags)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture(perform: onTap)
        .onAppear {
            if !hasRevealed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.spring(response: 0.46, dampingFraction: 0.84)) {
                        hasRevealed = true
                    }
                }
            }
            if pin.isTaggingInFlight {
                isGlowRunning = true
                glowIntensity = 1.0
                glowExpandScale = 1.0
            }
        }
        .onChange(of: pin.isTaggingInFlight) { wasTagging, isNowTagging in
            glowFadeTask?.cancel()
            if isNowTagging {
                isGlowRunning = true
                withAnimation(.easeOut(duration: 0.24)) {
                    glowIntensity = 1.0
                    glowExpandScale = 1.0
                }
            } else if wasTagging {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    glowExpandScale = 1.045
                    glowIntensity = 1.15
                }
                glowFadeTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.88)) {
                        glowIntensity = 0.0
                        glowExpandScale = 1.07
                    }
                    try? await Task.sleep(nanoseconds: 920_000_000)
                    guard !Task.isCancelled else { return }
                    isGlowRunning = false
                    glowExpandScale = 1.0
                }
            }
        }
        .onDisappear {
            glowFadeTask?.cancel()
        }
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
    }

    private func mediaPreview(first: PinMediaAttachment, totalCount: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Color(hex: first.dominantHex ?? (colorScheme == .dark ? "#222326" : "#EAEAE6"))
                .aspectRatio(CGFloat(first.aspectRatio), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    PinCachedCGImageView(
                        attachmentId: first.id,
                        base64: first.imageBase64,
                        dominantHex: first.dominantHex,
                        maxPixel: 720,
                        contentMode: .fill
                    )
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
        let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isShortQuote = pin.kind == .text && trimmed.count > 0 && trimmed.count <= 72

        return VStack(alignment: .leading, spacing: 7) {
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

            if !trimmed.isEmpty {
                Text(trimmed)
                    .font(.system(
                        size: isShortQuote ? 17.5 : (pin.kind == .text ? 15 : 13.5),
                        weight: isShortQuote ? .semibold : (pin.kind == .text ? .medium : .regular),
                        design: isShortQuote ? .serif : .default
                    ))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(pin.kind == .text ? 8 : 3)
            }

            if !pin.effectiveTags.isEmpty {
                HStack(spacing: 5) {
                    ForEach(pin.effectiveTags.prefix(2), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.76))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)))
                            .lineLimit(1)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pin Detail Sheet (Liquid Glass + Cached Images)

private struct IOSPinDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let resolvedAccent: Color
    let onAccentForeground: Color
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

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Note")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            TextField("Add a caption or note…", text: $noteDraft, axis: .vertical)
                                .font(.system(size: 16))
                                .lineLimit(2...10)
                                .padding(13)
                                .roweIOSGlassRoundedRect(radius: 16, interactive: true)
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
            .navigationTitle(livePin?.kind == .media ? "Photo Pin" : (livePin?.kind == .link ? "Link Pin" : "Note Pin"))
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
                PinCachedCGImageView(
                    attachmentId: att.id,
                    base64: att.imageBase64,
                    dominantHex: att.dominantHex,
                    maxPixel: 1280,
                    contentMode: .fit
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .tabViewStyle(.page(indexDisplayMode: attachments.count > 1 ? .always : .never))
        .frame(height: 310)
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
        .roweIOSGlassRoundedRect(radius: 16, interactive: false)
    }

    private func tagsSection(_ pin: PinMetadata) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.system(size: 11.5, weight: .semibold))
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
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add tag…", text: $newTagDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(commitNewTag)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .roweIOSGlassRoundedRect(radius: 14, interactive: true)

                Button(action: commitNewTag) {
                    Text("Add")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(onAccentForeground)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(resolvedAccent))
                }
                .buttonStyle(RowePressScaleStyle())
                .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func ocrSection(_ ocr: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Detected Image Text (OCR)")
                    .font(.system(size: 11.5, weight: .semibold))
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
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .roweIOSGlassRoundedRect(radius: 16, interactive: false)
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

private struct IOSPinCardAppleGlowOverlay: View {
    let cornerRadius: CGFloat
    let intensity: Double
    let expandScale: Double
    let isDark: Bool
    let reduceMotion: Bool

    private let pad: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width + pad * 2
            let h = geo.size.height + pad * 2
            TimelineView(.animation(paused: reduceMotion || intensity <= 0.002)) { timeline in
                let phase = Float(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 628.0) * 1.45)
                Color.clear
                    .frame(width: w, height: h)
                    .colorEffect(
                        ShaderLibrary.pinCardAppleGlow(
                            .float2(Float(w), Float(h)),
                            .float(Float(pad)),
                            .float(Float(cornerRadius)),
                            .float(phase),
                            .float(Float(intensity)),
                            .float(Float(expandScale)),
                            .float(isDark ? 1.0 : 0.0)
                        )
                    )
            }
            .frame(width: w, height: h)
            .offset(x: -pad, y: -pad)
        }
        .allowsHitTesting(false)
    }
}

private struct IOSActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
