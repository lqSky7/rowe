import SwiftUI
import UserNotifications
import RoweCore
#if os(macOS)
import AppKit
#elseif os(iOS)
import DistortionWavesKit
import FamilyControls
#endif

/// Smoothed Rowe ribbon mark rendered as a SwiftUI Shape — ideal for GlassGlow Metal shader surfaces.
public struct RoweRibbonMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 1000.0, rect.height / 750.0)
        let dx = rect.midX - 500.0 * scale
        let dy = rect.midY - 375.0 * scale
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var p = Path()
        p.move(to: pt(18, 292))
        p.addCurve(to: pt(62, 278), control1: pt(34, 282), control2: pt(48, 278))
        p.addCurve(to: pt(198, 382), control1: pt(114, 278), control2: pt(134, 382))
        p.addCurve(to: pt(446, 300), control1: pt(268, 382), control2: pt(356, 336))
        p.addCurve(to: pt(690, 232), control1: pt(536, 264), control2: pt(628, 232))
        p.addCurve(to: pt(780, 318), control1: pt(744, 232), control2: pt(780, 268))
        p.addCurve(to: pt(650, 460), control1: pt(780, 376), control2: pt(728, 424))
        p.addCurve(to: pt(286, 558), control1: pt(534, 514), control2: pt(392, 558))
        p.addCurve(to: pt(236, 510), control1: pt(252, 558), control2: pt(236, 538))
        p.addCurve(to: pt(478, 408), control1: pt(236, 456), control2: pt(354, 408))
        p.addCurve(to: pt(882, 490), control1: pt(628, 408), control2: pt(764, 490))
        p.addCurve(to: pt(984, 458), control1: pt(928, 490), control2: pt(960, 472))

        p.move(to: pt(400, 180))
        p.addCurve(to: pt(600, 342), control1: pt(454, 184), control2: pt(594, 246))
        p.addCurve(to: pt(484, 445), control1: pt(605, 402), control2: pt(548, 442))
        p.addCurve(to: pt(296, 276), control1: pt(414, 448), control2: pt(302, 374))
        p.addCurve(to: pt(400, 180), control1: pt(291, 212), control2: pt(344, 176))
        p.closeSubpath()
        return p
    }
}

private struct OnboardingSlide {
    let title: String
    let subtitle: String
    let scene: RoweIsometricKind
    var previews: [String] = []
}

public struct RoweOnboardingView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Bindable var store: WorkspaceStore
    var onSignInRequested: () -> Void
    var onFinish: () -> Void

    private enum OnboardingField: Hashable {
        case displayName, email, password
    }

    @State private var step: Int = 0
    @State private var isMovingForward: Bool = true
    @State private var appeared = false
    @State private var isRegisterMode = false
    @State private var displayName: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var notificationsGranted = false
    @State private var screenTimeGranted = false
    @State private var craftImportBusy = false
    @State private var craftImportDone = false
    @State private var importVisit = UUID()
    #if os(iOS)
    @State private var completionCtaFrame: CGRect = .zero
    @State private var showCompletionWave = false
    @State private var completionWaveRevealed = false
    @State private var didCompleteFinish = false
    @State private var wavePressure = DistortionWavePressure()
    #endif
    @FocusState private var focusedField: OnboardingField?
    @Namespace private var modePillNS

    public static let monochromePalette = GlassGlowPalette(
        Color(white: 0.96),
        Color(white: 0.56),
        Color(white: 0.22)
    )
    public static let paleGreyPeachPalette = GlassGlowPalette(
        Color(red: 0.95, green: 0.84, blue: 0.78),
        Color(red: 0.85, green: 0.82, blue: 0.81),
        Color(red: 0.97, green: 0.89, blue: 0.84)
    )
    public static let paleGreySkyBluePalette = GlassGlowPalette(
        Color(red: 0.76, green: 0.86, blue: 0.96),
        Color(red: 0.82, green: 0.85, blue: 0.89),
        Color(red: 0.70, green: 0.82, blue: 0.94)
    )
    public static let paleSageMistPalette = GlassGlowPalette(
        Color(red: 0.82, green: 0.90, blue: 0.86),
        Color(red: 0.85, green: 0.85, blue: 0.90),
        Color(red: 0.88, green: 0.91, blue: 0.94)
    )

    #if os(macOS)
    private let slides: [OnboardingSlide] = [
        .init(title: "Welcome to Rowe", subtitle: "One space for notes, tasks and ideas.", scene: .welcome, previews: ["onboarding_welcome"]),
        .init(title: "Build a page", subtitle: "Mix text, cards and nested pages.", scene: .documents,
              previews: ["onboarding_documents"]),
        .init(title: "Keep notes private", subtitle: "Lock a note with your PIN.", scene: .vaultLock,
              previews: ["onboarding_vault"]),
        .init(title: "Optional access", subtitle: "Choose what Rowe can use.", scene: .focusPatterns),
        .init(title: "Import from Craft", subtitle: "Bring your pages and tasks into Rowe.", scene: .craftMacImport),
        .init(title: "Try three shortcuts", subtitle: "", scene: .globalSearch),
        .init(title: "Sync your space", subtitle: "Pick up where you left off on any device.", scene: .syncOrbit)
    ]
    #else
    private let slides: [OnboardingSlide] = [
        .init(title: "Welcome to Rowe", subtitle: "One space for notes, tasks and ideas.", scene: .welcome),
        .init(title: "Make it yours", subtitle: "Pin ideas, find them fast and pick a theme.", scene: .pinboardEmpty,
              previews: ["tour_pins", "tour_search", "tour_appearance"]),
        .init(title: "Collect badges", subtitle: "Wear a favorite and track your progress.", scene: .spaceStats,
              previews: ["tour_gallery", "tour_badge", "tour_stats"]),
        .init(title: "Focus and reminders", subtitle: "Use Screen Time for task suggestions and notifications for reminders.", scene: .focusPatterns),
        .init(title: "Import from Craft", subtitle: "Import on your Mac. Use the same account here to sync.", scene: .craftMacImport),
        .init(title: "Pull down to search", subtitle: "At the top of a page, pull down and release.", scene: .globalSearch),
        .init(title: "Sync your space", subtitle: "Pick up where you left off on any device.", scene: .syncOrbit)
    ]
    #endif

    public init(
        store: WorkspaceStore,
        onSignInRequested: @escaping () -> Void = {},
        onFinish: @escaping () -> Void
    ) {
        self.store = store
        self.onSignInRequested = onSignInRequested
        self.onFinish = onFinish
    }

    private var currentSlide: OnboardingSlide { slides[step] }
    private var isPracticeStep: Bool { currentSlide.scene == .globalSearch }
    private var isPermissionsStep: Bool { step == 3 }
    #if os(macOS)
    @Environment(MacShortcutPractice.self) private var practice
    private var isCraftImportStep: Bool { step == 4 }
    private var isIOSCraftImportStep: Bool { false }
    #else
    @State private var searchAttempts = 0
    private var isCraftImportStep: Bool { false }
    private var isIOSCraftImportStep: Bool { step == 4 }
    #endif
    private var isAuthStep: Bool { step == slides.count - 1 }

    #if os(macOS)
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder private var nativeSurfaceBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.30))
        }
    }
    #else
    private var nativeSurfaceBackground: Color { Color(uiColor: .systemBackground) }
    #endif

    private var calm: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var chapter: OnboardingCompanion.Scene {
        #if os(macOS)
        if isPracticeStep && practice.complete { return .farewell }
        let isMac = true
        #else
        if isPracticeStep && searchAttempts > 0 { return .farewell }
        let isMac = false
        #endif
        return .resolve(step: step, isMac: isMac, permissionsReady: screenTimeGranted && notificationsGranted,
                        importing: craftImportBusy, imported: craftImportDone, registering: isRegisterMode,
                        passwordFocused: focusedField == .password)
    }

    private var signedInFinish: Bool { isAuthStep && store.isSignedIn }

    private var guide: some View {
        let hero = step == 0 || signedInFinish
        #if os(macOS)
        let side: CGFloat = isCraftImportStep ? 92 : (hero ? 248 : 184)
        #else
        let side: CGFloat = hero ? 192 : 134
        #endif
        return HStack(spacing: hero ? -24 : -6) {
            OnboardingMascot(size: side, chapter: signedInFinish ? .farewell : chapter,
                             settings: store.settings, calm: calm)
            RoweIsometricArtwork(kind: signedInFinish ? .tasksClear : currentSlide.scene,
                                 size: side * 0.76, isPaused: calm)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        OnboardingThought(title: title, summary: subtitle, scene: currentSlide.scene, calm: calm)
            .id(step)
    }

    private var slideTransition: AnyTransition {
        if calm { return .identity }
        let insertionEdge: Edge = isMovingForward ? .trailing : .leading
        let removalEdge: Edge = isMovingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    @ViewBuilder private var slideContent: some View {
        Group {
            if signedInFinish {
                heading("You’re already signed in", "Your space is ready.")
            } else if isAuthStep {
                integratedAuthSlide
            } else if isCraftImportStep {
                #if os(macOS)
                MacCraftImportOnboardingStep(
                    store: store,
                    onImportStateChanged: { [visit = importVisit] isBusy, isDone in
                        guard step == 4, importVisit == visit else { return }
                        craftImportBusy = isBusy
                        craftImportDone = isDone
                    },
                    onContinue: {
                        goToStep(step + 1)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 12)
                #endif
            } else if isPracticeStep {
                #if os(macOS)
                HStack(spacing: 28) {
                    VStack(spacing: 12) {
                        guide
                        heading(currentSlide.title, "Try each shortcut in the practice window.")
                    }
                    .frame(width: 300)
                    MacShortcutLesson(calm: calm)
                }
                #else
                VStack(spacing: 10) {
                    guide
                    heading(currentSlide.title, currentSlide.subtitle)
                    OnboardingRecording(name: "pull-search", replay: searchAttempts, calm: calm)
                        .aspectRatio(1180.0 / 1340, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.12)))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                        .frame(maxWidth: 310)
                        .padding(.horizontal, 24)
                    Button {
                        searchAttempts += 1
                    } label: {
                        RoweFunctionalLabel(Text(searchAttempts == 0 ? "Replay gesture" : "Try again"), symbol: "arrow.clockwise")
                            .frame(minWidth: 144, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                #endif
            } else if isIOSCraftImportStep {
                #if !os(macOS)
                heading(currentSlide.title, currentSlide.subtitle)
                #endif
            } else if isPermissionsStep {
                permissionsSlideContent
            } else {
                introSlideContent
            }
        }
    }

    @ViewBuilder private var stackedSlide: some View {
        if !isPracticeStep { guide }
        slideContent
            .id(step)
            .transition(slideTransition)
    }

    @ViewBuilder private var tourBody: some View {
        if isCraftImportStep {
            // The native Mac importer manages its own scrolling and drop destinations.
            VStack(spacing: 6) {
                guide
                slideContent
            }.padding(.top, 8)
        } else {
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            Color.clear.frame(height: 0).id("tourTop").accessibilityHidden(true)
                            #if os(macOS)
                            if !currentSlide.previews.isEmpty && geo.size.width >= 860 {
                                HStack(spacing: 24) {
                                    VStack(spacing: 16) {
                                        guide
                                        heading(currentSlide.title, currentSlide.subtitle)
                                    }
                                    .frame(width: 420)
                                    onboardingPreviewImage(named: currentSlide.previews[0])
                                        .frame(maxWidth: 720, maxHeight: 460)
                                        .accessibilityHidden(true)
                                        .id(step)
                                        .transition(slideTransition)
                                }
                                .padding(.horizontal, 36)
                            } else {
                                stackedSlide
                            }
                            #else
                            stackedSlide
                            #endif
                        }
                        .padding(.bottom, 10)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geo.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    #if os(iOS)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 12).onEnded { drag in
                            guard isPracticeStep, drag.translation.height >= 68,
                                  drag.translation.height > abs(drag.translation.width) else { return }
                            searchAttempts += 1
                        }, isEnabled: isPracticeStep
                    )
                    #endif
                    .onChange(of: step) { _, _ in
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { proxy.scrollTo("tourTop", anchor: .top) }
                    }
                }
            }
        }
    }

    private var nextTitle: String {
        #if os(macOS)
        if isPracticeStep && !practice.complete { return "Skip shortcuts" }
        #else
        if isPracticeStep && searchAttempts == 0 { return "Skip practice" }
        #endif
        return signedInFinish ? "Open Rowe" : "Continue"
    }

    public var body: some View {
        ZStack {
            nativeSurfaceBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Button { goToStep(step - 1) } label: {
                        RoweFunctionalLabel(Text("Back"), symbol: "chevron.left")
                            .frame(minWidth: 72, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(step == 0)
                    .opacity(step == 0 ? 0 : 1)
                    .accessibilityHidden(step == 0)
                    #if os(macOS)
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    #endif
                    Spacer(minLength: 2)
                    HStack(spacing: 5) {
                        ForEach(slides.indices, id: \.self) { index in
                            Capsule()
                                .fill(index <= step ? Color.primary : Color.primary.opacity(0.14))
                                .frame(width: index == step ? 22 : 9, height: 5)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Step \(step + 1) of \(slides.count)")
                    Spacer(minLength: 2)
                    Button { finishOnboarding(animated: false) } label: {
                        Text(isPracticeStep ? "Skip tour" : "Skip")
                            .frame(minWidth: 72, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isAuthStep)
                    .opacity(isAuthStep ? 0 : 1)
                    .accessibilityHidden(isAuthStep)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .disabled(store.isAuthBusy || craftImportBusy)
                .padding(.horizontal, 16)
                #if os(macOS)
                .padding(.top, 30)
                #endif

                #if os(iOS)
                if !showCompletionWave { tourBody }
                #else
                tourBody
                #endif

                if signedInFinish || (!isAuthStep && !isCraftImportStep) {
                    Button {
                        if signedInFinish { finishOnboarding(animated: false) }
                        else { goToStep(step + 1) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(nextTitle)
                                .font(.system(size: 15.5, weight: .semibold))
                            RoweIcon("arrow.right", size: 14, weight: .semibold)
                        }
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(Color.primary))
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 26)
                }
            }
            .opacity(appeared ? 1 : 0)
            .onAppear {
                if displayName.isEmpty && store.space.authorName != "Owner" {
                    displayName = store.space.authorName
                }
                if email.isEmpty { email = store.space.email }
                store.authErrorMessage = nil
                refreshPermissions()
                withAnimation(calm ? nil : .spring(response: 0.52, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
            #if os(macOS)
            .onChange(of: isPracticeStep, initial: true) { _, active in practice.active = active }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshPermissions()
            }
            #endif
            .onChange(of: step) { _, newStep in
                if newStep == 3 {
                    refreshPermissions()
                }
            }

            #if os(iOS)
            if showCompletionWave {
                GeometryReader { geo in
                    let fallbackSource = CGRect(
                        x: 24,
                        y: max(geo.size.height - 130, geo.size.height * 0.75),
                        width: max(geo.size.width - 48, 120),
                        height: 46
                    )
                    let sourceRect = completionCtaFrame.width > 10 ? completionCtaFrame : fallbackSource
                    DistortionWave(
                        isRevealed: completionWaveRevealed,
                        source: sourceRect,
                        pressure: wavePressure,
                        style: onboardingWaveStyle,
                        onFinish: {
                            commitFinishOnboarding()
                        }
                    ) {
                        nativeSurfaceBackground
                    } revealed: {
                        VStack(spacing: 16) {
                            Spacer()
                            RoweIsometricArtwork(kind: .tasksClear, size: 172, isPaused: calm)
                            Text("Your Space is Ready")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(nativeSurfaceBackground)
                    }
                    .ignoresSafeArea()
                    .onAppear {
                        DispatchQueue.main.async {
                            completionWaveRevealed = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            commitFinishOnboarding()
                        }
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
            #endif
        }
        #if os(iOS)
        .coordinateSpace(name: "onboardingWaveSpace")
        #endif
    }

    private func goToStep(_ next: Int) {
        let clamped = max(0, min(slides.count - 1, next))
        guard clamped != step, !store.isAuthBusy else { return }
        focusedField = nil
        if isAuthStep { password = "" }
        // An importer has view-local state; don't re-use an earlier visit's
        // finished pose when this new visit starts on its entry screen.
        if clamped == 4 {
            importVisit = UUID()
            craftImportBusy = false
            craftImportDone = false
        }
        isMovingForward = clamped > step
        withAnimation(calm ? nil : .spring(.rowePanel(duration: 0.42))) {
            step = clamped
        }
    }

    @ViewBuilder
    private func onboardingPreviewImage(named name: String) -> some View {
        #if os(macOS)
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "OnboardingPreviews"),
           let img = NSImage(contentsOf: url) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 22, y: 10)
        }
        #else
        Image(name)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 14, y: 6)
        #endif
    }

    private var introSlideContent: some View {
        VStack(spacing: 14) {
            heading(currentSlide.title, currentSlide.subtitle)
            if !currentSlide.previews.isEmpty {
                #if os(macOS)
                if let name = currentSlide.previews.first {
                    onboardingPreviewImage(named: name)
                        .frame(maxWidth: 640, maxHeight: 310)
                        .accessibilityHidden(true)
                }
                #else
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(currentSlide.previews, id: \.self) { name in
                            onboardingPreviewImage(named: name)
                                .frame(height: 342)
                                .accessibilityLabel(previewLabel(name))
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 14)
                }
                .contentMargins(.horizontal, 24, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .frame(maxWidth: 560)
                #endif
            }
        }
    }

    #if os(iOS)
    private func previewLabel(_ name: String) -> String {
        switch name {
        case "tour_pins": return "Pinboard"
        case "tour_search": return "Global Search and Index"
        case "tour_appearance": return "Appearance and Sound"
        case "tour_gallery": return "Badge gallery"
        case "tour_badge": return "Wearing a badge"
        default: return "Space statistics"
        }
    }
    #endif

    private var permissionsSlideContent: some View {
        VStack(spacing: 20) {
            heading(currentSlide.title, currentSlide.subtitle)
            VStack(spacing: 10) {
                #if os(macOS)
                permissionCard(
                    title: screenTimeGranted ? "Full Disk Access On" : "Full Disk Access",
                    subtitle: screenTimeGranted
                        ? "Ready to scan Craft."
                        : "Lets Rowe scan local Craft files.",
                    icon: screenTimeGranted ? "checkmark.shield.fill" : "internaldrive",
                    isGranted: screenTimeGranted,
                    actionTitle: screenTimeGranted ? "Granted ✓" : "Open Settings"
                ) {
                    requestScreenTime()
                }

                permissionCard(
                    title: notificationsGranted ? "Notifications On" : "Notifications",
                    subtitle: notificationsGranted
                        ? "Reminders and sync updates are enabled."
                        : "Get task reminders.",
                    icon: notificationsGranted ? "bell.badge.fill" : "bell",
                    isGranted: notificationsGranted,
                    actionTitle: notificationsGranted ? "Enabled ✓" : "Allow"
                ) {
                    requestNotifications()
                }
                #else
                VStack(spacing: 10) {
                    minimalPermissionPill(
                        title: screenTimeGranted ? "Screen Time On" : "Allow Screen Time",
                        icon: screenTimeGranted ? "checkmark" : "hourglass",
                        isGranted: screenTimeGranted
                    ) {
                        requestScreenTime()
                    }

                    minimalPermissionPill(
                        title: notificationsGranted ? "Notifications On" : "Allow Notifications",
                        icon: notificationsGranted ? "checkmark" : "bell",
                        isGranted: notificationsGranted
                    ) {
                        requestNotifications()
                    }
                }
                #endif
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.top, 4)
        }
        .onAppear { refreshPermissions() }
    }

    private func permissionCard(
        title: String,
        subtitle: String,
        icon: String,
        isGranted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(isGranted ? Color.green.opacity(0.16) : Color.primary.opacity(0.08))
                    .frame(width: 38, height: 38)
                RoweIcon(icon, size: 15, weight: .semibold)
                    .foregroundStyle(isGranted ? Color.green : Color.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }

            Spacer(minLength: 8)

            Button(action: action) {
                Text(actionTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isGranted ? Color.green : (colorScheme == .dark ? Color.black : Color.white))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .contentShape(Capsule())
                    .background(
                        Capsule()
                            .fill(isGranted ? Color.green.opacity(0.15) : Color.primary)
                            .overlay(
                                Capsule()
                                    .strokeBorder(isGranted ? Color.green.opacity(0.32) : Color.clear, lineWidth: 0.75)
                            )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isGranted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(isGranted ? Color.green.opacity(0.05) : Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(isGranted ? Color.green.opacity(0.28) : Color.primary.opacity(0.09), lineWidth: 0.75)
                )
        )
    }

    private func minimalPermissionPill(
        title: String,
        icon: String,
        isGranted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                RoweIcon(icon, size: 12, weight: .semibold)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(isGranted ? .secondary : .primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isGranted ? 0.05 : 0.09))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isGranted ? 0.07 : 0.14), lineWidth: 0.75)
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isGranted)
    }

    #if os(macOS)
    private func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        let readableFiles = [
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
            home.appendingPathComponent("Library/Application Support/Knowledge/knowledgeC.db").path
        ]
        for path in readableFiles {
            if let handle = FileHandle(forReadingAtPath: path) {
                try? handle.close()
                return true
            }
        }

        let listableDirs = [
            home.appendingPathComponent("Library/Safari").path,
            home.appendingPathComponent("Library/Mail").path,
            home.appendingPathComponent("Library/Messages").path
        ]
        for path in listableDirs {
            if (try? fm.contentsOfDirectory(atPath: path)) != nil {
                return true
            }
        }

        if case .available = CraftImportService().checkLocalCraftAccess() {
            return true
        }
        return false
    }
    #endif

    private func refreshPermissions() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            await MainActor.run {
                notificationsGranted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            }
        }
        #if os(macOS)
        screenTimeGranted = hasFullDiskAccess()
        #elseif os(iOS)
        screenTimeGranted = AuthorizationCenter.shared.authorizationStatus == .approved
        #endif
    }

    private func requestNotifications() {
        Task {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            await MainActor.run {
                notificationsGranted = granted
            }
        }
    }

    private func requestScreenTime() {
        #if os(macOS)
        let modernURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        let legacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        if let url = modernURL, NSWorkspace.shared.open(url) {
            // Opened directly to Full Disk Access
        } else if let url = legacyURL {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
        #elseif os(iOS)
        Task {
            try? await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            await MainActor.run {
                screenTimeGranted = AuthorizationCenter.shared.authorizationStatus == .approved
            }
        }
        #endif
    }

    private var integratedAuthSlide: some View {
        VStack(spacing: 16) {

            VStack(spacing: 6) {
                Text(isRegisterMode ? "Create your Rowe account" : "Sign in to Rowe")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())

                SyncServerChoice(store: store, compact: true)
                    .onChange(of: store.serverURL) { _, _ in password = "" }
                    .frame(maxWidth: 340)
            }

            HStack(spacing: 4) {
                authModeTab("Sign In", active: !isRegisterMode) {
                    withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                        isRegisterMode = false
                        store.authErrorMessage = nil
                    }
                }
                authModeTab("Create Account", active: isRegisterMode) {
                    withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                        isRegisterMode = true
                        store.authErrorMessage = nil
                    }
                }
            }
            .padding(4)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.07))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
            )
            .frame(maxWidth: 340)

            VStack(spacing: 10) {
                if isRegisterMode {
                    authFieldRow(icon: "person") {
                        TextField("Your name", text: $displayName)
                            .textFieldStyle(.plain)
                            .focused($focusedField, equals: .displayName)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .email }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                authFieldRow(icon: "envelope") {
                    #if os(iOS)
                    TextField("Email address", text: $email)
                        .textFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                    #else
                    TextField("Email address", text: $email)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                    #endif
                }

                authFieldRow(icon: "lock") {
                    SecureField(isRegisterMode ? "Create password (8+ chars)" : "Password", text: $password)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { submitAuth() }
                }
            }
            .frame(maxWidth: 340)
            .animation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: isRegisterMode)

            if let err = store.authErrorMessage, !err.isEmpty {
                HStack(spacing: 6) {
                    RoweIcon("exclamationmark.triangle.fill", size: 11.5)
                    Text(err)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.red)
                .frame(maxWidth: 340, alignment: .leading)
                .transition(.opacity)
            }

            VStack(spacing: 10) {
                Button {
                    submitAuth()
                } label: {
                    HStack(spacing: 8) {
                        if store.isAuthBusy {
                            RoweIsometricLoader(
                                size: 16,
                                tint: colorScheme == .dark ? .black : .white
                            )
                        }
                        Text(isRegisterMode ? "Create account" : "Sign in")
                            .font(.system(size: 15, weight: .semibold))
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(Color.primary.opacity(canSubmitAuth ? 1.0 : 0.42)))
                }
                .buttonStyle(.plain)
                #if os(iOS)
                .distortionWavePressure(wavePressure)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("onboardingWaveSpace"))
                } action: { rect in
                    if rect.width > 10 && rect.height > 10 {
                        completionCtaFrame = rect
                    }
                }
                #endif
                .disabled(!canSubmitAuth || store.isAuthBusy)

                Button {
                    finishOnboarding(animated: false)
                } label: {
                    Text("Use Rowe offline")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                #if os(iOS)
                .distortionWavePressure(wavePressure)
                #endif
            }
            .frame(maxWidth: 340)
            .padding(.top, 2)
        }
        .padding(.horizontal, 24)
    }

    private var canSubmitAuth: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && password.count >= 8
    }

    private func authModeTab(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background {
                    if active {
                        Capsule()
                            .fill(Color.primary.opacity(0.13))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                            .matchedGeometryEffect(id: "onboardingAuthPill", in: modePillNS)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func authFieldRow<Content: View>(icon: String, @ViewBuilder field: () -> Content) -> some View {
        HStack(spacing: 11) {
            RoweIcon(icon, size: 13.5, weight: .medium)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            field()
                .font(.system(size: 14))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                )
        )
    }

    private func submitAuth() {
        guard !store.isSignedIn, canSubmitAuth, !store.isAuthBusy else { return }
        Task {
            if isRegisterMode {
                await store.registerAccount(
                    serverURL: store.serverURL,
                    email: email,
                    password: password,
                    displayName: displayName
                )
            } else {
                await store.signIn(
                    serverURL: store.serverURL,
                    email: email,
                    password: password
                )
            }
            if store.isSignedIn {
                finishOnboarding()
            }
        }
    }

    private func finishOnboarding(animated: Bool = true) {
        #if os(iOS)
        guard !showCompletionWave else { return }
        guard animated && !calm else { commitFinishOnboarding(); return }
        showCompletionWave = true
        #else
        store.updateSettings { $0.hasCompletedOnboarding = true }
        onFinish()
        #endif
    }

    #if os(iOS)
    private func commitFinishOnboarding() {
        guard !didCompleteFinish else { return }
        didCompleteFinish = true
        store.updateSettings { $0.hasCompletedOnboarding = true }
        onFinish()
    }

    private var onboardingWaveStyle: DistortionWaveStyle {
        var style = DistortionWaveStyle.vertical
        style.palette = .colorful
        style.cornerRadius = 54
        style.anticipation = 0.24
        style.travel = 1.20
        style.rimFade = 1.20
        style.hairlineFade = 1.30
        style.pressureResponse = 1.0
        return style
    }
    #endif
}

/// One server choice for onboarding, About and Storage on both platforms.
struct SyncServerChoice: View {
    let store: WorkspaceStore
    var compact = false
    @State private var editing = false

    private var hosted: Bool { store.serverURL == WorkspaceStore.defaultServerURL }
    private var label: String {
        hosted ? "Use your own server" : (URL(string: store.serverURL)?.host ?? "Change server")
    }

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: 6) {
            Text(compact
                 ? "New accounts on Rowe’s server get a 10 MB trial. Deploy your own server for ongoing sync."
                 : "Rowe’s hosted trial gives new accounts 10 MB of cloud storage. Existing accounts keep their allowance. For ongoing sync, deploy your own Rowe server.")
                .font(.system(size: compact ? 13.5 : 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(compact ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            GlassPillButton(label, systemImage: "server.rack") { editing = true }
            #else
            Button { editing = true } label: {
                RoweFunctionalLabel(Text(label), symbol: "server.rack")
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            #endif
        }
        .disabled(store.isAuthBusy)
        .sheet(isPresented: $editing) { SyncServerEditor(store: store) }
    }
}

private struct SyncServerEditor: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        #if os(macOS)
        fields.frame(width: 420).padding(24)
        #else
        NavigationStack {
            ScrollView { fields.padding(22) }
                .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            RoweFunctionalLabel(Text("Sync server"), symbol: "server.rack").font(.title2.bold())
            Text("Enter the HTTPS address of your Rowe deployment. Use the same address on each device.")
                .font(.subheadline).foregroundStyle(.secondary)
            Link("Deployment guide", destination: URL(string: "https://github.com/lqSky7/rowe/tree/main/RoweServer#self-hosting")!)
                .frame(minHeight: 34)
            TextField("https://notes.example.com", text: $address)
                .textFieldStyle(.plain)
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                #endif
                .padding(12)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Rowe server URL")
            Button("Use Rowe’s hosted server") { address = WorkspaceStore.defaultServerURL }
                .buttonStyle(.plain).foregroundStyle(.tint)
                .frame(minHeight: 34).contentShape(Rectangle())
            Text("Your files stay on this device. Signing in on the new server will sync your local workspace there. Accounts and passwords don’t transfer.")
                .font(.footnote).foregroundStyle(.secondary)
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.plain)
                    .frame(minWidth: 54, minHeight: 44).contentShape(Rectangle())
                Spacer()
                let title = busy ? "Checking…" : store.isSignedIn ? "Sign out and switch" : "Use server"
                #if os(macOS)
                GlassPillButton(title, systemImage: "checkmark") { save() }
                    .disabled(!canSave)
                #else
                Button(title) { save() }.buttonStyle(.borderedProminent)
                    .controlSize(.large).disabled(!canSave)
                #endif
            }
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .onAppear { address = store.serverURL == WorkspaceStore.defaultServerURL ? "" : store.serverURL }
    }

    private var canSave: Bool {
        !store.isAuthBusy && !store.isSyncing && !address.isEmpty &&
        WorkspaceStore.validatedSyncServer(address) != store.serverURL
    }

    private func save() {
        guard let base = WorkspaceStore.validatedSyncServer(address),
              let url = URL(string: base + "/healthz") else {
            error = "Enter an HTTPS server address without credentials, a query or a fragment."
            return
        }
        let originalSession = store.authSession?.user.id
        let originalServer = store.serverURL
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                // No session headers, cookies or account data go to the candidate server.
                let session = URLSession(configuration: .ephemeral)
                defer { session.invalidateAndCancel() }
                let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 10))
                guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
                      let health = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      health["service"] as? String == "rowe-server", health["status"] as? String == "ok" else {
                    error = "This address didn’t return a healthy Rowe server. Check the base URL."
                    return
                }
                guard originalSession == store.authSession?.user.id, originalServer == store.serverURL,
                      !store.isSyncing, !store.isAuthBusy else {
                    error = "Your sync session changed. Try again when sync finishes."
                    return
                }
                if store.isSignedIn { await store.signOut() }
                guard await store.selectSyncServer(base) else {
                    error = "Couldn’t switch servers. Wait for sync to finish and try again."
                    return
                }
                dismiss()
            } catch {
                self.error = "Couldn’t reach this server. Check the address and your connection."
            }
        }
    }
}
