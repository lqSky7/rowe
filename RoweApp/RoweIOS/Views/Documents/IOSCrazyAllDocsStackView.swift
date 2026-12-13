import SwiftUI
import UIKit
import RoweCore

/// Lightweight in-memory thumbnail cache so fanned collage photo cards scroll at a locked 120fps.
@MainActor
private final class CrazyStackImageCache {
    static let shared = CrazyStackImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 48
    }

    func image(for blockId: String, base64: String) -> UIImage? {
        let key = blockId as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let raw = UIImage(data: data) else {
            return nil
        }
        // Downsample to crisp preview size (~240px) so GPU compositing stays effortless
        let maxSide: CGFloat = 240
        let longest = max(raw.size.width, raw.size.height)
        let finalImg: UIImage
        if longest > maxSide && longest > 0 {
            let scale = maxSide / longest
            let sz = CGSize(width: max(1, floor(raw.size.width * scale)), height: max(1, floor(raw.size.height * scale)))
            let renderer = UIGraphicsImageRenderer(size: sz)
            finalImg = renderer.image { _ in raw.draw(in: CGRect(origin: .zero, size: sz)) }
        } else {
            finalImg = raw
        }
        cache.setObject(finalImg, forKey: key)
        return finalImg
    }
}

private enum CrazyCardTier: Equatable {
    case hero
    case medium
    case pill
}

private struct CrazyCardTopFrame: Equatable {
    let docId: String
    let title: String
    let minY: CGFloat
    let tintHex: String
}

/// Experimental iOS-only "Crazy All Docs View" inspired by spatial accordion card stacks:
/// - Edge-to-edge smoked/frosted glass vertical stack with ambient per-document inner glows
/// - Dynamic focal hierarchy: center/focused card opens into a tall hero card with fanned live mini-cards
///   (paper snippets + embedded photos), neighbors show medium peek previews, outer docs compress into sleek pills
/// - Top card smoothly compresses and splits around the Dynamic Island into left/right mini-pill fragments
/// - Two-finger pinch-out (or tap on focal card) triggers a 3D depth accordion zoom where surrounding cards
///   narrow horizontally and recede behind the expanding document before opening.
struct IOSCrazyAllDocsStackView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let docs: [RoweDocument]
    let isTrashMode: Bool
    let isSelecting: Bool
    @Binding var selectedIds: Set<String>
    var onOpenDoc: (String) -> Void
    var onRenameDoc: (RoweDocument) -> Void
    var onRequestPermanentDelete: (RoweDocument) -> Void

    @State private var focusedDocId: String? = nil
    @State private var pinchingDocId: String? = nil
    @State private var pinchProgress: CGFloat = 0
    @State private var isLaunchingDocId: String? = nil
    @State private var dynamicIslandSplit: (title: String, progress: CGFloat, tintHex: String)? = nil
    @State private var lastFocusHapticId: String? = nil

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var activeFocalDocId: String? {
        if let focusedDocId, docs.contains(where: { $0.id == focusedDocId }) {
            return focusedDocId
        }
        if docs.count >= 3 { return docs[min(1, docs.count - 1)].id }
        return docs.first?.id
    }

    private var activeZoomDocId: String? {
        isLaunchingDocId ?? pinchingDocId
    }

    private var activeZoomProgress: CGFloat {
        if isLaunchingDocId != nil { return 1.0 }
        return pinchProgress
    }

    var body: some View {
        GeometryReader { outerGeo in
            let viewportHeight = max(1, outerGeo.size.height)
            let topSafe = outerGeo.safeAreaInsets.top

            ZStack(alignment: .top) {
                // Moody spatial backdrop with subtle focal aura
                spatialBackdrop

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(docs.enumerated()), id: \.element.id) { index, doc in
                                let tier = cardTier(for: doc, at: index)
                                let isZoomTarget = activeZoomDocId == doc.id
                                let zoomOffsetSign = relativeZoomDirection(for: doc, index: index)

                                crazyCardRow(
                                    doc: doc,
                                    index: index,
                                    tier: tier,
                                    viewportHeight: viewportHeight,
                                    topSafe: topSafe,
                                    isZoomTarget: isZoomTarget,
                                    zoomDirection: zoomOffsetSign,
                                    scrollProxy: proxy
                                )
                                .id(doc.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 130)
                    }
                    .coordinateSpace(name: "crazyDocsScroll")
                }

                // Dynamic Island split mini-pill fragments when the top card scrolls beneath the notch
                if let split = dynamicIslandSplit, split.progress > 0.04, activeZoomProgress < 0.25 {
                    dynamicIslandSplitOverlay(
                        title: split.title,
                        progress: split.progress,
                        tintHex: split.tintHex
                    )
                    .padding(.top, max(4, topSafe - 42))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
        }
        .onAppear {
            if focusedDocId == nil {
                focusedDocId = docs.count >= 3 ? docs[1].id : docs.first?.id
            }
        }
        .onChange(of: docs.map(\.id)) { _, ids in
            if let current = focusedDocId, !ids.contains(current) {
                focusedDocId = ids.count >= 3 ? ids[1] : ids.first
            }
        }
    }

    private var spatialBackdrop: some View {
        let focalDoc = docs.first(where: { $0.id == activeFocalDocId })
        let auraColor = focalDoc.map { Color(hex: ambientHex(for: $0)) } ?? resolvedAccent
        return ZStack {
            (isDark ? Color(white: 0.04) : Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    auraColor.opacity(isDark ? 0.16 : 0.12),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.45), value: activeFocalDocId)
        }
    }

    private func cardTier(for doc: RoweDocument, at index: Int) -> CrazyCardTier {
        if doc.id == activeFocalDocId {
            return .hero
        }
        if let focalId = activeFocalDocId,
           let focalIdx = docs.firstIndex(where: { $0.id == focalId }) {
            let dist = abs(index - focalIdx)
            if dist == 1 {
                // Keep sparse/short neighbor docs sleek pills when there are multiple items,
                // or medium preview cards when they have rich content (matching Dot's organic rhythm).
                let hasRichContent = doc.blocks.contains {
                    !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.kind == .image
                }
                return hasRichContent ? .medium : .pill
            }
            if dist == 2 && doc.blocks.contains(where: { $0.kind == .image }) {
                return .medium
            }
            return .pill
        }
        return index == 0 ? .hero : .pill
    }

    private func relativeZoomDirection(for doc: RoweDocument, index: Int) -> CGFloat {
        guard let zoomId = activeZoomDocId,
              let zoomIdx = docs.firstIndex(where: { $0.id == zoomId }) else {
            return 0
        }
        if index < zoomIdx { return -1 }
        if index > zoomIdx { return 1 }
        return 0
    }

    private func baseHeight(for tier: CrazyCardTier) -> CGFloat {
        switch tier {
        case .hero: return 226
        case .medium: return 152
        case .pill: return 56
        }
    }

    @ViewBuilder
    private func crazyCardRow(
        doc: RoweDocument,
        index: Int,
        tier: CrazyCardTier,
        viewportHeight: CGFloat,
        topSafe: CGFloat,
        isZoomTarget: Bool,
        zoomDirection: CGFloat,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let zoom = activeZoomProgress
        let isOtherDuringZoom = activeZoomDocId != nil && !isZoomTarget
        let targetHeight = baseHeight(for: tier) + (isZoomTarget ? zoom * 165 : 0)
        let auraHex = ambientHex(for: doc)
        let isSelected = selectedIds.contains(doc.id)

        CrazyStackCardContent(
            doc: doc,
            tier: isZoomTarget && zoom > 0.18 ? .hero : tier,
            auraHex: auraHex,
            zoomProgress: isZoomTarget ? zoom : 0,
            isSelected: isSelected,
            isSelecting: isSelecting,
            accentColor: resolvedAccent,
            isDark: isDark
        )
        .frame(maxWidth: .infinity)
        .frame(height: targetHeight)
        .clipShape(RoundedRectangle(cornerRadius: tier == .pill && !isZoomTarget ? 26 : 30, style: .continuous))
        // 3D depth accordion reaction during pinch-out / launch zoom:
        // Surrounding cards narrow horizontally (receding in Z-depth), shift outward, and dim smoothly.
        .scaleEffect(
            x: isOtherDuringZoom ? max(0.76, 1.0 - zoom * 0.22) : (isZoomTarget ? 1.0 + zoom * 0.045 : 1.0),
            y: isOtherDuringZoom ? max(0.90, 1.0 - zoom * 0.08) : 1.0,
            anchor: .center
        )
        .offset(y: isOtherDuringZoom ? zoomDirection * zoom * 95 : 0)
        .opacity(isOtherDuringZoom ? max(0.18, 1.0 - zoom * 0.72) : 1.0)
        .blur(radius: isOtherDuringZoom ? zoom * 2.2 : 0)
        .zIndex(isZoomTarget ? 100 : Double(50 - min(index, 49)))
        .visualEffect { content, proxy in
            let frame = proxy.frame(in: .named("crazyDocsScroll"))
            // Subtle top-edge compression as cards approach the Dynamic Island
            let topEdgeRatio = min(max((46 - frame.minY) / 76, 0), 1)
            let topScaleX = 1.0 - topEdgeRatio * 0.09
            let topScaleY = 1.0 - topEdgeRatio * 0.14
            let topOpacity = 1.0 - topEdgeRatio * 0.55

            // Subtle bottom-edge softening
            let bottomDist = frame.maxY - viewportHeight
            let bottomRatio = min(max(bottomDist / 160, 0), 1)
            let bottomScaleX = 1.0 - bottomRatio * 0.04

            return content
                .scaleEffect(x: topScaleX * bottomScaleX, y: topScaleY, anchor: .top)
                .opacity(topOpacity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named("crazyDocsScroll")).minY
        } action: { minY in
            // Track when a top card crosses beneath the Dynamic Island band to render split fragments
            if minY < 14 && minY > -54 {
                let p = min(max((14 - minY) / 42, 0), 1)
                dynamicIslandSplit = (doc.displayTitle, p, auraHex)
            } else if dynamicIslandSplit?.title == doc.displayTitle && (minY >= 14 || minY <= -54) {
                dynamicIslandSplit = nil
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onTapGesture {
            if isSelecting {
                IOSHaptics.shared.tap()
                withAnimation(IOSTheme.microSpring(reduceMotion: reduceMotion)) {
                    if selectedIds.contains(doc.id) {
                        selectedIds.remove(doc.id)
                    } else {
                        selectedIds.insert(doc.id)
                    }
                }
                return
            }

            if tier == .pill {
                IOSHaptics.shared.tap()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                    focusedDocId = doc.id
                    scrollProxy.scrollTo(doc.id, anchor: .center)
                }
            } else {
                launchDocumentWithAccordionZoom(doc)
            }
        }
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.02)
                .onChanged { value in
                    guard !isSelecting, isLaunchingDocId == nil else { return }
                    let mag = value.magnification
                    guard mag > 1.01 else { return }
                    if pinchingDocId != doc.id {
                        pinchingDocId = doc.id
                        focusedDocId = doc.id
                        IOSHaptics.shared.tap()
                    }
                    let progress = min(max((mag - 1.0) / 0.46, 0), 1.0)
                    pinchProgress = progress
                    if progress >= 0.62 && lastFocusHapticId != doc.id {
                        lastFocusHapticId = doc.id
                        IOSHaptics.shared.snap()
                    }
                }
                .onEnded { value in
                    guard pinchingDocId == doc.id else { return }
                    let shouldOpen = value.magnification >= 1.22 || pinchProgress >= 0.44
                    lastFocusHapticId = nil
                    if shouldOpen {
                        launchDocumentWithAccordionZoom(doc)
                    } else {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            pinchingDocId = nil
                            pinchProgress = 0
                        }
                    }
                }
        )
        .contextMenu {
            if isTrashMode {
                Button("Restore Document", systemImage: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    store.restoreDocument(docId: doc.id)
                }
                Button("Delete Forever", systemImage: "trash", role: .destructive) {
                    onRequestPermanentDelete(doc)
                }
            } else {
                Button("Open", systemImage: "doc.text") {
                    onOpenDoc(doc.id)
                }
                Button(doc.isStarred ? "Unstar" : "Star", systemImage: doc.isStarred ? "star.slash" : "star") {
                    store.toggleStarDocument(docId: doc.id)
                }
                Button("Rename…", systemImage: "pencil") {
                    onRenameDoc(doc)
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    store.duplicateDocument(docId: doc.id)
                }
                Divider()
                Button("Move to Trash", systemImage: "trash", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    store.moveDocumentToTrash(docId: doc.id)
                }
            }
        }
        .animation(.spring(response: 0.40, dampingFraction: 0.84), value: focusedDocId)
        .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.86), value: pinchProgress)
        .animation(.spring(response: 0.32, dampingFraction: 0.84), value: isLaunchingDocId)
    }

    private func launchDocumentWithAccordionZoom(_ doc: RoweDocument) {
        guard isLaunchingDocId == nil else { return }
        IOSHaptics.shared.snap()
        focusedDocId = doc.id
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            isLaunchingDocId = doc.id
            pinchingDocId = nil
            pinchProgress = 1.0
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 190_000_000)
            onOpenDoc(doc.id)
            try? await Task.sleep(nanoseconds: 250_000_000)
            isLaunchingDocId = nil
            pinchProgress = 0
        }
    }

    /// Left/right mini-pill fragments flanking the Dynamic Island as the topmost card scrolls past it.
    private func dynamicIslandSplitOverlay(title: String, progress: CGFloat, tintHex: String) -> some View {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let mid = max(1, trimmed.count / 2)
        let leftPart = String(trimmed.prefix(min(mid, 10))) + "…"
        let rightPart = "…" + String(trimmed.suffix(min(trimmed.count - mid, 9)))

        return HStack(spacing: 0) {
            Text(leftPart)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.62) : Color.primary.opacity(0.62))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isDark ? Color(white: 0.14).opacity(0.88) : Color(uiColor: .secondarySystemGroupedBackground).opacity(0.92))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.25), lineWidth: 0.6))
                )
                .offset(x: -(1 - progress) * 14)

            Spacer(minLength: 132) // Clear width around Dynamic Island

            Text(rightPart)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.62) : Color.primary.opacity(0.62))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isDark ? Color(white: 0.14).opacity(0.88) : Color(uiColor: .secondarySystemGroupedBackground).opacity(0.92))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.25), lineWidth: 0.6))
                )
                .offset(x: (1 - progress) * 14)
        }
        .padding(.horizontal, 12)
        .opacity(Double(progress) * 0.92)
        .scaleEffect(0.92 + progress * 0.08)
    }

    private func ambientHex(for doc: RoweDocument) -> String {
        if let firstBackdrop = doc.style.backdropColorsHex.first, !firstBackdrop.isEmpty {
            return firstBackdrop
        }
        if let docColor = doc.style.documentColorHex,
           docColor.lowercased() != "#ffffff",
           docColor.lowercased() != "#000000" {
            return docColor
        }
        // Curated serene pastel auras inspired by Dot's blush/amber/slate glows
        let palette = ["#D89EB2", "#C9A791", "#8FAAC4", "#98B6A5", "#B3A3CF", "#D2B78A"]
        var hash: UInt64 = 14695981039346656037
        for byte in doc.id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return palette[Int(hash % UInt64(palette.count))]
    }
}

// MARK: - Individual Smoked-Glass Accordion Card

private struct CrazyStackCardContent: View {
    let doc: RoweDocument
    let tier: CrazyCardTier
    let auraHex: String
    let zoomProgress: CGFloat
    let isSelected: Bool
    let isSelecting: Bool
    let accentColor: Color
    let isDark: Bool

    private var activeBlocks: [Block] {
        doc.blocks.filter { $0.deletedAt == nil }
    }

    private var previewTexts: [String] {
        var out: [String] = []
        for blk in activeBlocks {
            let trimmed = blk.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                out.append(trimmed)
                if out.count >= 4 { break }
            }
        }
        return out
    }

    private var previewImages: [(id: String, image: UIImage)] {
        var out: [(String, UIImage)] = []
        for blk in activeBlocks where blk.kind == .image {
            if let b64 = blk.imageBase64, !b64.isEmpty,
               let img = CrazyStackImageCache.shared.image(for: blk.id, base64: b64) {
                out.append((blk.id, img))
                if out.count >= 2 { break }
            }
        }
        return out
    }

    private var auraColor: Color {
        Color(hex: auraHex)
    }

    var body: some View {
        ZStack {
            // Smoked / frosted glass base
            cardBackground

            switch tier {
            case .pill:
                pillLayout
            case .medium:
                mediumLayout
            case .hero:
                heroLayout
            }

            if isSelecting {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(isSelected ? accentColor : .secondary)
                            .padding(14)
                    }
                    Spacer()
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: tier == .pill ? 26 : 30, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? AnyShapeStyle(accentColor.opacity(0.85))
                        : AnyShapeStyle(LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? (tier == .hero ? 0.22 : 0.13) : 0.65),
                                Color.white.opacity(isDark ? 0.04 : 0.18)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )),
                    lineWidth: isSelected ? 2 : 0.85
                )
        )
    }

    private var cardBackground: some View {
        ZStack {
            if isDark {
                Color(white: tier == .hero ? 0.13 : (tier == .medium ? 0.105 : 0.095))
            } else {
                Color(uiColor: .secondarySystemGroupedBackground)
            }

            // Ambient radial glow behind centered title (brightens subtly when zooming in)
            if tier != .pill {
                RadialGradient(
                    colors: [
                        auraColor.opacity((tier == .hero ? 0.34 : 0.18) + Double(zoomProgress) * 0.22),
                        auraColor.opacity(tier == .hero ? 0.10 : 0.03),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.36),
                    startRadius: 12,
                    endRadius: tier == .hero ? 220 : 150
                )
            } else {
                LinearGradient(
                    colors: [
                        auraColor.opacity(isDark ? 0.07 : 0.05),
                        Color.clear
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
    }

    private var pillLayout: some View {
        HStack(spacing: 8) {
            if doc.isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Text(doc.displayTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.84) : .primary)
                .lineLimit(1)
            if doc.isStarred {
                Image(systemName: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(auraColor)
            }
        }
        .padding(.horizontal, 22)
    }

    private var mediumLayout: some View {
        VStack(spacing: 10) {
            Text(doc.displayTitle)
                .font(.system(size: 17.5, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.92) : .primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .padding(.top, 18)

            Spacer(minLength: 4)

            if doc.isLocked {
                miniLockedPill
                    .padding(.bottom, -6)
            } else if let firstImg = previewImages.first {
                Image(uiImage: firstImg.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 174, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                    .offset(y: 12)
            } else {
                miniPaperSheet(
                    heading: previewTexts.first ?? doc.displayTitle,
                    body: previewTexts.dropFirst().prefix(2).joined(separator: "\n"),
                    footer: doc.updatedAt.formatted(.dateTime.month(.abbreviated).day()),
                    width: 178,
                    height: 90
                )
                .offset(y: 12)
            }
        }
    }

    private var heroLayout: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text(doc.displayTitle)
                    .font(.system(size: 20.5, weight: .bold))
                    .foregroundStyle(isDark ? Color.white : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 26)
            }
            .padding(.top, 20)

            Spacer(minLength: 4)

            if doc.isLocked {
                miniLockedPill
                    .padding(.bottom, 12)
            } else {
                fannedCollagePreview
                    .scaleEffect(1.0 + zoomProgress * 0.14)
                    .offset(y: 14 - zoomProgress * 18)
            }
        }
    }

    /// Overlapping fanned miniature paper/photo cards rising from the bottom half of the hero card.
    private var fannedCollagePreview: some View {
        let images = previewImages
        let texts = previewTexts
        let spread = 1.0 + zoomProgress * 0.25

        return ZStack {
            // Left tilted mini-card (quote / snippet)
            miniPaperSheet(
                heading: texts.first ?? "Notes",
                body: texts.count > 1 ? texts[1] : doc.previewSnippet,
                footer: "\(activeBlocks.count) blocks",
                width: 132,
                height: 112
            )
            .rotationEffect(.degrees(-7.5 * (1.0 - zoomProgress * 0.55)))
            .offset(x: -64 * spread, y: 12)

            // Right tilted mini-card (embedded photo if present, otherwise date overview card)
            if let img = images.first {
                Image(uiImage: img.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 124, height: 116)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
                    .rotationEffect(.degrees(7.0 * (1.0 - zoomProgress * 0.55)))
                    .offset(x: 64 * spread, y: 8)
            } else {
                miniDateOverviewCard
                    .rotationEffect(.degrees(7.0 * (1.0 - zoomProgress * 0.55)))
                    .offset(x: 64 * spread, y: 10)
            }

            // Center hero mini-card floating cleanly above the fan
            if images.count >= 2 {
                Image(uiImage: images[1].image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 136, height: 122)
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.42), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.36), radius: 14, y: 7)
                    .offset(y: 2)
            } else {
                miniPaperSheet(
                    heading: texts.count > 2 ? texts[2] : doc.displayTitle,
                    body: texts.dropFirst().prefix(3).joined(separator: "\n"),
                    footer: doc.updatedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                    width: 142,
                    height: 118
                )
                .offset(y: 2)
            }
        }
        .frame(height: 126)
    }

    private func miniPaperSheet(
        heading: String,
        body: String,
        footer: String,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(white: 0.12))
                .lineLimit(2)

            if !body.isEmpty {
                Text(body)
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(Color(white: 0.36))
                    .lineSpacing(1.5)
                    .lineLimit(3)
            }

            Spacer(minLength: 2)

            Text(footer)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(Color(white: 0.50))
                .lineLimit(1)
        }
        .padding(11)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.black.opacity(0.06), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
    }

    private var miniDateOverviewCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(doc.updatedAt.formatted(.dateTime.weekday(.wide)))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(white: 0.48))
            Text(doc.updatedAt.formatted(.dateTime.month(.abbreviated).day()))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(white: 0.12))
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle()
                    .fill(auraColor)
                    .frame(width: 6, height: 6)
                Text(doc.tags.first.map { "#\($0)" } ?? "Updated")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color(white: 0.45))
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 124, height: 112, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.96))
        )
        .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
    }

    private var miniLockedPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: 12))
            Text("PIN Locked")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(isDark ? Color.white.opacity(0.75) : .secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.primary.opacity(0.10)))
    }
}
