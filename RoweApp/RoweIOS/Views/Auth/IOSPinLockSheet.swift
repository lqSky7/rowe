import DistortionWavesKit
import SwiftUI
import RoweCore

struct IOSPinLockSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let request: PinPromptRequest
    var onDismiss: () -> Void

    @State private var pinLength: Int = 6
    @State private var enteredPin: String = ""
    @State private var firstSetupPin: String? = nil
    @State private var verifiedCurrentPin: String? = nil
    @State private var errorMessage: String? = nil
    @State private var shakePhase: CGFloat = 0
    @State private var showErrorFlash = false
    @State private var isUnlockedSuccess = false
    @State private var waveRevealed = false
    @State private var isProcessing = false
    @State private var lockIconFrame: CGRect = .zero
    @State private var wavePressure = DistortionWavePressure()
    @State private var didDismiss = false

    private var titleText: String {
        switch request {
        case .setupPin: return firstSetupPin == nil ? "Create Lock PIN" : "Confirm Lock PIN"
        case .unlockDocument(let docId):
            let locked = store.documents.first(where: { $0.id == docId })?.isLocked ?? true
            return locked ? "Unlock Note" : "Enter PIN to Lock"
        case .changePin:
            if verifiedCurrentPin == nil { return "Current PIN" }
            return firstSetupPin == nil ? "New PIN" : "Confirm New PIN"
        }
    }

    private var subtitleText: String {
        switch request {
        case .setupPin:
            return firstSetupPin == nil ? "Encrypts locked notes on-device before syncing." : "Re-enter your PIN to confirm."
        case .unlockDocument(let docId):
            let locked = store.documents.first(where: { $0.id == docId })?.isLocked ?? true
            return locked ? "Enter your vault PIN to view this note." : "Enter your vault PIN to lock this note."
        case .changePin:
            if verifiedCurrentPin == nil { return "Verify your existing vault PIN first." }
            return firstSetupPin == nil ? "Choose your new vault PIN." : "Re-enter your new PIN to confirm."
        }
    }

    private var canToggleLength: Bool {
        if case .setupPin = request { return firstSetupPin == nil }
        if case .changePin = request { return verifiedCurrentPin != nil && firstSetupPin == nil }
        return false
    }

    private var unlockWaveStyle: DistortionWaveStyle {
        var style = DistortionWaveStyle.center
        style.palette = .green
        style.cornerRadius = 28
        style.anticipation = 0.22
        style.travel = 1.05
        style.rimFade = 1.05
        style.hairlineFade = 1.15
        style.pressureResponse = 1.0
        return style
    }

    private var successHeadline: String {
        switch request {
        case .setupPin:
            return "Vault PIN Created"
        case .changePin:
            return "Vault PIN Updated"
        case .unlockDocument(let docId):
            let locked = store.documents.first(where: { $0.id == docId })?.isLocked ?? true
            return locked ? "Note Locked" : "Note Unlocked"
        }
    }

    var body: some View {
        ZStack {
            pinEntryBody
                .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                .distortionWavePressure(wavePressure)

            if isUnlockedSuccess {
                DistortionWave(
                    isRevealed: waveRevealed,
                    source: lockIconFrame,
                    pressure: wavePressure,
                    style: unlockWaveStyle,
                    onLaunch: { _ in
                        IOSHaptics.shared.taskComplete()
                    },
                    onFinish: {
                        finishDismiss()
                    }
                ) {
                    Color(uiColor: .systemBackground)
                } revealed: {
                    unlockedReceiptBody
                        .background(Color(uiColor: .systemBackground))
                }
                .ignoresSafeArea()
                .onAppear {
                    DispatchQueue.main.async {
                        waveRevealed = true
                    }
                }
                .transition(.opacity)
            }
        }
        .coordinateSpace(name: "pinWaveSpace")
        .onAppear {
            let targetLength: Int? = {
                if case .unlockDocument(let id) = request, let length = store.offlinePinLength(for: id) { return length }
                return store.vaultEnvelope?.pinLength
            }()
            if let len = targetLength, len == 4 || len == 6 {
                pinLength = len
            }
        }
    }

    private var unlockedReceiptBody: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack(alignment: .bottomTrailing) {
                RoweIsometricArtwork(
                    kind: .vaultLock,
                    size: 118,
                    isPaused: store.settings.reduceAnimations
                )
                RoweIcon("checkmark.circle.fill", size: 26, weight: .semibold)
                    .foregroundStyle(.green)
                    .background(Circle().fill(Color(uiColor: .systemBackground)).padding(2))
                    .offset(x: -6, y: -6)
            }
            Text(successHeadline)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pinEntryBody: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack {
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    finishDismiss()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Spacer(minLength: 8)

            // Open 30° isometric animated vault lock hero (no enclosing card/bubble)
            ZStack(alignment: .bottomTrailing) {
                RoweIsometricArtwork(
                    kind: .vaultLock,
                    size: 118,
                    isPaused: store.settings.reduceAnimations
                )
                .scaleEffect(isUnlockedSuccess ? 1.06 : (showErrorFlash ? 0.96 : 1.0))
                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isUnlockedSuccess)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: showErrorFlash)

                if showErrorFlash {
                    RoweIcon("xmark.circle.fill", size: 24, weight: .semibold)
                        .foregroundStyle(.red)
                        .background(Circle().fill(Color(uiColor: .systemBackground)).padding(2))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .offset(x: -6, y: -6)
                }
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named("pinWaveSpace"))
            } action: { rect in
                if rect.width > 10 && rect.height > 10 {
                    lockIconFrame = rect
                }
            }

            VStack(spacing: 5) {
                Text(titleText)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())

                Text(errorMessage ?? subtitleText)
                    .font(.system(size: 13.5, weight: errorMessage != nil ? .medium : .regular))
                    .foregroundStyle(errorMessage != nil ? .red : .secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .animation(.easeInOut(duration: 0.16), value: errorMessage)
            }
            .padding(.top, 6)

            if canToggleLength {
                Picker("PIN Length", selection: $pinLength) {
                    Text("4-Digit").tag(4)
                    Text("6-Digit").tag(6)
                }
                .pickerStyle(.segmented)
                .frame(width: 204)
                .padding(.top, 14)
                .onChange(of: pinLength) { _, _ in enteredPin = "" }
            }

            // PIN dot indicators
            HStack(spacing: 18) {
                ForEach(0..<pinLength, id: \.self) { idx in
                    let filled = idx < enteredPin.count
                    Circle()
                        .fill(showErrorFlash ? Color.red : (isUnlockedSuccess ? Color.green : (filled ? Color.primary : Color.clear)))
                        .frame(width: 15, height: 15)
                        .overlay(
                            Circle().strokeBorder(
                                showErrorFlash ? Color.red : (isUnlockedSuccess ? Color.green : Color.primary.opacity(filled ? 1.0 : 0.28)),
                                lineWidth: 1.75
                            )
                        )
                        .scaleEffect(filled ? 1.2 : 1.0)
                        .animation(.spring(response: 0.22, dampingFraction: 0.62), value: filled)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 22)
            .modifier(IOSPinShake(animatableData: shakePhase))

            // Large circular tactile Liquid Glass keypad
            VStack(spacing: 16) {
                padRow(["1", "2", "3"])
                padRow(["4", "5", "6"])
                padRow(["7", "8", "9"])
                HStack(spacing: 24) {
                    Color.clear.frame(width: 82, height: 82)
                    padKey("0")
                    Button {
                        guard !enteredPin.isEmpty else { return }
                        IOSHaptics.shared.tap()
                        enteredPin.removeLast()
                    } label: {
                        RoweIcon("delete.left", size: 24, weight: .medium)
                            .foregroundStyle(enteredPin.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                            .frame(width: 82, height: 82)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Delete last digit")
                    .buttonStyle(RowePressScaleStyle())
                    .disabled(enteredPin.isEmpty || isProcessing)
                }
            }

            Spacer(minLength: 20)
        }
    }

    private func padRow(_ digits: [String]) -> some View {
        HStack(spacing: 24) {
            ForEach(digits, id: \.self) { padKey($0) }
        }
    }

    private func padKey(_ digit: String) -> some View {
        Button {
            guard !isProcessing, enteredPin.count < pinLength else { return }
            IOSHaptics.shared.tap()
            errorMessage = nil
            enteredPin.append(digit)
            if enteredPin.count == pinLength {
                handleComplete(enteredPin)
            }
        } label: {
            Text(digit)
                .font(.system(size: 30, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)
                .frame(width: 82, height: 82)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleStyle())
        .frame(width: 82, height: 82)
        .roweIOSGlass(in: Circle(), interactive: true)
        .disabled(isProcessing)
    }

    private func handleComplete(_ pin: String) {
        switch request {
        case .setupPin(let docId):
            if let first = firstSetupPin {
                if first == pin {
                    isProcessing = true
                    Task {
                        do {
                            try await store.setupVaultPin(pin, pinLength: pinLength, thenLockDocId: docId)
                            await MainActor.run { succeedAndClose() }
                        } catch {
                            await MainActor.run { isProcessing = false; fail("Could not save PIN") }
                        }
                    }
                } else {
                    firstSetupPin = nil
                    fail("PINs didn't match")
                }
            } else {
                withAnimation(IOSTheme.craftSpring()) { firstSetupPin = pin; enteredPin = "" }
            }

        case .unlockDocument(let docId):
            guard !isProcessing else { return }
            let generation = store.voiceOwnerGeneration
            isProcessing = true
            Task { @MainActor in
                do {
                    try await store.verifyPinAndUnlockForPresentation(docId: docId, pin: pin)
                    guard generation == store.voiceOwnerGeneration, store.pinPromptRequest?.id == request.id else { return }
                    succeedAndClose()
                } catch {
                    guard generation == store.voiceOwnerGeneration, store.pinPromptRequest?.id == request.id else { return }
                    isProcessing = false
                    if let until = store.pinLockoutUntil, until > Date() {
                        let secs = max(1, Int(ceil(until.timeIntervalSinceNow)))
                        fail("Too many attempts · wait \(secs)s")
                    } else if case NoteCryptoError.invalidPin = error {
                        fail("Incorrect PIN")
                    } else {
                        fail("Couldn’t open the document. Try again.")
                    }
                }
            }

        case .changePin:
            if verifiedCurrentPin == nil {
                guard let env = store.vaultEnvelope else {
                    fail("Incorrect current PIN")
                    return
                }
                isProcessing = true
                Task {
                    let ok = (try? await NoteCryptoService.unwrapVaultKeyAsync(pin: pin, envelope: env)) != nil
                    await MainActor.run {
                        isProcessing = false
                        if ok {
                            withAnimation(IOSTheme.craftSpring()) { verifiedCurrentPin = pin; enteredPin = "" }
                        } else {
                            fail("Incorrect current PIN")
                        }
                    }
                }
            } else if let first = firstSetupPin {
                if first == pin, let cur = verifiedCurrentPin {
                    isProcessing = true
                    Task {
                        do {
                            try await store.changeVaultPin(currentPin: cur, newPin: pin, pinLength: pinLength)
                            await MainActor.run { succeedAndClose() }
                        } catch {
                            await MainActor.run { isProcessing = false; fail("Update failed") }
                        }
                    }
                } else {
                    firstSetupPin = nil
                    fail("New PINs didn't match")
                }
            } else {
                withAnimation(IOSTheme.craftSpring()) { firstSetupPin = pin; enteredPin = "" }
            }
        }
    }

    private func fail(_ msg: String) {
        IOSHaptics.shared.errorBuzz()
        errorMessage = msg
        showErrorFlash = true
        withAnimation(.default) { shakePhase += 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
            enteredPin = ""
            showErrorFlash = false
        }
    }

    private func succeedAndClose() {
        isUnlockedSuccess = true
        // Safety fallback in case Reduce Motion or an interrupted wave skips onFinish
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.85) {
            finishDismiss()
        }
    }

    private func finishDismiss() {
        guard !didDismiss else { return }
        didDismiss = true
        onDismiss()
    }
}

private struct IOSPinShake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(animatableData * .pi * 4) * 10, y: 0))
    }
}
