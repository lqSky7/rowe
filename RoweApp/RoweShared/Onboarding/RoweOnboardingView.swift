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
    @State private var appeared = false
    @State private var isRegisterMode = false
    @State private var displayName: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var notificationsGranted = false
    @State private var screenTimeGranted = false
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
            artwork: .welcome
        ),
        OnboardingSlide(
            id: 1,
            eyebrow: "STEP 2 OF 6",
            title: "Documents That Feel Alive",
            subtitle: "Pair custom wallpapers, editorial typography, multi-card page breaks, and washi or doodle separators in seconds.",
            artwork: .documents
        ),
        OnboardingSlide(
            id: 2,
            eyebrow: "STEP 3 OF 6",
            title: "Zero-Knowledge Locked Notes",
            subtitle: "Lock private notes with a 4- or 6-digit PIN. Encrypted on-device with AES-256-GCM so nobody — not even the database — can read them.",
            artwork: .vaultLock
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
            eyebrow: "STEP 1 OF 5",
            title: "Welcome to Rowe",
            subtitle: "A calm, tactile workspace for crafted documents, daily planning, and effortless speed — built native for Apple devices.",
            artwork: .welcome
        ),
        OnboardingSlide(
            id: 1,
            eyebrow: "STEP 2 OF 5",
            title: "Documents That Feel Alive",
            subtitle: "Pair custom wallpapers, editorial typography, multi-card page breaks, and washi or doodle separators in seconds.",
            artwork: .documents
        ),
        OnboardingSlide(
            id: 2,
            eyebrow: "STEP 3 OF 5",
            title: "Zero-Knowledge Locked Notes",
            subtitle: "Lock private notes with a 4- or 6-digit PIN. Encrypted on-device with AES-256-GCM so nobody — not even the database — can read them.",
            artwork: .vaultLock
        ),
        OnboardingSlide(
            id: 3,
            eyebrow: "STEP 4 OF 5",
            title: "Adaptive Focus & Permissions",
            subtitle: "Rowe learns your scroll rhythm and offers a quick task before long sessions — never blocking apps, and keeping everything private on-device.",
            artwork: .focusPermissions
        ),
        OnboardingSlide(
            id: 4,
            eyebrow: "STEP 5 OF 5",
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
    #else
    private var isCraftImportStep: Bool { false }
    #endif
    private var isAuthStep: Bool { step == slides.count - 1 }

    private var nativeSurfaceBackground: Color {
        #if os(macOS)
        return Color(nsColor: .windowBackgroundColor)
        #else
        return Color(uiColor: .systemBackground)
        #endif
    }

    public var body: some View {
        ZStack {
            nativeSurfaceBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    if step > 0 {
                        Button {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                                step -= 1
                            }
                        } label: {
                            HStack(spacing: 4) {
                                RoweIcon("chevron.left", size: 11, weight: .semibold)
                                Text("Back")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Text(currentSlide.eyebrow)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())

                    Spacer()

                    Button(isAuthStep ? "Offline" : "Skip") {
                        finishOnboarding()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)

                Spacer(minLength: 8)

                if isAuthStep {
                    integratedAuthSlide
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else if isCraftImportStep {
                    #if os(macOS)
                    MacCraftImportOnboardingStep(store: store) {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                            step += 1
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    #endif
                } else if isPermissionsStep {
                    permissionsSlideContent
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    introSlideContent
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                Spacer(minLength: 10)

                HStack(spacing: 8) {
                    ForEach(slides) { s in
                        Capsule()
                            .fill(step == s.id ? Color.primary : Color.primary.opacity(0.22))
                            .frame(width: step == s.id ? 24 : 7, height: 7)
                            .onTapGesture {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                                    step = s.id
                                }
                            }
                    }
                }
                .animation(.spring(response: 0.34, dampingFraction: 0.8), value: step)
                .padding(.bottom, 20)

                if !isAuthStep {
                    Button {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                            step += 1
                        }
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
            .scaleEffect(appeared ? 1 : 0.96)
            .blur(radius: appeared ? 0 : 8)
            .onAppear {
                if displayName.isEmpty && store.space.authorName != "Owner" {
                    displayName = store.space.authorName
                }
                if email.isEmpty { email = store.space.email }
                store.authErrorMessage = nil
                refreshPermissions()
                withAnimation(.spring(response: 0.52, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshPermissions()
            }
            #endif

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

    private var introSlideContent: some View {
        VStack(spacing: 22) {
            ZStack {
                RoweGlassGlowArtworkView(kind: currentSlide.artwork, size: 132, speed: 0.74, glow: 1.18)
                    .id("art-\(step)")
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            .frame(height: 175)

            VStack(spacing: 12) {
                Text(currentSlide.title)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .contentTransition(.numericText())

                Text(currentSlide.subtitle)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 380)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 28)
        }
    }

    private var permissionsSlideContent: some View {
        VStack(spacing: 22) {
            ZStack {
                RoweGlassGlowArtworkView(kind: .focusPermissions, size: 132, speed: 0.74, glow: 1.18)
                    .id("art-\(step)")
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            .frame(height: 175)

            VStack(spacing: 12) {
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
            }
            .padding(.horizontal, 28)

            VStack(spacing: 10) {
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

                #if os(macOS)
                if !screenTimeGranted {
                    Text("Toggle Rowe on under Privacy & Security → Full Disk Access (click + if not listed).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                #endif
            }
            .padding(.top, 4)
        }
        .onAppear { refreshPermissions() }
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

    private func refreshPermissions() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            await MainActor.run {
                notificationsGranted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            }
        }
        #if os(macOS)
        let dbPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Knowledge/knowledgeC.db").path
        screenTimeGranted = FileManager.default.isReadableFile(atPath: dbPath)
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
        VStack(spacing: 18) {
            RoweGlassGlowArtworkView(kind: .syncOrbit, size: 84, speed: 0.72, glow: 1.08)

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
