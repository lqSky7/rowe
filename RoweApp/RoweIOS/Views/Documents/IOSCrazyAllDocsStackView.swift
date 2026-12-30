import SwiftUI
import UIKit
import RoweCore

private enum StackPhotoOwner: EnvironmentKey {
    static let defaultValue: [String?] = []
}
private extension EnvironmentValues {
    var stackPhotoOwner: [String?] {
        get { self[StackPhotoOwner.self] }
        set { self[StackPhotoOwner.self] = newValue }
    }
}
let stackPreviewCache = DocumentStackPreviewCache()

private struct StackPreviewReader<Content: View>: View {
    let doc: RoweDocument
    let style: DocumentStackPreviewCache.Style
    private let content: (DocumentStackPreviewCache.Preview) -> Content
    @Environment(\.displayScale) private var scale
    @Environment(\.stackPhotoOwner) private var owner
    @State private var loaded: (DocumentStackPreviewCache.Key, DocumentStackPreviewCache.Preview)?

    init(doc: RoweDocument, style: DocumentStackPreviewCache.Style,
         @ViewBuilder content: @escaping (DocumentStackPreviewCache.Preview) -> Content) {
        self.doc = doc
        self.style = style
        self.content = content
    }

    var body: some View {
        let key = DocumentStackPreviewCache.Key(document: doc, owner: owner, style: style, displayScale: scale)
        let snapshot = !doc.isLocked && loaded?.0 == key ? loaded?.1 : nil
        let warm = snapshot ?? stackPreviewCache.cached(key)
        content(warm ?? .empty)
            .task(id: key) {
                guard !doc.isLocked else { loaded = nil; return }
                if let warm {
                    loaded = (key, warm)
                } else if let preview = await stackPreviewCache.preview(doc, key: key), !Task.isCancelled {
                    loaded = (key, preview)
                }
            }
    }
}

/// Coordinates the horizontal accordion bloom when returning from a pinched document
/// or switching between Crazy Home Doc Stack <-> Home Sections Overview.
@MainActor
final class CrazyStackTransitionCoordinator {
    static let shared = CrazyStackTransitionCoordinator()
    private var pendingBloom: Bool = false

    func requestBloomOnAppear() {
        pendingBloom = true
    }

    func consumeBloomOnAppear() -> Bool {
        guard pendingBloom else { return false }
        pendingBloom = false
        return true
    }
}

/// Shared pure-math physics constants matching the spatial accordion reference animation.
enum CrazyAccordionPinchPhysics {
    /// Converts raw magnification (< 1.0 for pinch-in, > 1.0 for pinch-out) into a smooth 0...1 progress
    /// with a tiny dead zone (no jump at 0.97 / 1.02) and gentle glass tension easing.
    static func pinchInProgress(for magnification: CGFloat) -> CGFloat {
        let delta = max(0, (1.0 - magnification) - 0.008)
        let norm = min(delta / 0.42, 1.0)
        return 1.0 - pow(1.0 - norm, 1.25)
    }

    static func pinchOutProgress(for magnification: CGFloat) -> CGFloat {
        let delta = max(0, (magnification - 1.0) - 0.008)
        let norm = min(delta / 0.42, 1.0)
        return 1.0 - pow(1.0 - norm, 1.25)
    }

    /// Maximum horizontal curtain inset when the stack is squeezed into its narrow center column.
    static let maxNarrowInset: CGFloat = 76
    static let bloomSpring: Animation = .spring(response: 0.38, dampingFraction: 0.82)
    static let settleSpring: Animation = .spring(response: 0.34, dampingFraction: 0.84)
}

/// Pure GPU horizontal curtain-clip shape that narrows cards symmetrically without squishing typography or photos.
struct CrazyAccordionClipShape: InsettableShape {
    var horizontalInset: CGFloat
    var cornerRadius: CGFloat
    var insetAmount: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(horizontalInset, cornerRadius) }
        set {
            horizontalInset = newValue.first
            cornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let clampedX = min(max(0, horizontalInset), max(0, rect.width * 0.42))
        let clampedRect = rect.insetBy(dx: clampedX + insetAmount, dy: insetAmount)
        let r = max(0, min(cornerRadius - insetAmount, min(clampedRect.width, clampedRect.height) / 2))
        return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: clampedRect)
    }

    func inset(by amount: CGFloat) -> CrazyAccordionClipShape {
        var copy = self
        copy.insetAmount += amount
        return copy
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
    @Environment(\.documentCardLink) private var cardLink
    @State private var cardScope = UUID()
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let docs: [RoweDocument]
    let isTrashMode: Bool
    let isSelecting: Bool
    @Binding var selectedIds: Set<String>
    var onOpenDoc: (String) -> Void
    var onRenameDoc: (RoweDocument) -> Void
    var onRequestPermanentDelete: (RoweDocument) -> Void
    var onCustomizeClass: ((RoweDocument) -> Void)? = nil
    var onToggleLock: ((RoweDocument) -> Void)? = nil
    var onPinchInProgress: ((CGFloat) -> Void)? = nil
    var onPinchInEnded: ((Bool) -> Void)? = nil

    @State private var focusedDocId: String? = nil
    @State private var pinchingDocId: String? = nil
    @State private var pinchProgress: CGFloat = 0
    @State private var dynamicIslandSplit: (documentID: String, progress: CGFloat, tintHex: String)? = nil
    @State private var lastFocusHapticId: String? = nil
    @State private var isPinchingToOverview: Bool = false
    @State private var pinchToOverviewLastProgress: CGFloat = 0
    @State private var didTriggerOverviewHaptic: Bool = false
    @State private var accordionSpread: CGFloat = 1.0
    @GestureState private var isOverviewPinchGestureActive: Bool = false

    private var isDark: Bool { colorScheme == .dark }
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var activeZoomDocId: String? {
        pinchingDocId
    }

    private var activeZoomProgress: CGFloat {
        return pinchProgress
    }

    var body: some View {
        let positions = DocumentStackPositions(docs, focused: focusedDocId, zoomed: activeZoomDocId,
                                               defaultIndex: docs.count >= 3 ? 1 : 0, id: { $0.id })
        GeometryReader { outerGeo in
            let viewportHeight = max(1, outerGeo.size.height)
            let topSafe = outerGeo.safeAreaInsets.top

            ZStack(alignment: .top) {
                // Moody spatial backdrop with subtle focal aura
                spatialBackdrop(focalDoc: positions.focus.map { docs[$0] })

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 6) {
                            ForEach(DocumentStackRows(docs), id: \.element.id) { index, doc in
                                let tier = cardTier(for: doc, at: index, focalIndex: positions.focus)
                                let isZoomTarget = activeZoomDocId == doc.id
                                let zoomOffsetSign = CGFloat(positions.zoomDirection(at: index))

                                crazyCardRow(
                                    doc: doc,
                                    index: index,
                                    focalIndex: positions.focus ?? 0,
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
                        title: docs.first(where: { $0.id == split.documentID }).map { store.cardPresentation(for: $0).displayTitle } ?? "Locked Document",
                        progress: split.progress,
                        tintHex: split.tintHex
                    )
                    .padding(.top, max(4, topSafe - 42))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
        }
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.015)
                .updating($isOverviewPinchGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard onPinchInProgress != nil, !isSelecting, pinchingDocId == nil else { return }
                    let mag = value.magnification
                    guard mag < 0.992 else {
                        if isPinchingToOverview {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                pinchToOverviewLastProgress = 0
                                onPinchInProgress?(0)
                            }
                        }
                        return
                    }
                    let p = CrazyAccordionPinchPhysics.pinchInProgress(for: mag)
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        isPinchingToOverview = true
                        pinchToOverviewLastProgress = p
                        onPinchInProgress?(p)
                    }
                    if p >= 0.44 && !didTriggerOverviewHaptic {
                        didTriggerOverviewHaptic = true
                        IOSHaptics.shared.snap()
                    }
                }
                .onEnded { value in
                    guard isPinchingToOverview else { return }
                    let shouldZoomOut = value.magnification <= 0.80 || pinchToOverviewLastProgress >= 0.42
                    isPinchingToOverview = false
                    pinchToOverviewLastProgress = 0
                    didTriggerOverviewHaptic = false
                    onPinchInEnded?(shouldZoomOut)
                }
        )
        .onChange(of: isOverviewPinchGestureActive) { wasActive, nowActive in
            guard wasActive && !nowActive else { return }
            DispatchQueue.main.async {
                if isPinchingToOverview {
                    let shouldZoomOut = pinchToOverviewLastProgress >= 0.42
                    isPinchingToOverview = false
                    pinchToOverviewLastProgress = 0
                    didTriggerOverviewHaptic = false
                    onPinchInEnded?(shouldZoomOut)
                }
            }
        }
        .onDisappear {
            pinchingDocId = nil
            pinchProgress = 0
            lastFocusHapticId = nil
        }
        .onAppear {
            if focusedDocId == nil {
                focusedDocId = docs.count >= 3 ? docs[1].id : docs.first?.id
            }
            if !reduceMotion && CrazyStackTransitionCoordinator.shared.consumeBloomOnAppear() {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    accordionSpread = 0.0
                }
                withAnimation(CrazyAccordionPinchPhysics.bloomSpring) {
                    accordionSpread = 1.0
                }
            } else {
                accordionSpread = 1.0
            }
        }
        // A reordered or deleted focal document is already resolved by the
        // shared pass; don't copy all IDs for each scroll/gesture update.
        .onChange(of: positions.focus.map { docs[$0].id }) { _, effectiveID in
            if let current = focusedDocId, current != effectiveID {
                focusedDocId = effectiveID
            }
        }
    }

    private func spatialBackdrop(focalDoc: RoweDocument?) -> some View {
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
            .animation(.easeInOut(duration: 0.45), value: focalDoc?.id)
        }
    }

    private func cardTier(for doc: RoweDocument, at index: Int, focalIndex: Int?) -> CrazyCardTier {
        if index == focalIndex {
            return .hero
        }
        if let focalIdx = focalIndex {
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
        focalIndex: Int,
        tier: CrazyCardTier,
        viewportHeight: CGFloat,
        topSafe: CGFloat,
        isZoomTarget: Bool,
        zoomDirection: CGFloat,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let edgeMotionReduced = reduceMotion
        let zoom = activeZoomProgress
        let isOtherDuringZoom = activeZoomDocId != nil && !isZoomTarget
        let cardHeight = baseHeight(for: tier)
        let cardRadius: CGFloat = tier == .pill ? 26 : 30
        let auraHex = ambientHex(for: doc)
        let isSelected = selectedIds.contains(doc.id)
        let spreadInset = (1.0 - min(1.0, max(0.0, accordionSpread))) * CrazyAccordionPinchPhysics.maxNarrowInset
        let otherInset = isOtherDuringZoom ? zoom * 56.0 : 0
        let totalInset = min(110, spreadInset + otherInset)
        let gapCompress = max(0.0, 1.0 - accordionSpread)
        let bloomOffsetY = CGFloat(index - focalIndex) * (-5.0 * gapCompress)
        let activeShape = CrazyAccordionClipShape(
            horizontalInset: isZoomTarget ? 0 : totalInset,
            cornerRadius: isZoomTarget ? max(22, cardRadius - zoom * 8) : cardRadius
        )

        CrazyStackCardContent(
            doc: doc,
            tier: tier,
            auraHex: auraHex,
            zoomProgress: isZoomTarget ? zoom : 0,
            isSelected: isSelected,
            isSelecting: isSelecting,
            accentColor: resolvedAccent,
            isDark: isDark
        )
        .equatable()
        .environment(\.stackPhotoOwner, [store.serverURL, store.authSession?.serverURL, store.authSession?.user.id])
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        .clipShape(activeShape)
        .overlay(
            activeShape
                .strokeBorder(
                    isSelected
                        ? AnyShapeStyle(resolvedAccent.opacity(0.85))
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
        // Pure GPU compositor transforms (zero LazyVStack relayout, zero live Gaussian blur):
        .scaleEffect(reduceMotion ? 1 : (isZoomTarget ? 1 + zoom * 0.055 : 1))
        .offset(y: bloomOffsetY + (isOtherDuringZoom ? zoomDirection * zoom * 68 : 0))
        .opacity(isOtherDuringZoom ? max(0.16, 1.0 - zoom * 0.78) : 1.0)
        .zIndex(isZoomTarget ? 100 : Double(50 - min(index, 49)))
        .visualEffect { content, proxy in
            let frame = proxy.frame(in: .named("crazyDocsScroll"))
            // Subtle top-edge compression as cards approach the Dynamic Island
            let topEdgeRatio = min(max((46 - frame.minY) / 76, 0), 1)
            let topScaleX = 1.0 - topEdgeRatio * 0.09

            let topOpacity = 1.0 - topEdgeRatio * 0.55

            // Subtle bottom-edge softening
            let bottomDist = frame.maxY - viewportHeight
            let bottomRatio = min(max(bottomDist / 160, 0), 1)
            let bottomScaleX = 1.0 - bottomRatio * 0.04

            return content
                .scaleEffect(edgeMotionReduced ? 1 : topScaleX * bottomScaleX, anchor: .top)
                .opacity(topOpacity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named("crazyDocsScroll")).minY
        } action: { minY in
            guard activeZoomDocId == nil, !isPinchingToOverview, accordionSpread >= 0.99 else { return }
            if minY < 14 && minY > -54 {
                let p = min(max((14 - minY) / 42, 0), 1)
                if let current = dynamicIslandSplit, current.documentID == doc.id, abs(current.progress - p) < 0.06 {
                    return
                }
                dynamicIslandSplit = (doc.id, p, auraHex)
            } else if dynamicIslandSplit?.documentID == doc.id && (minY >= 14 || minY <= -54) {
                dynamicIslandSplit = nil
            }
        }
        .modifier(IOSDocumentCardSource(id: doc.id, scope: cardScope))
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
            MagnifyGesture(minimumScaleDelta: 0.012)
                .onChanged { value in
                    guard !isSelecting, !isPinchingToOverview else { return }
                    let mag = value.magnification
                    guard mag > 1.008 else { return }
                    let progress = CrazyAccordionPinchPhysics.pinchOutProgress(for: mag)
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        if pinchingDocId != doc.id {
                            pinchingDocId = doc.id
                            focusedDocId = doc.id
                            IOSHaptics.shared.tap()
                        }
                        pinchProgress = progress
                    }
                    if progress >= 0.56 && lastFocusHapticId != doc.id {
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
                        withAnimation(CrazyAccordionPinchPhysics.settleSpring) {
                            pinchingDocId = nil
                            pinchProgress = 0
                        }
                    }
                }
        )
        .contextMenu {
            if store.offlineLockStatus(for: doc.id) != nil {
            Button(roweTitle: Text("Open"), symbol: "doc") { onOpenDoc(doc.id) }
            Button(roweTitle: Text(store.unlockedDocumentIds.contains(doc.id) ? "Re-lock" : "Unlock"), symbol: "lock") { store.requestToggleLock(for: doc.id) }
            RoweOfflineLockMenuItem(store: store, id: doc.id)
        } else if isTrashMode {
                Button(roweTitle: Text("Restore Document"), symbol: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    store.restoreDocument(docId: doc.id)
                }
                Button(roweTitle: Text("Delete Forever"), symbol: "trash", role: .destructive) {
                    onRequestPermanentDelete(doc)
                }
            } else if doc.isClassDocument {
                Button(roweTitle: Text("Open Class"), symbol: "arrow.right.circle") {
                    onOpenDoc(doc.id)
                }
                if let onCustomizeClass {
                    Button(roweTitle: Text("Customize Card…"), symbol: "paintbrush") {
                        onCustomizeClass(doc)
                    }
                }
                Button(roweTitle: Text("Rename…"), symbol: "pencil") {
                    onRenameDoc(doc)
                }
                Button(roweTitle: Text(doc.isStarred ? "Unstar" : "Star"), symbol: doc.isStarred ? "star.slash" : "star") {
                    store.toggleStarDocument(docId: doc.id)
                }
                if let onToggleLock {
                    Button(roweTitle: Text(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN"), symbol: doc.isLocked ? "lock.open" : "lock") {
                        onToggleLock(doc)
                    }
                }
                Divider()
                Button(roweTitle: Text("Move to Trash"), symbol: "trash", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    store.moveDocumentToTrash(docId: doc.id)
                }
            } else {
                RoweOfflineLockMenuItem(store: store, id: doc.id)
                Button(roweTitle: Text("Open"), symbol: "doc.text") {
                    onOpenDoc(doc.id)
                }
                Button(roweTitle: Text(doc.isStarred ? "Unstar" : "Star"), symbol: doc.isStarred ? "star.slash" : "star") {
                    store.toggleStarDocument(docId: doc.id)
                }
                Button(roweTitle: Text("Rename…"), symbol: "pencil") {
                    onRenameDoc(doc)
                }
                Button(roweTitle: Text("Duplicate"), symbol: "plus.square.on.square") {
                    store.duplicateDocument(docId: doc.id)
                }
                Divider()
                Button(roweTitle: Text("Move to Trash"), symbol: "trash", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    store.moveDocumentToTrash(docId: doc.id)
                }
            }
        }
        .animation(.spring(response: 0.40, dampingFraction: 0.84), value: focusedDocId)
    }

    private func launchDocumentWithAccordionZoom(_ doc: RoweDocument) {
        guard !isTrashMode else { pinchingDocId = nil; pinchProgress = 0; return }
        IOSHaptics.shared.snap()
        // Keep a live pinch pose until UIKit has captured its real source.
        if let cardLink {
            cardLink.open(doc.id, scope: cardScope, eligible: !doc.isLocked) { onOpenDoc(doc.id) }
        } else { onOpenDoc(doc.id) }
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
        let swatch = doc.style.resolved(forDarkAppearance: isDark)
        if let firstBackdrop = swatch.backdropColorsHex.first, !firstBackdrop.isEmpty {
            return firstBackdrop
        }
        if let docColor = swatch.documentColorHex,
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

private struct CrazyStackCardContent: View, Equatable {
    let doc: RoweDocument
    let tier: CrazyCardTier
    let auraHex: String
    let zoomProgress: CGFloat
    let isSelected: Bool
    let isSelecting: Bool
    let accentColor: Color
    let isDark: Bool

    nonisolated static func == (lhs: CrazyStackCardContent, rhs: CrazyStackCardContent) -> Bool {
        lhs.doc.id == rhs.doc.id
            && lhs.doc.updatedAt == rhs.doc.updatedAt
            && lhs.doc.blocks.count == rhs.doc.blocks.count
            && lhs.doc.title == rhs.doc.title
            && lhs.doc.isStarred == rhs.doc.isStarred
            && lhs.doc.isLocked == rhs.doc.isLocked
            && lhs.tier == rhs.tier
            && lhs.auraHex == rhs.auraHex
            && lhs.zoomProgress == rhs.zoomProgress
            && lhs.isSelected == rhs.isSelected
            && lhs.isSelecting == rhs.isSelecting
            && lhs.isDark == rhs.isDark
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
                StackPreviewReader(doc: doc, style: .medium) { mediumLayout(preview: $0) }
            case .hero:
                StackPreviewReader(doc: doc, style: .hero) { heroLayout(preview: $0) }
            }

            if isSelecting {
                VStack {
                    HStack {
                        Spacer()
                        RoweIcon(isSelected ? "checkmark.circle.fill" : "circle", size: 20)
                            .foregroundStyle(isSelected ? accentColor : .secondary)
                            .padding(14)
                    }
                    Spacer()
                }
            }
        }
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

    private var classCourseCode: String? {
        guard doc.isClassDocument else { return nil }
        let code = doc.classCardStyle?.courseCode.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return code.isEmpty ? nil : code
    }

    private var classSubtitle: String? {
        guard doc.isClassDocument else { return nil }
        let sub = doc.classCardStyle?.subtitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return sub.isEmpty ? nil : sub
    }

    private var pillLayout: some View {
        HStack(spacing: 8) {
            if doc.isLocked {
                RoweIcon("lock.fill", size: 12.5)
                    .foregroundStyle(.secondary)
            }
            if let code = classCourseCode {
                Text(code)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(auraColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(auraColor.opacity(isDark ? 0.16 : 0.12)))
            }
            Text(doc.displayTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.84) : .primary)
                .lineLimit(1)
            if doc.isStarred {
                RoweIcon("star.fill", size: 11)
                    .foregroundStyle(auraColor)
            }
        }
        .padding(.horizontal, 22)
    }

    private func mediumLayout(preview: DocumentStackPreviewCache.Preview) -> some View {
        VStack(spacing: 8) {
            VStack(spacing: 4) {
                if let code = classCourseCode {
                    Text(code)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(auraColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(auraColor.opacity(isDark ? 0.18 : 0.12)))
                }
                Text(doc.displayTitle)
                    .font(.system(size: 17.5, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.92) : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            Spacer(minLength: 4)

            if doc.isLocked {
                miniLockedPill
                    .padding(.bottom, -6)
            } else if let image = preview.images.first {
                Image(decorative: image, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 174, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                    .offset(y: 12)
            } else {
                miniPaperSheet(
                    heading: preview.texts.first ?? doc.displayTitle,
                    body: preview.texts.dropFirst().prefix(2).joined(separator: "\n"),
                    footer: doc.updatedAt.formatted(.dateTime.month(.abbreviated).day()),
                    width: 178,
                    height: 90
                )
                .offset(y: 12)
            }
        }
    }

    private func heroLayout(preview: DocumentStackPreviewCache.Preview) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 4) {
                if let code = classCourseCode {
                    Text(code)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(auraColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(auraColor.opacity(isDark ? 0.20 : 0.13)))
                }
                Text(doc.displayTitle)
                    .font(.system(size: 20.5, weight: .bold))
                    .foregroundStyle(isDark ? Color.white : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 26)
                if let subtitle = classSubtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isDark ? Color.white.opacity(0.58) : .secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 28)
                }
            }
            .padding(.top, 18)

            Spacer(minLength: 4)

            if doc.isLocked {
                miniLockedPill
                    .padding(.bottom, 12)
            } else {
                fannedCollagePreview(preview)
                    .scaleEffect(1.0 + zoomProgress * 0.14)
                    .offset(y: 14 - zoomProgress * 18)
            }
        }
    }

    /// Overlapping fanned miniature paper/photo cards rising from the bottom half of the hero card.
    private func fannedCollagePreview(_ preview: DocumentStackPreviewCache.Preview) -> some View {
        let images = preview.images
        let texts = preview.texts
        let spread = 1.0 + zoomProgress * 0.25

        return ZStack {
            // Left tilted mini-card (quote / snippet)
            miniPaperSheet(
                heading: texts.first ?? "Notes",
                body: texts.count > 1 ? texts[1] : preview.snippet,
                footer: "\(preview.activeCount) blocks",
                width: 132,
                height: 112
            )
            .rotationEffect(.degrees(-7.5 * (1.0 - zoomProgress * 0.55)))
            .offset(x: -64 * spread, y: 12)

            // Right tilted mini-card (embedded photo if present, otherwise date overview card)
            if let img = images.first {
                Image(decorative: img, scale: 1, orientation: .up)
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
                Image(decorative: images[1], scale: 1, orientation: .up)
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
            RoweIcon("lock.fill", size: 12)
            Text("PIN Locked")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(isDark ? Color.white.opacity(0.75) : .secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.primary.opacity(0.10)))
    }
}

// MARK: - Level 0: Crazy Home Sections Spatial Accordion Stack (Pinch-In Overview)

enum CrazyHomeSectionItem: Identifiable, Equatable {
    case allDocs
    case folder(Folder)
    case connections
    case shared
    case trash

    var id: String {
        switch self {
        case .allDocs: return "section-all-docs"
        case .folder(let f): return "section-folder-\(f.id)"
        case .connections: return "section-connections"
        case .shared: return "section-shared"
        case .trash: return "section-trash"
        }
    }

    var title: String {
        switch self {
        case .allDocs: return "All Docs"
        case .folder(let f): return f.name
        case .connections: return "Connections"
        case .shared: return "Shared with Me"
        case .trash: return "Recently Deleted"
        }
    }

    var icon: String {
        switch self {
        case .allDocs: return "doc.text.fill"
        case .folder: return "folder.fill"
        case .connections: return "cloud.fill"
        case .shared: return "person.2.wave.2.fill"
        case .trash: return "trash.fill"
        }
    }

    var isInPlaceDocScope: Bool {
        switch self {
        case .allDocs, .folder, .trash: return true
        case .connections, .shared: return false
        }
    }
}

/// Level 0 spatial smoked-glass overview reached by pinching-in on the Crazy Home Doc Stack:
/// Displays All Docs, each Folder (with fanned previews of its docs), Connections (MCP),
/// Shared with Me, and Recently Deleted as interactive smoked-glass accordion cards.
/// Pinching out or tapping any card smoothly zooms right into that scope or destination!
struct IOSCrazyHomeSectionsStackView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let allDocs: [RoweDocument]
    let trashedDocs: [RoweDocument]
    let folders: [Folder]
    let initialFocusedSectionId: String?
    var onPinchOutProgress: ((CrazyHomeSectionItem, CGFloat) -> Void)? = nil
    var onSelectSection: (CrazyHomeSectionItem) -> Void
    var onNewDocInFolder: (Folder) -> Void
    var onRenameFolder: (Folder) -> Void
    var onDeleteFolder: (Folder) -> Void

    @State private var focusedSectionId: String? = nil
    @State private var pinchingSectionId: String? = nil
    @State private var pinchProgress: CGFloat = 0
    @State private var dynamicIslandSplit: (title: String, progress: CGFloat, tintHex: String)? = nil
    @State private var lastFocusHapticId: String? = nil
    @State private var accordionSpread: CGFloat = 1.0
    @GestureState private var isPinchGestureActive: Bool = false

    private var isDark: Bool { colorScheme == .dark }
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var sections: [CrazyHomeSectionItem] {
        var list: [CrazyHomeSectionItem] = [.allDocs]
        for folder in folders {
            list.append(.folder(folder))
        }
        list.append(.connections)
        list.append(.shared)
        list.append(.trash)
        return list
    }

    private var activeZoomId: String? {
        pinchingSectionId
    }

    private var activeZoomProgress: CGFloat {
        return pinchProgress
    }

    var body: some View {
        let items = sections
        let positions = DocumentStackPositions(items, focused: focusedSectionId, secondary: initialFocusedSectionId,
                                               zoomed: activeZoomId, defaultIndex: 0, id: { $0.id })
        // Pre-group folder documents in a single O(N) pass instead of scanning `allDocs` twice per folder card.
        let docsByFolder: [String: [RoweDocument]] = Dictionary(grouping: allDocs.filter { $0.folderId != nil }, by: { $0.folderId! })
        GeometryReader { outerGeo in
            let viewportHeight = max(1, outerGeo.size.height)
            let topSafe = outerGeo.safeAreaInsets.top

            ZStack(alignment: .top) {
                overviewBackdrop(focalItem: positions.focus.map { items[$0] } ?? .allDocs)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 6) {
                            ForEach(DocumentStackRows(items), id: \.element.id) { index, item in
                                let tier = sectionTier(at: index, focalIndex: positions.focus)
                                let isZoomTarget = activeZoomId == item.id
                                let zoomDir = CGFloat(positions.zoomDirection(at: index))

                                sectionCardRow(
                                    item: item,
                                    index: index,
                                    focalIndex: positions.focus ?? 0,
                                    tier: tier,
                                    viewportHeight: viewportHeight,
                                    isZoomTarget: isZoomTarget,
                                    zoomDirection: zoomDir,
                                    docsByFolder: docsByFolder,
                                    scrollProxy: proxy
                                )
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 130)
                    }
                    .coordinateSpace(name: "crazySectionsScroll")
                }

                if let split = dynamicIslandSplit, split.progress > 0.04, activeZoomProgress < 0.25 {
                    dynamicIslandSplitOverlay(title: split.title, progress: split.progress)
                        .padding(.top, max(4, topSafe - 42))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .onAppear {
            focusedSectionId = initialFocusedSectionId ?? CrazyHomeSectionItem.allDocs.id
            if !reduceMotion && CrazyStackTransitionCoordinator.shared.consumeBloomOnAppear() {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    accordionSpread = 0.0
                }
                withAnimation(CrazyAccordionPinchPhysics.bloomSpring) {
                    accordionSpread = 1.0
                }
            } else {
                accordionSpread = 1.0
            }
        }
        .onChange(of: initialFocusedSectionId) { _, newId in
            if let newId { focusedSectionId = newId }
        }
        .onChange(of: isPinchGestureActive) { wasActive, nowActive in
            guard wasActive && !nowActive else { return }
            DispatchQueue.main.async {
                if let activeId = pinchingSectionId, true {
                    let shouldOpen = pinchProgress >= 0.42
                    lastFocusHapticId = nil
                    if shouldOpen, let item = sections.first(where: { $0.id == activeId }) {
                        launchSectionWithAccordionZoom(item)
                    } else {
                        if let item = sections.first(where: { $0.id == activeId }) {
                            onPinchOutProgress?(item, 0)
                        }
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            pinchingSectionId = nil
                            pinchProgress = 0
                        }
                    }
                }
            }
        }
    }

    private func overviewBackdrop(focalItem: CrazyHomeSectionItem) -> some View {
        let auraColor = Color(hex: ambientHex(for: focalItem))
        return ZStack {
            (isDark ? Color(white: 0.04) : Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    auraColor.opacity(isDark ? 0.18 : 0.13),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.45), value: focalItem.id)
        }
    }

    private func sectionTier(at index: Int, focalIndex: Int?) -> CrazyCardTier {
        if index == focalIndex { return .hero }
        if let focalIdx = focalIndex {
            let dist = abs(index - focalIdx)
            if dist == 1 { return .medium }
        }
        return .pill
    }

    private func baseHeight(for tier: CrazyCardTier) -> CGFloat {
        switch tier {
        case .hero: return 226
        case .medium: return 148
        case .pill: return 58
        }
    }

    private func docsForSection(_ item: CrazyHomeSectionItem, docsByFolder: [String: [RoweDocument]]) -> [RoweDocument] {
        switch item {
        case .allDocs:
            return allDocs
        case .folder(let folder):
            return docsByFolder[folder.id] ?? []
        case .trash:
            return trashedDocs
        case .connections, .shared:
            return []
        }
    }

    private func countForSection(_ item: CrazyHomeSectionItem, docsByFolder: [String: [RoweDocument]]) -> Int {
        switch item {
        case .allDocs: return allDocs.count
        case .folder(let folder): return docsByFolder[folder.id]?.count ?? 0
        case .connections: return store.connections.count
        case .shared: return store.sharedDocumentPreviews.count
        case .trash: return trashedDocs.count
        }
    }

    private func ambientHex(for item: CrazyHomeSectionItem) -> String {
        switch item {
        case .allDocs:
            return store.settings.accentColor.resolvedHex(isDark: isDark)
        case .connections:
            return "#7C93E6"
        case .shared:
            return "#7FBBA8"
        case .trash:
            return "#D48A92"
        case .folder(let folder):
            let palette = ["#D2B78A", "#D89EB2", "#8FAAC4", "#98B6A5", "#B3A3CF", "#C9A791"]
            var hash: UInt64 = 14695981039346656037
            for byte in folder.id.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }
            return palette[Int(hash % UInt64(palette.count))]
        }
    }

    @ViewBuilder
    private func sectionCardRow(
        item: CrazyHomeSectionItem,
        index: Int,
        focalIndex: Int,
        tier: CrazyCardTier,
        viewportHeight: CGFloat,
        isZoomTarget: Bool,
        zoomDirection: CGFloat,
        docsByFolder: [String: [RoweDocument]],
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let edgeMotionReduced = reduceMotion
        let zoom = activeZoomProgress
        let isOtherDuringZoom = activeZoomId != nil && !isZoomTarget
        let cardHeight = baseHeight(for: tier)
        let cardRadius: CGFloat = tier == .pill ? 26 : 30
        let auraHex = ambientHex(for: item)
        let previewDocs = Array(docsForSection(item, docsByFolder: docsByFolder).prefix(3))
        let count = countForSection(item, docsByFolder: docsByFolder)
        let spreadInset = (1.0 - min(1.0, max(0.0, accordionSpread))) * CrazyAccordionPinchPhysics.maxNarrowInset
        let otherInset = isOtherDuringZoom ? zoom * 56.0 : 0
        let totalInset = min(110, spreadInset + otherInset)
        let gapCompress = max(0.0, 1.0 - accordionSpread)
        let bloomOffsetY = CGFloat(index - focalIndex) * (-5.0 * gapCompress)
        let activeShape = CrazyAccordionClipShape(
            horizontalInset: isZoomTarget ? 0 : totalInset,
            cornerRadius: isZoomTarget ? max(22, cardRadius - zoom * 8) : cardRadius
        )

        CrazyHomeSectionCardContent(
            item: item,
            tier: tier,
            auraHex: auraHex,
            count: count,
            previewDocs: previewDocs,
            connections: store.connections,
            sharedDocs: store.sharedDocumentPreviews,
            zoomProgress: isZoomTarget ? zoom : 0,
            isDark: isDark
        )
        .environment(\.stackPhotoOwner, [store.serverURL, store.authSession?.serverURL, store.authSession?.user.id])
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        .clipShape(activeShape)
        .overlay(
            activeShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? (tier == .hero ? 0.22 : 0.13) : 0.65),
                            Color.white.opacity(isDark ? 0.04 : 0.18)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
        )
        .scaleEffect(reduceMotion ? 1 : (isZoomTarget ? 1 + zoom * 0.055 : 1))
        .offset(y: bloomOffsetY + (isOtherDuringZoom ? zoomDirection * zoom * 68 : 0))
        .opacity(isOtherDuringZoom ? max(0.16, 1.0 - zoom * 0.78) : 1.0)
        .zIndex(isZoomTarget ? 100 : Double(50 - min(index, 49)))
        .visualEffect { content, proxy in
            let frame = proxy.frame(in: .named("crazySectionsScroll"))
            let topEdgeRatio = min(max((46 - frame.minY) / 76, 0), 1)
            let topScaleX = 1.0 - topEdgeRatio * 0.09

            let topOpacity = 1.0 - topEdgeRatio * 0.55
            let bottomDist = frame.maxY - viewportHeight
            let bottomRatio = min(max(bottomDist / 160, 0), 1)
            let bottomScaleX = 1.0 - bottomRatio * 0.04
            return content
                .scaleEffect(edgeMotionReduced ? 1 : topScaleX * bottomScaleX, anchor: .top)
                .opacity(topOpacity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named("crazySectionsScroll")).minY
        } action: { minY in
            guard activeZoomId == nil, accordionSpread >= 0.99 else { return }
            if minY < 14 && minY > -54 {
                let p = min(max((14 - minY) / 42, 0), 1)
                if let current = dynamicIslandSplit, current.title == item.title, abs(current.progress - p) < 0.06 {
                    return
                }
                dynamicIslandSplit = (item.title, p, auraHex)
            } else if dynamicIslandSplit?.title == item.title && (minY >= 14 || minY <= -54) {
                dynamicIslandSplit = nil
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onTapGesture {
            if tier == .pill {
                IOSHaptics.shared.tap()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                    focusedSectionId = item.id
                    scrollProxy.scrollTo(item.id, anchor: .center)
                }
            } else {
                launchSectionWithAccordionZoom(item)
            }
        }
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.012)
                .updating($isPinchGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    let mag = value.magnification
                    guard mag > 1.008 else { return }
                    let progress = CrazyAccordionPinchPhysics.pinchOutProgress(for: mag)
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        if pinchingSectionId != item.id {
                            pinchingSectionId = item.id
                            focusedSectionId = item.id
                            IOSHaptics.shared.tap()
                        }
                        pinchProgress = progress
                        if item.isInPlaceDocScope {
                            onPinchOutProgress?(item, progress)
                        }
                    }
                    if progress >= 0.54 && lastFocusHapticId != item.id {
                        lastFocusHapticId = item.id
                        IOSHaptics.shared.snap()
                    }
                }
                .onEnded { value in
                    guard pinchingSectionId == item.id else { return }
                    let shouldOpen = value.magnification >= 1.20 || pinchProgress >= 0.42
                    lastFocusHapticId = nil
                    if shouldOpen {
                        launchSectionWithAccordionZoom(item)
                    } else {
                        if item.isInPlaceDocScope {
                            withAnimation(CrazyAccordionPinchPhysics.settleSpring) {
                                onPinchOutProgress?(item, 0)
                            }
                        }
                        withAnimation(CrazyAccordionPinchPhysics.settleSpring) {
                            pinchingSectionId = nil
                            pinchProgress = 0
                        }
                    }
                }
        )
        .contextMenu {
            if case .folder(let folder) = item {
                Button(roweTitle: Text("Open Folder"), symbol: "folder") {
                    launchSectionWithAccordionZoom(item)
                }
                Button(roweTitle: Text("New Document Here"), symbol: "doc.badge.plus") {
                    onNewDocInFolder(folder)
                }
                Button(roweTitle: Text("Rename Folder…"), symbol: "pencil") {
                    onRenameFolder(folder)
                }
                Divider()
                Button(roweTitle: Text("Delete Folder"), symbol: "trash", role: .destructive) {
                    onDeleteFolder(folder)
                }
            }
        }
        .animation(.spring(response: 0.40, dampingFraction: 0.84), value: focusedSectionId)
    }

    private func launchSectionWithAccordionZoom(_ item: CrazyHomeSectionItem) {
        IOSHaptics.shared.snap()
        pinchingSectionId = nil
        pinchProgress = 0
        onSelectSection(item)
    }

    private func dynamicIslandSplitOverlay(title: String, progress: CGFloat) -> some View {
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

            Spacer(minLength: 132)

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
}

private struct CrazyHomeSectionCardContent: View {
    let item: CrazyHomeSectionItem
    let tier: CrazyCardTier
    let auraHex: String
    let count: Int
    let previewDocs: [RoweDocument]
    let connections: [ConnectionItem]
    let sharedDocs: [SharedDocumentItem]
    let zoomProgress: CGFloat
    let isDark: Bool

    private var auraColor: Color { Color(hex: auraHex) }

    var body: some View {
        ZStack {
            cardBackground

            switch tier {
            case .pill:
                pillLayout
            case .medium:
                mediumLayout
            case .hero:
                heroLayout
            }
        }
    }

    private var cardBackground: some View {
        ZStack {
            if isDark {
                Color(white: tier == .hero ? 0.13 : (tier == .medium ? 0.105 : 0.095))
            } else {
                Color(uiColor: .secondarySystemGroupedBackground)
            }

            if tier != .pill {
                RadialGradient(
                    colors: [
                        auraColor.opacity((tier == .hero ? 0.34 : 0.19) + Double(zoomProgress) * 0.22),
                        auraColor.opacity(tier == .hero ? 0.10 : 0.03),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.36),
                    startRadius: 12,
                    endRadius: tier == .hero ? 220 : 150
                )
            } else {
                LinearGradient(
                    colors: [auraColor.opacity(isDark ? 0.08 : 0.05), Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
    }

    private var countBadge: some View {
        Text("\(count)")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(isDark ? Color.white.opacity(0.70) : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.primary.opacity(isDark ? 0.12 : 0.07)))
    }

    private var pillLayout: some View {
        HStack(spacing: 9) {
            RoweIcon(item.icon, size: 14, weight: .semibold)
                .foregroundStyle(auraColor)
            Text(item.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.86) : .primary)
                .lineLimit(1)
            countBadge
        }
        .padding(.horizontal, 20)
    }

    private var mediumLayout: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                RoweIcon(item.icon, size: 15, weight: .semibold)
                    .foregroundStyle(auraColor)
                Text(item.title)
                    .font(.system(size: 17.5, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.92) : .primary)
                    .lineLimit(1)
                countBadge
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)

            Spacer(minLength: 4)

            fannedPreviewCollage(compact: true)
                .padding(.bottom, -10)
        }
    }

    private var heroLayout: some View {
        VStack(spacing: 12) {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    RoweIcon(item.icon, size: 16, weight: .semibold)
                        .foregroundStyle(auraColor)
                    Text(item.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isDark ? Color.white.opacity(0.96) : .primary)
                        .lineLimit(1)
                    countBadge
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)

            Spacer(minLength: 4)

            fannedPreviewCollage(compact: false)
                .scaleEffect(1.0 + zoomProgress * 0.18)
                .padding(.bottom, -8)
        }
    }

    @ViewBuilder
    private func fannedPreviewCollage(compact: Bool) -> some View {
        switch item {
        case .allDocs, .folder, .trash:
            if previewDocs.isEmpty {
                emptySectionMiniCard(compact: compact)
            } else {
                ZStack {
                    if previewDocs.count >= 2 {
                        miniDocTile(previewDocs[1], width: compact ? 92 : 108, height: compact ? 80 : 102)
                            .rotationEffect(.degrees(-8.5 - Double(zoomProgress) * 4))
                            .offset(x: compact ? -66 : -84, y: 12)
                            .opacity(0.92)
                    }
                    if previewDocs.count >= 3 {
                        miniDocTile(previewDocs[2], width: compact ? 92 : 108, height: compact ? 80 : 102)
                            .rotationEffect(.degrees(8.5 + Double(zoomProgress) * 4))
                            .offset(x: compact ? 66 : 84, y: 14)
                            .opacity(0.92)
                    }
                    miniDocTile(previewDocs[0], width: compact ? 114 : 134, height: compact ? 88 : 114)
                        .rotationEffect(.degrees(previewDocs.count == 1 ? -1.5 : 1.0))
                        .offset(y: 4)
                }
                .frame(height: compact ? 88 : 126)
            }

        case .connections:
            if connections.isEmpty {
                emptySectionMiniCard(compact: compact)
            } else {
                let top = Array(connections.prefix(3))
                ZStack {
                    if top.count >= 2 {
                        miniConnectionTile(top[1], compact: compact)
                            .rotationEffect(.degrees(-8))
                            .offset(x: compact ? -66 : -84, y: 12)
                            .opacity(0.90)
                    }
                    if top.count >= 3 {
                        miniConnectionTile(top[2], compact: compact)
                            .rotationEffect(.degrees(8))
                            .offset(x: compact ? 66 : 84, y: 14)
                            .opacity(0.90)
                    }
                    miniConnectionTile(top[0], compact: compact)
                        .offset(y: 4)
                }
                .frame(height: compact ? 88 : 126)
            }

        case .shared:
            if sharedDocs.isEmpty {
                emptySectionMiniCard(compact: compact)
            } else {
                let top = Array(sharedDocs.prefix(3))
                ZStack {
                    if top.count >= 2 {
                        miniSharedTile(top[1], compact: compact)
                            .rotationEffect(.degrees(-8))
                            .offset(x: compact ? -66 : -84, y: 12)
                            .opacity(0.90)
                    }
                    if top.count >= 3 {
                        miniSharedTile(top[2], compact: compact)
                            .rotationEffect(.degrees(8))
                            .offset(x: compact ? 66 : 84, y: 14)
                            .opacity(0.90)
                    }
                    miniSharedTile(top[0], compact: compact)
                        .offset(y: 4)
                }
                .frame(height: compact ? 88 : 126)
            }
        }
    }

    @ViewBuilder
    private func miniDocTile(_ doc: RoweDocument, width: CGFloat, height: CGFloat) -> some View {
        StackPreviewReader(doc: doc, style: .sectionTile) { preview in
            miniDocTile(doc, width: width, height: height, preview: preview)
        }
    }

    @ViewBuilder
    private func miniDocTile(_ doc: RoweDocument, width: CGFloat, height: CGFloat,
                             preview: DocumentStackPreviewCache.Preview) -> some View {
        if !doc.isLocked, let photo = preview.images.first {
            ZStack(alignment: .bottomLeading) {
                Image(decorative: photo, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                Text(doc.displayTitle)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(8)
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if doc.isLocked {
                        RoweIcon("lock.fill", size: 8.5)
                            .foregroundStyle(Color(white: 0.45))
                    }
                    Text(doc.displayTitle)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color(white: 0.12))
                        .lineLimit(2)
                }
                if !doc.isLocked && !preview.snippet.isEmpty {
                    Text(preview.snippet)
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color(white: 0.42))
                        .lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(white: 0.96))
            )
            .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
        }
    }

    private func miniConnectionTile(_ conn: ConnectionItem, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(conn.isSyncedWithServer ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text("MCP")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.44))
            }
            Text(conn.name.isEmpty ? "Connection" : conn.name)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(Color(white: 0.12))
                .lineLimit(2)
            Spacer(minLength: 0)
            RoweIcon("bolt.horizontal.fill", size: 11)
                .foregroundStyle(auraColor)
        }
        .padding(11)
        .frame(width: compact ? 106 : 126, height: compact ? 84 : 108, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.96))
        )
        .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
    }

    private func miniSharedTile(_ shared: SharedDocumentItem, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: shared.sharedByColorHex))
                    .frame(width: 16, height: 16)
                    .overlay(
                        Text(shared.sharedByInitial)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text(shared.sharedByName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color(white: 0.44))
                    .lineLimit(1)
            }
            Text(shared.title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color(white: 0.12))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: compact ? 106 : 126, height: compact ? 84 : 108, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.96))
        )
        .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
    }

    private func emptySectionMiniCard(compact: Bool) -> some View {
        VStack(spacing: 6) {
            RoweIcon(item.icon, size: 15)
                .font(.system(size: compact ? 20 : 24, weight: .medium))
                .foregroundStyle(auraColor)
            Text(count == 0 ? "Empty" : "\(count) items")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(white: 0.42))
        }
        .frame(width: compact ? 106 : 128, height: compact ? 80 : 104)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.96))
        )
        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
    }
}
