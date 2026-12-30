import ImageIO
import Portal
import SwiftUI
import UIKit
import Vision
import RoweCore

enum PinMediaFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case media = "Photos"
    case text = "Notes"
    case link = "Links"

    var id: String { rawValue }
}

private extension WorkspaceStore {
    /// Trash retains pin metadata for undo. Only a pin still on the board can be
    /// opened or edited, including when a delete arrives from another device.
    func boardPinForPresentation(id: String) -> RoweDocument? {
        documents.first { $0.id == id && $0.isPinboardItem && !$0.isTrashed && $0.pinMetadata != nil }
    }
}

/// Immutable for the lifetime of a presentation, including its interactive dismissal.
private struct IOSPinPresentation: Identifiable {
    let doc: RoweDocument
    let fromCard: Bool
    var id: String { doc.id }
    var initialHeight: CGFloat {
        guard let pin = doc.pinMetadata else { return 280 }
        if !pin.attachments.isEmpty || pin.link?.previewImageBase64 != nil { return 480 }
        return pin.link?.hasRichPreview == true ? 390 : 280
    }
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
    @State private var presentedPin: IOSPinPresentation?
    @State private var recentlyDeletedPinIds: [String] = []
    @State private var exportShareText: String? = nil

    // Batch selection state
    @State private var isSelectingPins: Bool = false
    @State private var selectedPinIds: Set<String> = []
    @State private var showBatchTagField: Bool = false
    @State private var batchTagDraft: String = ""
    @State private var batchCopyConfirmed: Bool = false
    @State private var isTagLiftPresented: Bool = false
    @Namespace private var pinSharedNS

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
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedFilter == .all && selectedTag == nil && q.isEmpty {
            return allPins
        }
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
                let matched = pin.text.localizedCaseInsensitiveContains(q)
                    || (pin.link?.title?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.domain.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.siteName?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.authorName?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.authorHandle?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.summary?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.quotedText?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.extractedOCRText?.localizedCaseInsensitiveContains(q) ?? false)
                    || pin.effectiveTags.contains(where: { $0.localizedCaseInsensitiveContains(q) || (q.hasPrefix("#") && $0.localizedCaseInsensitiveContains(String(q.dropFirst()))) })
                if !matched { return false }
            }
            return true
        }
    }

    var body: some View {
        let pins = filteredPins
        let allVisibleIds = Set(pins.map(\.id))
        let allSelected = !pins.isEmpty && selectedPinIds == allVisibleIds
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
                            let previewVer = doc.pinMetadata?.link?.previewVersion ?? 0
                            let hasImg = doc.pinMetadata?.link?.previewImageBase64 != nil ? 1 : 0
                            return "\(doc.id)-\(tagCount)-\(tagging)-\(previewVer)-\(hasImg)"
                        }
                        let layoutFingerprint: Int = {
                            var fpHasher = Hasher()
                            for doc in pins {
                                let meta = doc.pinMetadata
                                fpHasher.combine(doc.id)
                                fpHasher.combine(meta?.effectiveTags.count ?? 0)
                                fpHasher.combine(meta?.isTaggingInFlight == true)
                                fpHasher.combine(meta?.link?.previewVersion ?? 0)
                                fpHasher.combine(meta?.link?.previewImageBase64 != nil)
                                fpHasher.combine(meta?.text.utf8.count ?? 0)
                            }
                            return fpHasher.finalize()
                        }()
                        PinboardMasonryLayout(columns: 2, spacing: 12, layoutFingerprint: layoutFingerprint) {
                            ForEach(pins) { doc in
                                if let pin = doc.pinMetadata {
                                    let isInFlight = bubbleCoordinator.inFlightPinId == doc.id
                                    let isPicked = selectedPinIds.contains(doc.id)
                                    IOSPinMasonryCard(
                                        doc: doc,
                                        pin: pin,
                                        isHighlighted: store.highlightedPinId == doc.id,
                                        isSelecting: isSelectingPins,
                                        isSelected: isPicked,
                                        resolvedAccent: resolvedAccent,
                                        onAccentForeground: onAccentForeground,
                                        reduceMotion: store.settings.reduceAnimations,
                                        isInFlight: isInFlight,
                                        onTap: {
                                            IOSHaptics.shared.tap()
                                            if isSelectingPins {
                                                toggleSelection(doc.id)
                                            } else {
                                                presentedPin = IOSPinPresentation(doc: doc, fromCard: true)
                                            }
                                        },
                                        onSelectMultiple: {
                                            IOSHaptics.shared.tap()
                                            isSelectingPins = true
                                            selectedPinIds.insert(doc.id)
                                        },
                                        onRefreshPreview: {
                                            IOSHaptics.shared.tap()
                                            store.refreshPinLinkPreview(id: doc.id)
                                        },
                                        onDelete: {
                                            IOSHaptics.shared.destructive()
                                            store.deletePin(id: doc.id)
                                            showUndoToast(for: [doc.id])
                                        },
                                        onConvertToDoc: {
                                            if let created = store.convertPinToDocument(pinId: doc.id, openImmediately: false) {
                                                onOpenDoc(created.id)
                                            }
                                        }
                                    )
                                    .equatable()
                                    .matchedTransitionSource(id: "pin-hero-\(doc.id)", in: pinSharedNS)
                                    .opacity(isInFlight ? 0 : 1)
                                    .modifier(ConditionalInFlightGeometryModifier(enabled: isInFlight) { rect in
                                        if rect.width > 40 && rect.height > 20 {
                                            bubbleCoordinator.inFlightCardRect = rect
                                        }
                                    })
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .animation(
                            isSelectingPins ? nil : (store.settings.reduceAnimations ? .easeInOut(duration: 0.14) : bubbleCoordinator.launchSpring),
                            value: layoutAnimationKey
                        )
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { rect in
                            if rect.width > 120 {
                                let innerW = rect.width - 28
                                let colW = max(120, (innerW - 12) * 0.5)
                                let next = CGRect(
                                    x: rect.minX + 14,
                                    y: max(150, rect.minY),
                                    width: colW,
                                    height: 150
                                )
                                let prev = bubbleCoordinator.topLeftSlotRect
                                if abs(prev.minX - next.minX) > 1.0 || abs(prev.minY - next.minY) > 1.0 || abs(prev.width - next.width) > 1.0 {
                                    bubbleCoordinator.topLeftSlotRect = next
                                }
                            }
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, isSelectingPins ? 170 : 128)
            }
            .scrollDismissesKeyboard(.interactively)
            .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)

            Group {
                if isSelectingPins {
                    batchActionDock(pins: pins)
                        .padding(.bottom, 94)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !recentlyDeletedPinIds.isEmpty {
                    undoDeleteBanner(pinIds: recentlyDeletedPinIds)
                        .padding(.bottom, 94)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isSelectingPins)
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
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isSelectingPins && !pins.isEmpty {
                    Button(allSelected ? "Deselect All" : "Select All") {
                        IOSHaptics.shared.tap()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            selectedPinIds = allSelected ? [] : allVisibleIds
                        }
                    }
                    .fontWeight(.semibold)
                }

                if !pins.isEmpty {
                    Button(isSelectingPins ? "Done" : "Select") {
                        IOSHaptics.shared.tap()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                            isSelectingPins.toggle()
                            if !isSelectingPins {
                                selectedPinIds.removeAll()
                                showBatchTagField = false
                                batchTagDraft = ""
                            }
                        }
                    }
                    .fontWeight(.semibold)
                }

                if !isSelectingPins {
                    Menu {
                        Button(roweTitle: Text("New Pin"), symbol: "pin") {
                            onOpenComposer()
                        }
                        if !pins.isEmpty {
                            Button(roweTitle: Text("Select Pins"), symbol: "checkmark.circle") {
                                IOSHaptics.shared.tap()
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    isSelectingPins = true
                                }
                            }
                        }
                        Divider()
                        Button(roweTitle: Text("Export Markdown"), symbol: "doc.plaintext") {
                            Task {
                                let md = await store.exportPinboardMarkdown()
                                exportShareText = md
                            }
                        }
                        Button(roweTitle: Text("Export HTML Gallery"), symbol: "globe") {
                            Task {
                                let html = await store.exportPinboardHTML()
                                exportShareText = html
                            }
                        }
                    } label: {
                        RoweMoreArtwork(store: store, label: "Pinboard options")
                    }
                }
            }
        }
        // Match the card to the *entire* presentation, not to a photo or a text field
        // with unrelated bounds. UIKit owns both legs, including an interactive dismissal.
        .sheet(item: $presentedPin) { route in
            IOSPinDetailSheet(
                store: store,
                doc: route.doc,
                resolvedAccent: resolvedAccent,
                onAccentForeground: onAccentForeground,
                onOpenConvertedDoc: { newDocId in
                    presentedPin = nil
                    onOpenDoc(newDocId)
                },
                onDeleted: {
                    presentedPin = nil
                    showUndoToast(for: [route.id])
                }
            )
            .modifier(IOSConnectedPresentationZoom(
                sourceID: route.fromCard ? "pin-hero-\(route.id)" : nil,
                namespace: pinSharedNS, reduceMotion: store.settings.reduceAnimations
            ))
            // A measured-content detent changed during the zoom, producing a second
            // jump. Pick one resting height before presenting. Large & scrolling remain.
            .presentationDetents([.height(route.initialHeight), .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(32)
            .presentationBackground(.ultraThinMaterial)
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
        .onAppear {
            store.backfillIncompleteLinkPreviewsIfNeeded()
        }
        .onChange(of: presentedPin.map { route in store.boardPinForPresentation(id: route.id) != nil }) { _, exists in
            if exists == false { presentedPin = nil }
        }
        .onChange(of: store.highlightedPinId) { _, newId in
            if let newId {
                if let doc = store.boardPinForPresentation(id: newId) {
                    presentedPin = IOSPinPresentation(doc: doc, fromCard: false)
                }
                store.highlightedPinId = nil
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedPinIds.contains(id) {
            selectedPinIds.remove(id)
        } else {
            selectedPinIds.insert(id)
        }
    }

    private func batchActionDock(pins: [RoweDocument]) -> some View {
        let count = selectedPinIds.count
        let hasSelection = count > 0

        return Group {
            if showBatchTagField && hasSelection {
                HStack(spacing: 8) {
                    Button {
                        IOSHaptics.shared.tap()
                        IOSKeyboard.dismiss()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            showBatchTagField = false
                        }
                    } label: {
                        RoweIcon("chevron.left", size: 13, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                    }
                    .accessibilityLabel("Close tag entry")
                    .buttonStyle(.plain)

                    RoweIcon("number", size: 13, weight: .semibold)
                        .foregroundStyle(.secondary)
                    TextField("Add tag to \(count) pins…", text: $batchTagDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .font(.system(size: 14.5))
                        .onSubmit(applyBatchTag)
                    Button(action: applyBatchTag) {
                        Text("Apply")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(onAccentForeground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(resolvedAccent))
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .disabled(batchTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: 336)
                .roweIOSGlassCapsule(interactive: true)
            } else {
                HStack(spacing: 12) {
                    Text("\(count)")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(hasSelection ? onAccentForeground : .secondary)
                        .frame(minWidth: 26, minHeight: 26)
                        .padding(.horizontal, 4)
                        .background(Circle().fill(hasSelection ? resolvedAccent : Color.primary.opacity(0.12)))
                        .contentTransition(.numericText())

                    Spacer(minLength: 4)

                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                            showBatchTagField.toggle()
                        }
                    } label: {
                        RoweIcon(showBatchTagField ? "tag.fill" : "tag", size: 16, weight: .medium)
                            .foregroundStyle(showBatchTagField ? resolvedAccent : .primary)
                            .frame(width: 38, height: 36)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(showBatchTagField ? "Close tag entry" : "Add tag to selected pins")
                    .disabled(!hasSelection)

                    Button {
                        IOSHaptics.shared.tap()
                        let ordered = pins.filter { selectedPinIds.contains($0.id) }.map(\.id)
                        if let created = store.convertPinsToDocument(pinIds: ordered, openImmediately: false) {
                            exitSelectionMode()
                            onOpenDoc(created.id)
                        }
                    } label: {
                        RoweIcon("doc.text", size: 16, weight: .medium)
                            .frame(width: 38, height: 36)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Create document from selected pins")
                    .disabled(!hasSelection)

                    Button {
                        IOSHaptics.shared.tap()
                        copySelectedPins(pins: pins)
                    } label: {
                        RoweIcon(batchCopyConfirmed ? "checkmark" : "doc.on.doc", size: 16, weight: .medium)
                            .foregroundStyle(batchCopyConfirmed ? .green : .primary)
                            .frame(width: 38, height: 36)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Copy selected pins")
                    .disabled(!hasSelection)

                    Button(role: .destructive) {
                        IOSHaptics.shared.destructive()
                        let toDelete = Array(selectedPinIds)
                        store.deletePins(ids: selectedPinIds)
                        exitSelectionMode()
                        showUndoToast(for: toDelete)
                    } label: {
                        RoweIcon("trash", size: 16, weight: .medium)
                            .foregroundStyle(hasSelection ? .red : .secondary)
                            .frame(width: 38, height: 36)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Delete selected pins")
                    .disabled(!hasSelection)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(width: 286, height: 54)
                .roweIOSGlassCapsule(interactive: true)
            }
        }
        .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        .padding(.horizontal, 20)
    }

    private func applyBatchTag() {
        let cleaned = batchTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !selectedPinIds.isEmpty else { return }
        IOSHaptics.shared.tap()
        store.addPinTag(ids: selectedPinIds, tag: cleaned)
        batchTagDraft = ""
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            showBatchTagField = false
        }
    }

    private func copySelectedPins(pins: [RoweDocument]) {
        let chosen = pins.filter { selectedPinIds.contains($0.id) }
        var textChunks: [String] = []
        var images: [UIImage] = []
        for doc in chosen {
            guard let pin = doc.pinMetadata else { continue }
            let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { textChunks.append(trimmed) }
            if let url = pin.link?.urlString, !url.isEmpty { textChunks.append(url) }
            for att in pin.attachments {
                if let data = Data(base64Encoded: att.imageBase64), let img = UIImage(data: data) {
                    images.append(img)
                }
            }
        }
        if !images.isEmpty && textChunks.isEmpty {
            UIPasteboard.general.images = images
        } else if !textChunks.isEmpty {
            UIPasteboard.general.string = textChunks.joined(separator: "\n\n")
        }
        withAnimation { batchCopyConfirmed = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation { batchCopyConfirmed = false }
        }
    }

    private func exitSelectionMode() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            isSelectingPins = false
            selectedPinIds.removeAll()
            showBatchTagField = false
            batchTagDraft = ""
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            .roweHorizontalEdgeFade()

            if !topTags.isEmpty {
                Lift(isPresented: $isTagLiftPresented) {
                    VStack(alignment: .leading, spacing: isTagLiftPresented ? 10 : 0) {
                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                isTagLiftPresented.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                RoweIcon("number", size: 11.5, weight: .bold)
                                Text(selectedTag ?? "Tags")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                if isTagLiftPresented {
                                    Spacer()
                                }
                                RoweIcon(isTagLiftPresented ? "chevron.up" : "chevron.down", size: 9.5, weight: .bold)
                            }
                            .foregroundStyle(selectedTag != nil ? resolvedAccent : .primary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isTagLiftPresented {
                            Divider().opacity(0.22)

                            ScrollView(.vertical, showsIndicators: false) {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], alignment: .leading, spacing: 8) {
                                    if selectedTag != nil {
                                        Button {
                                            IOSHaptics.shared.tap()
                                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                                selectedTag = nil
                                                isTagLiftPresented = false
                                            }
                                        } label: {
                                            IOSPackLabel(title: Text("All Tags"), symbol: "xmark.circle")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .frame(maxWidth: .infinity)
                                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                                        }
                                        .buttonStyle(RowePressScaleStyle())
                                    }

                                    ForEach(topTags, id: \.tag) { entry in
                                        let isActive = selectedTag == entry.tag
                                        Button {
                                            IOSHaptics.shared.toggle()
                                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                                selectedTag = isActive ? nil : entry.tag
                                                isTagLiftPresented = false
                                            }
                                        } label: {
                                            Text("#\(entry.tag) · \(entry.count)")
                                                .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                                                .foregroundStyle(isActive ? onAccentForeground : .primary)
                                                .lineLimit(1)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .frame(maxWidth: .infinity)
                                                .background(
                                                    Capsule().fill(isActive ? resolvedAccent : Color.primary.opacity(isDark ? 0.14 : 0.07))
                                                )
                                        }
                                        .buttonStyle(RowePressScaleStyle())
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.bottom, 10)
                            }
                            .frame(maxHeight: 200)
                        }
                    }
                    .frame(width: isTagLiftPresented ? 276 : nil, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: isTagLiftPresented ? 22 : 17, style: .continuous)
                            .fill(.regularMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: isTagLiftPresented ? 22 : 17, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.75)
                            )
                            .shadow(color: .black.opacity(isTagLiftPresented ? 0.18 : 0.0), radius: isTagLiftPresented ? 18 : 0, y: isTagLiftPresented ? 8 : 0)
                    )
                }
                .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isTagLiftPresented)
                .liftPlacement(.source(anchor: .topLeading))
                .liftDismissal(.outsideInteraction)
                .liftAvoidance(.automatic, .tabBar)
                .padding(.horizontal, 14)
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

    private func undoDeleteBanner(pinIds: [String]) -> some View {
        let label = pinIds.count == 1 ? "Pin deleted" : "\(pinIds.count) pins deleted"
        return HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 14, weight: .medium))
            Spacer()
            Button("Undo") {
                IOSHaptics.shared.tap()
                store.restorePins(ids: Set(pinIds))
                withAnimation { recentlyDeletedPinIds = [] }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(resolvedAccent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .roweIOSGlassRoundedRect(radius: 18, interactive: true)
        .padding(.horizontal, 24)
    }

    private func showUndoToast(for pinIds: [String]) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            recentlyDeletedPinIds = pinIds
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if recentlyDeletedPinIds == pinIds {
                withAnimation { recentlyDeletedPinIds = [] }
            }
        }
    }
}

// MARK: - Masonry Card View (Zero Main-Thread Image Decode)

private struct ConditionalInFlightGeometryModifier: ViewModifier {
    let enabled: Bool
    let onChange: (CGRect) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { rect in
                onChange(rect)
            }
        } else {
            content
        }
    }
}

private struct ConditionalBlurModifier: ViewModifier {
    let radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if radius > 0.01 {
            content.blur(radius: radius)
        } else {
            content
        }
    }
}

private struct ConditionalPinContextMenuModifier<MenuItems: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder let menuItems: () -> MenuItems

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu(menuItems: menuItems)
        } else {
            content
        }
    }
}

struct IOSPinMasonryCard: View, Equatable {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let resolvedAccent: Color
    let onAccentForeground: Color
    let reduceMotion: Bool
    let isInFlight: Bool
    let onTap: () -> Void
    let onSelectMultiple: () -> Void
    let onRefreshPreview: () -> Void
    let onDelete: () -> Void
    let onConvertToDoc: () -> Void

    nonisolated static func == (lhs: IOSPinMasonryCard, rhs: IOSPinMasonryCard) -> Bool {
        lhs.doc.id == rhs.doc.id &&
        lhs.pin == rhs.pin &&
        lhs.isHighlighted == rhs.isHighlighted &&
        lhs.isSelecting == rhs.isSelecting &&
        lhs.isSelected == rhs.isSelected &&
        lhs.reduceMotion == rhs.reduceMotion &&
        lhs.isInFlight == rhs.isInFlight
    }

    @State private var hasRevealed: Bool
    @State private var isGlowRunning: Bool
    @State private var glowIntensity: Double
    @State private var glowExpandScale: Double = 1.0
    @State private var glowFadeTask: Task<Void, Never>? = nil

    init(
        doc: RoweDocument,
        pin: PinMetadata,
        isHighlighted: Bool,
        isSelecting: Bool,
        isSelected: Bool,
        resolvedAccent: Color,
        onAccentForeground: Color,
        reduceMotion: Bool,
        isInFlight: Bool,
        onTap: @escaping () -> Void,
        onSelectMultiple: @escaping () -> Void,
        onRefreshPreview: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onConvertToDoc: @escaping () -> Void
    ) {
        self.doc = doc
        self.pin = pin
        self.isHighlighted = isHighlighted
        self.isSelecting = isSelecting
        self.isSelected = isSelected
        self.resolvedAccent = resolvedAccent
        self.onAccentForeground = onAccentForeground
        self.reduceMotion = reduceMotion
        self.isInFlight = isInFlight
        self.onTap = onTap
        self.onSelectMultiple = onSelectMultiple
        self.onRefreshPreview = onRefreshPreview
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
            } else if let link = pin.link, link.previewImageBase64 != nil {
                PinRichLinkCardHero(docId: doc.id, link: link, maxHeight: 168)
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
                    (isSelected || isHighlighted) ? resolvedAccent : Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08),
                    lineWidth: (isSelected || isHighlighted) ? 2.2 : 0.8
                )
        )
        .overlay(alignment: .topLeading) {
            if isSelecting {
                ZStack {
                    Circle()
                        .fill(isSelected ? resolvedAccent : Color.black.opacity(0.36))
                        .frame(width: 24, height: 24)
                    if isSelected {
                        RoweIcon("checkmark", size: 11.5, weight: .bold)
                            .foregroundStyle(onAccentForeground)
                    } else {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                    }
                }
                .shadow(color: .black.opacity(0.22), radius: 4, y: 1)
                .padding(9)
                .transition(.scale.combined(with: .opacity))
            }
        }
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
        .shadow(
            color: isSelecting ? .clear : .black.opacity(colorScheme == .dark ? 0.28 : 0.06),
            radius: isSelecting ? 0 : 8,
            y: isSelecting ? 0 : 3
        )
        .opacity(hasRevealed ? 1 : 0)
        .modifier(ConditionalBlurModifier(radius: hasRevealed ? 0 : 12))
        .scaleEffect(hasRevealed ? (isSelected ? 0.975 : 1.0) : 0.93)
        .offset(y: hasRevealed ? 0 : 10)
        .animation(isSelecting ? nil : (reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.80)), value: pin.effectiveTags)
        .animation(isSelecting ? .easeOut(duration: 0.14) : nil, value: isSelected)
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
        .modifier(ConditionalPinContextMenuModifier(enabled: !isSelecting) {
            if let first = pin.attachments.first {
                Button(roweTitle: Text("Copy Image"), symbol: "photo.on.rectangle") {
                    if let data = Data(base64Encoded: first.imageBase64), let img = UIImage(data: data) {
                        UIPasteboard.general.image = img
                    }
                }
            }
            if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                Link(destination: url) {
                    IOSPackLabel(title: Text("Open Link"), symbol: "safari")
                }
                Button(roweTitle: Text("Refresh Preview"), symbol: "arrow.clockwise") {
                    onRefreshPreview()
                }
            }
            Button(roweTitle: Text("Convert to Document"), symbol: "doc.text") {
                onConvertToDoc()
            }
            if !pin.text.isEmpty {
                Button(roweTitle: Text("Copy Text"), symbol: "doc.on.doc") {
                    UIPasteboard.general.string = pin.text
                }
            }
            Button(roweTitle: Text("Select Multiple"), symbol: "checkmark.circle") {
                onSelectMultiple()
            }
            Divider()
            Button(roweTitle: Text("Delete Pin"), symbol: "trash", role: .destructive) {
                onDelete()
            }
        })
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
                    RoweIcon("square.stack.fill", size: 10, weight: .bold)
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
        let isRedundantURL = pin.link.map { PinLinkMetadata.textIsOnlyURL(trimmed, urlString: $0.urlString) } ?? false
        let showUserText = !trimmed.isEmpty && !isRedundantURL
        let isShortQuote = pin.kind == .text && showUserText && trimmed.count <= 72

        return VStack(alignment: .leading, spacing: 7) {
            if let link = pin.link {
                PinRichLinkCardBody(
                    docId: doc.id,
                    link: link,
                    resolvedAccent: resolvedAccent,
                    isFetching: pin.isTaggingInFlight,
                    isCompact: true
                )
            }

            if showUserText {
                Text(trimmed)
                    .font(.system(
                        size: isShortQuote ? 17.5 : (pin.kind == .text ? 15 : 12.5),
                        weight: isShortQuote ? .semibold : (pin.kind == .text ? .medium : .regular),
                        design: isShortQuote ? .serif : .default
                    ))
                    .foregroundStyle(pin.link != nil ? .secondary : .primary)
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

// MARK: - Sculptural Frosted-Glass Pin Detail Sheet (Zero Wasted Space + On-Demand OCR)

private enum PinOCRCopyState: Equatable {
    case idle
    case scanning
    case copied
    case empty
}

private struct IOSPinDetailSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let resolvedAccent: Color
    let onAccentForeground: Color
    let onOpenConvertedDoc: (String) -> Void
    let onDeleted: () -> Void

    @State private var noteDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var isAddingTag: Bool = false
    @State private var currentPhotoIndex: Int = 0
    @State private var imageCopiedFeedback: Bool = false
    @State private var noteCopiedFeedback: Bool = false
    @State private var ocrState: PinOCRCopyState = .idle
    @FocusState private var tagFieldFocused: Bool

    init(store: WorkspaceStore, doc: RoweDocument, resolvedAccent: Color, onAccentForeground: Color,
         onOpenConvertedDoc: @escaping (String) -> Void, onDeleted: @escaping () -> Void) {
        self.store = store
        self.doc = doc
        self.resolvedAccent = resolvedAccent
        self.onAccentForeground = onAccentForeground
        self.onDeleted = onDeleted
        self.onOpenConvertedDoc = onOpenConvertedDoc
        // Lay out the note at its actual height on the very first frame.
        _noteDraft = State(initialValue: doc.pinMetadata?.text ?? "")
    }

    private var isDark: Bool { colorScheme == .dark }

    private var livePin: PinMetadata? {
        store.boardPinForPresentation(id: doc.id)?.pinMetadata
    }

    private var kindTitle: String {
        switch livePin?.kind ?? .text {
        case .media: return "Photo Pin"
        case .link: return "Link Pin"
        case .text: return "Note Pin"
        }
    }

    private var dockTileFill: Color {
        isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.86)
    }

    private var dockPrimaryFill: Color {
        isDark ? Color.white.opacity(0.92) : Color.white
    }

    private var dockPrimaryInk: Color {
        Color(hex: "#14161A")
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            if let pin = livePin {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Minimal Floating Header (zero NavigationStack chrome)
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kindTitle)
                                .font(.system(size: 18, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary)
                            Text(pin.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            IOSHaptics.shared.tap()
                            dismiss()
                        } label: {
                            RoweIcon("xmark", size: 13, weight: .bold)
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("Close pin")
                        .buttonStyle(RowePressScaleStyle())
                        .roweIOSGlass(in: Circle(), interactive: true)
                    }

                    // 2. Hero Photo Stage (aspect-hugging height, zero dead space)
                    if !pin.attachments.isEmpty {
                        photoHeroStage(pin.attachments)
                    }

                    // 3. Compact Link Banner (only for link pins)
                    if let link = pin.link {
                        linkBanner(link)
                    }

                    // 4. Borderless Editorial Note directly on frosted surface (debounced to prevent per-keystroke fastSync)
                    TextField("Add a note…", text: $noteDraft, axis: .vertical)
                        .font(.system(size: pin.attachments.isEmpty ? 18 : 15.5, weight: pin.attachments.isEmpty ? .medium : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1...8)
                        .padding(.horizontal, 2)
                        .task(id: noteDraft) {
                            guard noteDraft != (livePin?.text ?? "") else { return }
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            guard !Task.isCancelled else { return }
                            store.updatePin(id: doc.id) { $0.text = noteDraft }
                        }
                        .onDisappear {
                            if noteDraft != (livePin?.text ?? "") {
                                store.updatePin(id: doc.id) { $0.text = noteDraft }
                            }
                        }

                    // 5. Compact Single-Row Inline Tag Strip (+ expands inline)
                    inlineTagStrip(pin)

                    // 6. Sculptural 3-Node Bottom Action Dock (Luna Ring 4 symmetry)
                    sculpturalActionDock(pin)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 18)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func photoHeroStage(_ attachments: [PinMediaAttachment]) -> some View {
        let safeIdx = min(max(0, currentPhotoIndex), attachments.count - 1)
        let activeAtt = attachments[safeIdx]
        let availableW = max(240, UIScreen.main.bounds.width - 40)
        let naturalH = availableW / CGFloat(max(0.45, activeAtt.aspectRatio))
        let stageH = min(max(naturalH, 165), 285)

        return ZStack(alignment: .bottomTrailing) {
            TabView(selection: $currentPhotoIndex) {
                ForEach(Array(attachments.enumerated()), id: \.element.id) { index, att in
                    PinCachedCGImageView(
                        attachmentId: att.id,
                        base64: att.imageBase64,
                        dominantHex: att.dominantHex,
                        maxPixel: 1280,
                        previewPixel: 720,
                        contentMode: .fit
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .contextMenu {
                        Button(roweTitle: Text("Copy Image"), symbol: "photo.on.rectangle") {
                            copyImageAttachment(att)
                        }
                        Button(roweTitle: Text("Copy Image Text"), symbol: "text.viewfinder") {
                            if let pin = livePin {
                                runOnDemandOCRAndCopy(pin: pin)
                            }
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: attachments.count > 1 ? .automatic : .never))
            .frame(height: stageH)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: stageH)

            if attachments.count > 1 {
                Text("\(safeIdx + 1) / \(attachments.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .padding(10)
            }
        }
    }

    private func linkBanner(_ link: PinLinkMetadata) -> some View {
        PinRichLinkDetailCard(
            docId: doc.id,
            link: link,
            resolvedAccent: resolvedAccent,
            isRefreshing: livePin?.isTaggingInFlight == true,
            onRefresh: {
                IOSHaptics.shared.tap()
                store.refreshPinLinkPreview(id: doc.id)
            },
            onOpen: {
                if let url = URL(string: link.urlString) {
                    IOSHaptics.shared.tap()
                    openURL(url)
                }
            }
        )
    }

    private func inlineTagStrip(_ pin: PinMetadata) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(pin.effectiveTags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text("#\(tag)")
                            .font(.system(size: 12.5, weight: .medium))
                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.removePinTag(id: doc.id, tag: tag)
                            }
                        } label: {
                            RoweIcon("xmark", size: 8.5, weight: .bold)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                    .foregroundStyle(.primary.opacity(0.9))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.11 : 0.07)))
                }

                if isAddingTag {
                    HStack(spacing: 5) {
                        Text("#")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("tag", text: $newTagDraft)
                            .font(.system(size: 12.5, weight: .medium))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($tagFieldFocused)
                            .frame(minWidth: 56, maxWidth: 110)
                            .onSubmit {
                                commitNewTag()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                    isAddingTag = false
                                }
                            }
                        Button {
                            if !newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                commitNewTag()
                            }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                isAddingTag = false
                            }
                        } label: {
                            RoweIcon(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "xmark" : "checkmark", size: 10, weight: .bold)
                                .foregroundStyle(.primary)
                        }
                        .accessibilityLabel(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Cancel tag" : "Add tag")
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.15 : 0.09)))
                    .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .opacity))
                } else {
                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            isAddingTag = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            tagFieldFocused = true
                        }
                    } label: {
                        HStack(spacing: 3) {
                            RoweIcon("plus", size: 10.5, weight: .bold)
                            if pin.effectiveTags.isEmpty {
                                Text("Tag")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, pin.effectiveTags.isEmpty ? 10 : 8.5)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.primary.opacity(isDark ? 0.08 : 0.055)))
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }
            .padding(.horizontal, 6)
        }
        .roweHorizontalEdgeFade(edgeWidth: 14)
        .padding(.horizontal, -6)
    }

    private func sculpturalActionDock(_ pin: PinMetadata) -> some View {
        let hasPhotos = !pin.attachments.isEmpty
        let pastelSky = Color(hex: "#B9D3F8")
        let pastelPeach = Color(hex: "#F5CEB5")
        let pastelMint = Color(hex: "#B7E5C8")
        let pastelSeafoam = Color(hex: "#B5E2DB")
        let pastelRose = Color(hex: "#F3B8BE")
        let pastelInk = Color(hex: "#181A1F")
        let roseInk = Color(hex: "#4D161C")

        return IOSGlassMorphContainer(spacing: 12) {
            HStack(spacing: 10) {
                if hasPhotos {
                    // Left Sculptural Circle: Copy Image (Soft Pastel Sky/Mint Interactive Liquid Glass)
                    let imgTint = imageCopiedFeedback ? pastelMint : pastelSky
                    Button {
                        let safeIdx = min(max(0, currentPhotoIndex), pin.attachments.count - 1)
                        copyImageAttachment(pin.attachments[safeIdx])
                    } label: {
                        VStack(spacing: 3) {
                            RoweIcon(imageCopiedFeedback ? "checkmark" : "photo.on.rectangle", size: 16, weight: .semibold)
                            Text(imageCopiedFeedback ? "Copied" : "Image")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(pastelInk)
                        .frame(width: 60, height: 60)
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlass(in: Circle(), interactive: true, tint: imgTint.opacity(0.84))

                    // Center Sculptural Pill: On-Demand Copy Text (Accent Interactive Liquid Glass)
                    let centerTint: Color = switch ocrState {
                    case .copied: pastelMint
                    case .empty: pastelPeach
                    default: resolvedAccent
                    }
                    let centerForeground: Color = (ocrState == .copied || ocrState == .empty) ? pastelInk : onAccentForeground
                    Button {
                        runOnDemandOCRAndCopy(pin: pin)
                    } label: {
                        HStack(spacing: 7) {
                            switch ocrState {
                            case .idle:
                                RoweIcon("text.viewfinder", size: 15, weight: .semibold)
                                Text("Copy Text")
                                    .font(.system(size: 15, weight: .semibold))
                            case .scanning:
                                ProgressView()
                                    .tint(centerForeground)
                                    .scaleEffect(0.85)
                                Text("Reading…")
                                    .font(.system(size: 15, weight: .semibold))
                            case .copied:
                                RoweIcon("checkmark", size: 14, weight: .bold)
                                Text("Copied Text")
                                    .font(.system(size: 15, weight: .semibold))
                            case .empty:
                                RoweIcon("text.magnifyingglass", size: 14, weight: .semibold)
                                Text("No Text Found")
                                    .font(.system(size: 14.5, weight: .semibold))
                            }
                        }
                        .foregroundStyle(centerForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true, tint: centerTint.opacity(0.86))
                    .disabled(ocrState == .scanning)

                    // Right Sculptural Circle: Open as Doc (Soft Pastel Peach Interactive Liquid Glass)
                    Button {
                        IOSHaptics.shared.tap()
                        if let created = store.convertPinToDocument(pinId: doc.id, openImmediately: false) {
                            onOpenConvertedDoc(created.id)
                        }
                    } label: {
                        VStack(spacing: 3) {
                            RoweIcon("doc.text", size: 16, weight: .semibold)
                            Text("Doc")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(pastelInk)
                        .frame(width: 60, height: 60)
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlass(in: Circle(), interactive: true, tint: pastelPeach.opacity(0.84))
                } else {
                    // Non-photo Pin 3-Node Interactive Liquid Glass Dock: [Copy] [Open as Doc] [Open Link / Delete]
                    let copyTint = noteCopiedFeedback ? pastelMint : pastelSky
                    Button {
                        IOSHaptics.shared.tap()
                        let payload = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (pin.link?.urlString ?? "")
                            : noteDraft
                        if !payload.isEmpty {
                            UIPasteboard.general.string = payload
                            withAnimation { noteCopiedFeedback = true }
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_400_000_000)
                                withAnimation { noteCopiedFeedback = false }
                            }
                        }
                    } label: {
                        VStack(spacing: 3) {
                            RoweIcon(noteCopiedFeedback ? "checkmark" : "doc.on.doc", size: 16, weight: .semibold)
                            Text(noteCopiedFeedback ? "Copied" : "Copy")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(pastelInk)
                        .frame(width: 60, height: 60)
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlass(in: Circle(), interactive: true, tint: copyTint.opacity(0.84))

                    Button {
                        IOSHaptics.shared.tap()
                        if let created = store.convertPinToDocument(pinId: doc.id, openImmediately: false) {
                            onOpenConvertedDoc(created.id)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            RoweIcon("doc.text", size: 15, weight: .semibold)
                            Text("Open as Doc")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(onAccentForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true, tint: resolvedAccent.opacity(0.86))

                    if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                        Button {
                            IOSHaptics.shared.tap()
                            openURL(url)
                        } label: {
                            VStack(spacing: 3) {
                                RoweIcon("safari", size: 16, weight: .semibold)
                                Text("Open")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(pastelInk)
                            .frame(width: 60, height: 60)
                            .contentShape(Circle())
                        }
                        .buttonStyle(RowePressScaleStyle())
                        .roweIOSGlass(in: Circle(), interactive: true, tint: pastelSeafoam.opacity(0.84))
                    } else {
                        Button(role: .destructive) {
                            IOSHaptics.shared.destructive()
                            store.deletePin(id: doc.id)
                            onDeleted()
                        } label: {
                            VStack(spacing: 3) {
                                RoweIcon("trash", size: 16, weight: .semibold)
                                Text("Delete")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(roseInk)
                            .frame(width: 60, height: 60)
                            .contentShape(Circle())
                        }
                        .buttonStyle(RowePressScaleStyle())
                        .roweIOSGlass(in: Circle(), interactive: true, tint: pastelRose.opacity(0.86))
                    }
                }
            }
        }
    }

    private func copyImageAttachment(_ att: PinMediaAttachment) {
        IOSHaptics.shared.tap()
        if let data = Data(base64Encoded: att.imageBase64), let img = UIImage(data: data) {
            UIPasteboard.general.image = img
            withAnimation { imageCopiedFeedback = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                withAnimation { imageCopiedFeedback = false }
            }
        }
    }

    private func runOnDemandOCRAndCopy(pin: PinMetadata) {
        IOSHaptics.shared.tap()
        if let cached = pin.extractedOCRText?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
            UIPasteboard.general.string = cached
            withAnimation { ocrState = .copied }
            resetOCRFeedback()
            return
        }

        let base64List = pin.attachments.map(\.imageBase64)
        guard !base64List.isEmpty else {
            withAnimation { ocrState = .empty }
            resetOCRFeedback()
            return
        }

        withAnimation { ocrState = .scanning }
        Task {
            let recognized = await Task.detached(priority: .userInitiated) { () -> String in
                var chunks: [String] = []
                for b64 in base64List {
                    guard let data = Data(base64Encoded: b64),
                          let src = CGImageSourceCreateWithData(data as CFData, nil),
                          let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.usesLanguageCorrection = true
                    let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
                    try? handler.perform([req])
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { chunks.append(joined) }
                }
                return chunks.joined(separator: "\n\n")
            }.value

            await MainActor.run {
                if !recognized.isEmpty {
                    UIPasteboard.general.string = recognized
                    store.updatePin(id: doc.id) { $0.extractedOCRText = recognized }
                    IOSHaptics.shared.tap()
                    withAnimation { ocrState = .copied }
                } else {
                    withAnimation { ocrState = .empty }
                }
                resetOCRFeedback()
            }
        }
    }

    private func resetOCRFeedback() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            withAnimation { ocrState = .idle }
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
    @Environment(\.scenePhase) private var scenePhase
    let cornerRadius: CGFloat
    let intensity: Double
    let expandScale: Double
    let isDark: Bool
    let reduceMotion: Bool

    private let pad: CGFloat = 18

    var body: some View {
        if reduceMotion || intensity <= 0.002 || scenePhase != .active {
            EmptyView()
        } else {
            GeometryReader { geo in
                let w = geo.size.width + pad * 2
                let h = geo.size.height + pad * 2
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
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
}

private struct IOSActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
