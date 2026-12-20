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

private struct OnboardingSlide: Identifiable {
    let id: Int
    let eyebrow: String
    let title: String
    let subtitle: String
    let artwork: RoweArtworkKind
    var previewImageName: String? = nil
}

/// Consistent, Metal-powered GlassGlow onboarding experience shared across iOS and macOS,
/// with bespoke GlassGlow artworks reused across Settings, a detailed Permissions step, and integrated Auth.
public struct RoweOnboardingView: View {
    @Environment(\.colorScheme) private var colorScheme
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
    @State private var cursorState = OnboardingCursorState()
    @State private var craftImportBusy = false
    @State private var craftImportDone = false
    #if os(macOS)
    @State private var mouseMonitor: Any? = nil
    @State private var lastCursorUpdateTime: TimeInterval = 0
    #endif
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
        OnboardingSlide(
            id: 0,
            eyebrow: "STEP 1 OF 6",
            title: "Welcome to Rowe",
            subtitle: "A calm, tactile workspace for crafted documents, daily planning, and effortless speed — built native for Apple devices.",
            artwork: .welcome,
            previewImageName: "onboarding_welcome"
        ),
        OnboardingSlide(
            id: 1,
            eyebrow: "STEP 2 OF 6",
            title: "Documents That Feel Alive",
            subtitle: "Pair custom wallpapers, editorial typography, nested pages & cards, and washi or doodle separators in seconds.",
            artwork: .documents,
            previewImageName: "onboarding_documents"
        ),
        OnboardingSlide(
            id: 2,
            eyebrow: "STEP 3 OF 6",
            title: "Zero-Knowledge Locked Notes",
            subtitle: "Lock private notes with a 4- or 6-digit PIN. Encrypted on-device with AES-256-GCM so nobody — not even the database — can read them.",
            artwork: .vaultLock,
            previewImageName: "onboarding_vault"
        ),
        OnboardingSlide(
            id: 3,
            eyebrow: "STEP 4 OF 6",
            title: "Permissions",
            subtitle: "Grant Full Disk Access so Rowe can read your local Craft workspace and keep everything private on your Mac.",
            artwork: .focusPermissions
        ),
        OnboardingSlide(
            id: 4,
            eyebrow: "STEP 5 OF 6",
            title: "Import from Craft",
            subtitle: "Bring your Craft docs, nested pages & cards, and all tasks into Rowe.",
            artwork: .documents
        ),
        OnboardingSlide(
            id: 5,
            eyebrow: "STEP 6 OF 6",
            title: "Your Space, Everywhere",
            subtitle: "Sync documents, profile, and your PIN-locked vault across Mac and iPhone.",
            artwork: .syncOrbit
        )
    ]
    #else
    private let slides: [OnboardingSlide] = [
        OnboardingSlide(
            id: 0,
            eyebrow: "STEP 1 OF 6",
            title: "Welcome to Rowe",
            subtitle: "A calm, tactile workspace for crafted documents, daily planning, and effortless speed — built native for Apple devices.",
            artwork: .welcome,
            previewImageName: "onboarding_welcome"
        ),
        OnboardingSlide(
            id: 1,
            eyebrow: "STEP 2 OF 6",
            title: "Documents That Feel Alive",
            subtitle: "Pair custom wallpapers, editorial typography, nested pages & cards, and washi or doodle separators in seconds.",
            artwork: .documents,
            previewImageName: "onboarding_documents"
        ),
        OnboardingSlide(
            id: 2,
            eyebrow: "STEP 3 OF 6",
            title: "Zero-Knowledge Locked Notes",
            subtitle: "Lock private notes with a 4- or 6-digit PIN. Encrypted on-device with AES-256-GCM so nobody — not even the database — can read them.",
            artwork: .vaultLock,
            previewImageName: "onboarding_vault"
        ),
        OnboardingSlide(
            id: 3,
            eyebrow: "STEP 4 OF 6",
            title: "Adaptive Focus & Permissions",
            subtitle: "Rowe learns your scroll rhythm and offers a quick task before long sessions — never blocking apps, and keeping everything private on-device.",
            artwork: .focusPermissions
        ),
        OnboardingSlide(
            id: 4,
            eyebrow: "STEP 5 OF 6",
            title: "Import from Craft",
            subtitle: "Continue on Rowe for macOS to import your Craft documents, nested pages & cards, and all tasks.",
            artwork: .documents
        ),
        OnboardingSlide(
            id: 5,
            eyebrow: "STEP 6 OF 6",
            title: "Your Space, Everywhere",
            subtitle: "Sync documents, profile, and your PIN-locked vault across Mac and iPhone.",
            artwork: .syncOrbit
        )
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
    private var isPermissionsStep: Bool { step == 3 }
    #if os(macOS)
    private var isCraftImportStep: Bool { step == 4 }
    private var isIOSCraftImportStep: Bool { false }
    #else
    private var isCraftImportStep: Bool { false }
    private var isIOSCraftImportStep: Bool { step == 4 }
    #endif
    private var isAuthStep: Bool { step == slides.count - 1 }

    private var nativeSurfaceBackground: Color {
        #if os(macOS)
        return Color(nsColor: .windowBackgroundColor)
        #else
        return Color(uiColor: .systemBackground)
        #endif
    }

    private var currentMascotMood: RoweMascotMood {
        if isAuthStep && focusedField == .password { return .shyPassword }
        if isCraftImportStep {
            if craftImportDone { return .celebrating }
            if craftImportBusy { return .excited }
            return .helper
        }
        if isPermissionsStep {
            return (screenTimeGranted && notificationsGranted) ? .celebrating : .hopeful
        }
        switch step {
        case 0: return .excited
        case 1: return .curious
        case 2: return .secretive
        default: return .curious
        }
    }

    private var slideTransition: AnyTransition {
        let insertionEdge: Edge = isMovingForward ? .trailing : .leading
        let removalEdge: Edge = isMovingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    public var body: some View {
        ZStack {
            nativeSurfaceBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if step > 0 {
                        Button {
                            goToStep(step - 1)
                        } label: {
                            HStack(spacing: 4) {
                                RoweIcon("chevron.left", size: 11, weight: .semibold)
                                Text("Back")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.055)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 60)
                    }

                    Spacer()

                    // Sleek segmented progress indicator
                    HStack(spacing: 5) {
                        ForEach(slides) { s in
                            Capsule()
                                .fill(s.id <= step ? Color.primary : Color.primary.opacity(0.14))
                                .frame(width: s.id == step ? 28 : 12, height: 4.5)
                                .contentShape(Rectangle().inset(by: -6))
                                .onTapGesture {
                                    goToStep(s.id)
                                }
                        }
                    }
                    .animation(.spring(response: 0.36, dampingFraction: 0.8), value: step)

                    Spacer()

                    Button(isAuthStep ? "Offline" : "Skip") {
                        finishOnboarding()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.055)))
                    .contentShape(Capsule())
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)

                if !isCraftImportStep {
                    Spacer(minLength: 8)
                }

                Group {
                    if isAuthStep {
                        integratedAuthSlide
                    } else if isCraftImportStep {
                        #if os(macOS)
                        MacCraftImportOnboardingStep(
                            store: store,
                            cursorState: cursorState,
                            onImportStateChanged: { isBusy, isDone in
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
                    } else if isIOSCraftImportStep {
                        #if !os(macOS)
                        iosCraftImportSlideContent
                        #endif
                    } else if isPermissionsStep {
                        permissionsSlideContent
                    } else {
                        introSlideContent
                    }
                }
                .id("slide-\(step)")
                .transition(slideTransition)

                if !isCraftImportStep {
                    Spacer(minLength: 10)
                }

                if !isAuthStep && !isCraftImportStep {
                    Button {
                        goToStep(step + 1)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Continue")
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
            .animation(.spring(response: 0.42, dampingFraction: 0.84), value: step)
            .opacity(appeared ? 1 : 0)
            .onAppear {
                if displayName.isEmpty && store.space.authorName != "Owner" {
                    displayName = store.space.authorName
                }
                if email.isEmpty { email = store.space.email }
                store.authErrorMessage = nil
                refreshPermissions()
                #if os(macOS)
                installMouseMonitor()
                #endif
                withAnimation(.spring(response: 0.52, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
            .onDisappear {
                #if os(macOS)
                removeMouseMonitor()
                #endif
            }
            #if os(macOS)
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
                            RoweIsometricArtwork(
                                kind: .welcome,
                                size: 112,
                                isPaused: store.settings.reduceAnimations
                            )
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
        guard clamped != step else { return }
        isMovingForward = clamped > step
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
            step = clamped
        }
    }

    #if os(macOS)
    private func installMouseMonitor() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastCursorUpdateTime >= 0.033 else { return event }
            if let window = event.window ?? NSApp.keyWindow {
                let pt = event.locationInWindow
                let w = max(1, window.frame.width)
                let h = max(1, window.frame.height)
                let nx = (pt.x / w) * 2.0 - 1.0
                let ny = -((pt.y / h) * 2.0 - 1.0)
                let prev = cursorState.normalized
                if abs(nx - prev.x) < 0.015 && abs(ny - prev.y) < 0.015 {
                    return event
                }
                lastCursorUpdateTime = now
                MainActor.assumeIsolated {
                    cursorState.normalized = CGPoint(x: nx, y: ny)
                }
            }
            return event
        }
    }

    private func removeMouseMonitor() {
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
    }
    #endif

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
        VStack(spacing: 18) {
            if let imageName = currentSlide.previewImageName {
                onboardingPreviewImage(named: imageName)
                    #if os(macOS)
                    .frame(maxWidth: 680, maxHeight: 400)
                    #else
                    .padding(.horizontal, 16)
                    #endif
            }

            HStack(spacing: 14) {
                RoweOnboardingMascotView(
                    mood: currentMascotMood,
                    cursorState: cursorState,
                    size: 46,
                    reduceAnimations: store.settings.reduceAnimations
                )
                .frame(width: 68, height: 60)

                VStack(alignment: .leading, spacing: 5) {
                    Text(currentSlide.title)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())

                    Text(currentSlide.subtitle)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5)
                        .frame(maxWidth: 460, alignment: .leading)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 28)
        }
    }

    #if !os(macOS)
    private var iosCraftImportSlideContent: some View {
        VStack(spacing: 20) {
            RoweIsometricArtwork(
                kind: .craftMacImport,
                size: 164,
                isPaused: store.settings.reduceAnimations
            )
            .frame(height: 156)

            VStack(spacing: 10) {
                Text("Import from Craft")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("Continue on Rowe for macOS to import your Craft documents, nested pages & cards, and all tasks.")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 360)
            }
            .padding(.horizontal, 28)

            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 40, height: 40)
                    RoweIcon("laptopcomputer", size: 17, weight: .semibold)
                        .foregroundStyle(.primary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Continue on Rowe for macOS")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Scan your local Craft workspace or drop a Craft export on your Mac. Everything syncs straight to your iPhone once you sign in.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: 400, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    )
            )
            .padding(.horizontal, 24)
        }
    }
    #endif

    private var permissionsSlideContent: some View {
        VStack(spacing: 20) {
            RoweOnboardingMascotView(
                mood: currentMascotMood,
                cursorState: cursorState,
                size: 80,
                reduceAnimations: store.settings.reduceAnimations
            )
            .frame(height: 112)

            VStack(spacing: 10) {
                #if os(macOS)
                Text("Permissions")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("Grant Full Disk Access so Rowe can read your local Craft workspace — everything stays private on your Mac.")
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 410)
                #else
                Text("Adaptive Focus")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("Reads your Apple Screen Time rhythm to suggest a quick task before long sessions — never blocking apps or reading locked notes.")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 380)
                #endif
            }
            .padding(.horizontal, 28)

            VStack(spacing: 10) {
                #if os(macOS)
                permissionCard(
                    title: screenTimeGranted ? "Full Disk Access On" : "Full Disk Access",
                    subtitle: screenTimeGranted
                        ? "Granted — ready to scan local Craft data and focus insights."
                        : "Required to read Craft's local data. Toggle Rowe off & on in System Settings → Privacy & Security → Full Disk Access.",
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
                        : "Optional gentle reminders for scheduled tasks.",
                    icon: notificationsGranted ? "bell.badge.fill" : "bell",
                    isGranted: notificationsGranted,
                    actionTitle: notificationsGranted ? "Enabled ✓" : "Allow"
                ) {
                    requestNotifications()
                }
                #else
                HStack(spacing: 10) {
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
                    .padding(.vertical, 6)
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
            .padding(.vertical, 9)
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
            RoweOnboardingMascotView(
                mood: currentMascotMood,
                cursorState: cursorState,
                size: 70,
                reduceAnimations: store.settings.reduceAnimations
            )
            .frame(height: 92)

            VStack(spacing: 6) {
                Text(isRegisterMode ? "Create your Rowe account" : "Sign in to Rowe")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())

                Text("Sync documents and zero-knowledge locked notes across your devices.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            HStack(spacing: 4) {
                authModeTab("Sign In", active: !isRegisterMode) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        isRegisterMode = false
                        store.authErrorMessage = nil
                    }
                }
                authModeTab("Create Account", active: isRegisterMode) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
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
            .animation(.spring(response: 0.32, dampingFraction: 0.84), value: isRegisterMode)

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
                        Text(isRegisterMode ? "Create Account & Start" : "Sign In & Continue")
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
                    finishOnboarding()
                } label: {
                    Text("Continue Offline — Start Writing Locally")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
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
                .padding(.vertical, 7)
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
        guard canSubmitAuth, !store.isAuthBusy else { return }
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

    private func finishOnboarding() {
        #if os(iOS)
        guard !showCompletionWave else { return }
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
