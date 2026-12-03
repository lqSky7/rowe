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
    @State private var showNewPinSheet: Bool = false
    @State private var activeDetailPinId: String? = nil
    @State private var isDropTargeted: Bool = false
    @State private var keyMonitor: Any? = nil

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

            ZStack {
                // Main Pinboard Canvas (softly blurs when the Liquid Glass Pin Composer rises, keeping content readable!)
                VStack(spacing: 0) {
                    headerBar
                    filterStrip

                    ScrollView {
                        if pins.isEmpty {
                            emptyStateView(isFiltered: isFiltered)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 72)
                        } else {
                            let layoutAnimationKey = pins.map { doc -> String in
                                let tagCount = doc.pinMetadata?.effectiveTags.count ?? 0
                                let tagging = doc.pinMetadata?.isTaggingInFlight == true ? 1 : 0
                                return "\(doc.id)-\(tagCount)-\(tagging)"
                            }
                            PinboardMasonryLayout(columns: cols, spacing: 14) {
                                ForEach(pins) { doc in
                                    if let pin = doc.pinMetadata {
                                        MacPinMasonryCard(
                                            doc: doc,
                                            pin: pin,
                                            isHighlighted: store.highlightedPinId == doc.id,
                                            resolvedAccent: resolvedAccent,
                                            reduceMotion: store.settings.reduceAnimations,
                                            onTap: {
                                                HapticsManager.shared.tap()
                                                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                                    activeDetailPinId = doc.id
                                                }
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
                            .padding(.bottom, 48)
                            .animation(
                                store.settings.reduceAnimations ? .easeInOut(duration: 0.14) : .spring(response: 0.40, dampingFraction: 0.82),
                                value: layoutAnimationKey
                            )
                        }
                    }
                }

                // Sleek Content-Hugging Liquid Glass Pin Detail Modal (Replaces AppKit .sheet!)
                if let id = activeDetailPinId,
                   let doc = store.documents.first(where: { $0.id == id && $0.isPinboardItem }) {
                    Color.black.opacity(isDark ? 0.34 : 0.18)
                        .ignoresSafeArea()
                        .onTapGesture {
                            closeDetailModal()
                        }
                        .transition(.opacity)

                    MacPinDetailModal(
                        store: store,
                        doc: doc,
                        resolvedAccent: resolvedAccent,
                        onAccentForeground: onAccentForeground,
                        onClose: closeDetailModal
                    )
                    .padding(28)
                    .transition(.roweConvergeUnblur)
                }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(resolvedAccent, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                        .background(resolvedAccent.opacity(0.06))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.image, .fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
                handleBoardDrop(providers)
                return true
            }
        }
        .sheet(isPresented: $showNewPinSheet) {
            MacPinComposerSheet(store: store) {
                showNewPinSheet = false
            }
        }
        .onAppear {
            installBoardKeyMonitor()
            if let highlight = store.highlightedPinId {
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    activeDetailPinId = highlight
                }
                store.highlightedPinId = nil
            }
        }
        .onDisappear {
            removeBoardKeyMonitor()
        }
        .onChange(of: store.highlightedPinId) { _, newId in
            if let newId {
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    activeDetailPinId = newId
                }
                store.highlightedPinId = nil
            }
        }
    }

    private func closeDetailModal() {
        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
            activeDetailPinId = nil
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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search pins, #tags, or OCR…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .frame(width: 214)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .roweGlassCapsule(interactive: true)

            GlassPillButton("Add Images", systemImage: "photo.badge.plus") {
                let picked = MacPinImageEncoder.pickImagesViaOpenPanel()
                if !picked.isEmpty {
                    HapticsManager.shared.boundarySnap()
                    _ = store.createPin(attachments: picked)
                }
            }

            GlassPillButton("New Pin", systemImage: "plus") {
                showNewPinSheet = true
            }

            Menu {
                Button("Export as Markdown…") { exportPinboard(format: "md") }
                Button("Export as Plain Text…") { exportPinboard(format: "txt") }
                Button("Export as HTML Gallery…") { exportPinboard(format: "html") }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 34, height: 32)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .frame(width: 34, height: 32)
            .roweGlass(in: Circle(), interactive: true)
            .help("Export Pinboard")
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private var filterStrip: some View {
        HStack(spacing: 12) {
            LiquidGlassSegmentedControl(
                items: MacPinMediaFilter.allCases,
                selection: $selectedFilter,
                height: 32,
                title: \.rawValue
            )
            .frame(width: 276, height: 32)

            if !topTags.isEmpty {
                Divider().frame(height: 16).opacity(0.30)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(topTags, id: \.tag) { entry in
                            let isActive = selectedTag == entry.tag
                            Button {
                                HapticsManager.shared.toggle()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    selectedTag = isActive ? nil : entry.tag
                                }
                            } label: {
                                Text("#\(entry.tag)")
                                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? onAccentForeground : .primary.opacity(0.84))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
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
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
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
                subtitleHeadline: "Drop images, paste (⌘V), or add a pin.",
                message: "Everything auto-tags on device with Apple Intelligence and indexes photo text via Vision OCR.",
                actionTitle: "New Pin",
                isPaused: store.settings.reduceAnimations
            ) {
                showNewPinSheet = true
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
            if event.keyCode == 53 && activeDetailPinId != nil {
                closeDetailModal()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased()
            let isTypingInField = (NSApp.keyWindow?.firstResponder as? NSTextView) != nil

            if mods == .command && key == "n" && !showNewPinSheet && activeDetailPinId == nil {
                showNewPinSheet = true
                return nil
            }
            if mods == .command && key == "v" && !isTypingInField && !showNewPinSheet && activeDetailPinId == nil {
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
                HapticsManager.shared.boundarySnap()
                _ = store.createPin(attachments: attachments)
                return true
            }
        }
        if let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            HapticsManager.shared.boundarySnap()
            _ = store.createPin(text: str)
            return true
        }
        return false
    }
}

// MARK: - macOS Masonry Card (Zero Main-Thread Image Decode)

private struct MacPinMasonryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let resolvedAccent: Color
    let reduceMotion: Bool
    let onTap: () -> Void
    let onConvertToDoc: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false
    @State private var isGlowRunning: Bool = false
    @State private var glowIntensity: Double = 0.0
    @State private var glowExpandScale: Double = 1.0
    @State private var glowFadeTask: Task<Void, Never>? = nil

    var body: some View {
        let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isShortQuote = pin.kind == .text && trimmed.count > 0 && trimmed.count <= 72

        VStack(alignment: .leading, spacing: 0) {
            if let first = pin.attachments.first {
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
                VStack(alignment: .leading, spacing: 7) {
                    if let link = pin.link {
                        HStack(spacing: 4) {
                            Image(systemName: "link")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(resolvedAccent)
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

                    if !trimmed.isEmpty {
                        Text(trimmed)
                            .font(.system(
                                size: isShortQuote ? 16.5 : (pin.kind == .text ? 14 : 12.5),
                                weight: isShortQuote ? .semibold : (pin.kind == .text ? .medium : .regular),
                                design: isShortQuote ? .serif : .default
                            ))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(pin.kind == .text ? 9 : 3)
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
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.76 : 0.96))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isHighlighted ? resolvedAccent : Color.primary.opacity(isHovered ? 0.20 : 0.09),
                    lineWidth: isHighlighted ? 2.0 : 0.9
                )
        )
        .overlay {
            if isGlowRunning {
                MacPinCardAppleGlowOverlay(
                    cornerRadius: 16,
                    intensity: glowIntensity,
                    expandScale: glowExpandScale,
                    isDark: colorScheme == .dark,
                    reduceMotion: reduceMotion
                )
            }
        }
        .shadow(color: .black.opacity(isHovered ? 0.16 : 0.06), radius: isHovered ? 14 : 6, y: isHovered ? 5 : 2)
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.80), value: pin.effectiveTags)
        .onHover { isHovered = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onTap)
        .onAppear {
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
    }
}

// MARK: - Redesigned Content-Hugging Liquid Glass Pin Detail Modal (Zero Dead Space!)

private struct MacPinDetailModal: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let resolvedAccent: Color
    let onAccentForeground: Color
    let onClose: () -> Void

    @State private var noteDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var currentPhotoIndex: Int = 0
    @State private var isTrashHovered: Bool = false

    private var livePin: PinMetadata? {
        store.documents.first(where: { $0.id == doc.id })?.pinMetadata
    }

    private var kindLabel: (icon: String, title: String) {
        switch livePin?.kind ?? .text {
        case .media: return ("photo.on.rectangle.angled", "Photo Pin")
        case .link: return ("link", "Link Pin")
        case .text: return ("quote.opening", "Note Pin")
        }
    }

    var body: some View {
        let hasPhotos = !(livePin?.attachments.isEmpty ?? true)
        let hasLongOCR = (livePin?.extractedOCRText?.count ?? 0) > 220

        VStack(alignment: .leading, spacing: 16) {
            // Sleek Liquid Glass Header
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: kindLabel.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(resolvedAccent)
                    Text(kindLabel.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let created = livePin?.createdAt {
                        Text("· \(created.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                // Convert to Document Glass Pill (>= 34x30pt hit target)
                Button {
                    HapticsManager.shared.tap()
                    _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                    onClose()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Open as Doc")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .roweGlassCapsule(interactive: true)
                .help("Convert Pin into a Rowe Document")

                // Delete Glass Circle (>= 34x30pt hit target)
                Button {
                    HapticsManager.shared.destructive()
                    store.deletePin(id: doc.id)
                    onClose()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isTrashHovered ? Color.red : .secondary)
                        .frame(width: 34, height: 30)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .roweGlassCapsule(interactive: true)
                .onHover { isTrashHovered = $0 }
                .help("Delete Pin")

                // Close Glass Circle (Esc)
                Button {
                    HapticsManager.shared.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 30)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .roweGlassCapsule(interactive: true)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Close (Esc)")
            }

            if let pin = livePin {
                if hasPhotos || hasLongOCR {
                    ScrollView {
                        detailBody(pin: pin)
                    }
                    .frame(maxHeight: 520)
                } else {
                    detailBody(pin: pin)
                }
            }
        }
        .padding(20)
        .frame(width: hasPhotos ? 560 : 488)
        .fixedSize(horizontal: false, vertical: !hasPhotos && !hasLongOCR)
        .roweGlassRoundedRect(radius: 24, interactive: false)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.48 : 0.18), radius: 30, y: 12)
        .onAppear {
            noteDraft = livePin?.text ?? ""
            currentPhotoIndex = 0
        }
    }

    @ViewBuilder
    private func detailBody(pin: PinMetadata) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Hero Photo Stage (only when media attachments exist)
            if !pin.attachments.isEmpty {
                let safeIndex = min(max(0, currentPhotoIndex), pin.attachments.count - 1)
                let currentAtt = pin.attachments[safeIndex]
                ZStack {
                    PinCachedCGImageView(
                        attachmentId: currentAtt.id,
                        base64: currentAtt.imageBase64,
                        dominantHex: currentAtt.dominantHex,
                        maxPixel: 1280,
                        contentMode: .fit
                    )
                    .frame(maxWidth: .infinity, maxHeight: 330)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if pin.attachments.count > 1 {
                        HStack {
                            Button {
                                HapticsManager.shared.tap()
                                currentPhotoIndex = (safeIndex - 1 + pin.attachments.count) % pin.attachments.count
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 12, weight: .bold))
                                    .frame(width: 34, height: 34)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .roweGlass(in: Circle(), interactive: true)

                            Spacer()

                            Button {
                                HapticsManager.shared.tap()
                                currentPhotoIndex = (safeIndex + 1) % pin.attachments.count
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .frame(width: 34, height: 34)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .roweGlass(in: Circle(), interactive: true)
                        }
                        .padding(.horizontal, 10)

                        VStack {
                            Spacer()
                            Text("\(safeIndex + 1) / \(pin.attachments.count)")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .roweGlassCapsule(interactive: false)
                                .padding(.bottom, 8)
                        }
                    }
                }
            }

            // 2. Rich Link Card (only when URL metadata exists)
            if let link = pin.link {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let title = link.title, !title.isEmpty {
                            Text(title)
                                .font(.system(size: 14.5, weight: .semibold))
                                .lineLimit(2)
                        }
                        if let summary = link.summary, !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Text(link.domain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(resolvedAccent)
                    }
                    Spacer()
                    if let url = URL(string: link.urlString) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12.5, weight: .bold))
                                .frame(width: 34, height: 32)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .roweGlass(in: Circle(), interactive: true)
                    }
                }
                .padding(13)
                .roweGlassRoundedRect(radius: 15, interactive: false)
            }

            // 3. Auto-Growing Editorial Note Well (Zero Ugly Fixed Black Box!)
            TextField("Write a note or caption…", text: $noteDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .regular))
                .lineLimit(2...10)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .roweGlassRoundedRect(radius: 15, interactive: true)
                .onChange(of: noteDraft) { _, updated in
                    store.updatePin(id: doc.id) { $0.text = updated }
                }

            // 4. Compact Liquid Glass Tag Bar + Inline Add Input
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(pin.effectiveTags, id: \.self) { tag in
                                HStack(spacing: 5) {
                                    Text("#\(tag)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Button {
                                        HapticsManager.shared.tap()
                                        store.removePinTag(id: doc.id, tag: tag)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 16, height: 16)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.leading, 10)
                                .padding(.trailing, 6)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.primary.opacity(0.09)))
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        TextField("+ tag", text: $newTagDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 96)
                            .onSubmit(commitTag)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .roweGlassCapsule(interactive: true)

                        if !newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(action: commitTag) {
                                Text("Add")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(onAccentForeground)
                                    .padding(.horizontal, 11)
                                    .frame(height: 27)
                                    .background(Capsule().fill(resolvedAccent))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // 5. Vision OCR Excerpt (only when image text was recognized)
            if let ocr = pin.extractedOCRText, !ocr.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Detected Image Text")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ocr, forType: .string)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("Copy")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(resolvedAccent)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .roweGlassCapsule(interactive: true)
                    }
                    Text(ocr)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .roweGlassRoundedRect(radius: 14, interactive: false)
                }
            }
        }
    }

    private func commitTag() {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        HapticsManager.shared.tap()
        store.addPinTag(id: doc.id, tag: cleaned)
        newTagDraft = ""
    }
}

private struct MacPinCardAppleGlowOverlay: View {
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
