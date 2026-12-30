import AVFoundation
import Foundation
import Observation
import RoweCore
import SwiftUI

// MARK: - Cross-Platform Voice Recorder & Playable Audio Block Engine (iOS + macOS)

public struct RecordedVoiceClip: Sendable {
    public let base64: String
    public let durationSeconds: Double
    public let waveformSamples: [Double]
}

@MainActor
@Observable
public final class RoweAudioRecorder {
    public var isRecording: Bool = false
    public var isPaused: Bool = false
    public var elapsedSeconds: Double = 0
    public var liveLevels: [Double] = Array(repeating: 0.14, count: 44)
    public var errorMessage: String?

    public private(set) var isEncoding = false
    private var permissionTask: Task<Void, Never>?
    private var stoppedDuration = 0.0
    private weak var workspace: WorkspaceStore?
    private var origin: VoiceCaptureDestination?
    private var editor: VoiceCaptureDestination?
    private var lease = RoweCaptureLease()
    private var canAccessDraft: Bool {
        guard lease.attached, let workspace, let origin, let editor,
              workspace.voiceDestination(for: editor.documentID) == editor else { return false }
        return workspace.mayRecoverVoice(origin)
    }
    public var recoveryURL: URL? { !isRecording && !isEncoding && canAccessDraft ? recordingURL : nil }
    public var canRetrySave: Bool { recoveryURL != nil && origin?.documentID == editor?.documentID }
    private let audioOwner = UUID()
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var meterTask: Task<Void, Never>?
    private var capturedSamples: [Double] = []

    public init() {}

    func enter(store: WorkspaceStore, target: VoiceCaptureDestination) {
        guard store.voiceDestination(for: target.documentID) == target else { return }
        lease.enter(); workspace = store; editor = target
        guard !isEncoding, recordingURL == nil else { return }
        if let draft = RoweVoiceRecovery.shared.claim(store: store, editor: target) {
            origin = draft.target; recordingURL = draft.url
            stoppedDuration = draft.seconds; capturedSamples = draft.samples
            errorMessage = "An unsaved recording is available. Export it before quitting Rowe, or retry in the original note."
            return
        }
        origin = target
        errorMessage = nil
        permissionTask?.cancel()
        permissionTask = Task { @MainActor in
            let granted = await requestMicrophonePermission()
            guard !Task.isCancelled, self.lease.attached, store.voiceDestination(for: target.documentID) == target else { return }
            guard granted else {
                self.errorMessage = "Microphone access is required to record voice notes."
                return
            }
            self.beginRecordingSession()
        }
    }

    public func togglePause() {
        guard let rec = recorder else { return }
        if isPaused {
            guard rec.record() else {
                errorMessage = "Could not resume recording."
                return
            }
            isPaused = false
            startMetering()
        } else {
            rec.pause()
            isPaused = true
            meterTask?.cancel()
            meterTask = nil
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        return await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { ok in
                cont.resume(returning: ok)
            }
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    cont.resume(returning: ok)
                }
            }
        default:
            return false
        }
        #endif
    }

    private func beginRecordingSession() {
        #if os(iOS)
        do {
            try RoweAudioSessionOwners.shared.acquire(audioOwner, mode: .capture)
        } catch {
            errorMessage = "Could not configure audio session."
            return
        }
        defer {
            // prepareToRecord(), file protection, or record() can fail after activation.
            if recorder == nil { RoweAudioSessionOwners.shared.release(audioOwner) }
        }
        #endif

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rowe-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 24000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: tmpURL, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.prepareToRecord() else { throw CocoaError(.fileWriteUnknown) }
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.complete
            #endif
            try FileManager.default.setAttributes(attributes, ofItemAtPath: tmpURL.path)
            guard rec.record() else {
                try? FileManager.default.removeItem(at: tmpURL)
                errorMessage = "Could not start recording."
                return
            }
            self.recorder = rec
            self.recordingURL = tmpURL
            self.stoppedDuration = 0
            self.elapsedSeconds = 0
            self.capturedSamples = []
            self.liveLevels = Array(repeating: 0.14, count: 44)
            self.isRecording = true
            self.isPaused = false

            startMetering()
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            errorMessage = "Audio recorder failed: \(error.localizedDescription)"
        }
    }

    private func startMetering() {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 125_000_000)
                guard !Task.isCancelled, let self, let r = self.recorder else { break }
                if self.isPaused { break }
                guard r.isRecording else { break }
                r.updateMeters()
                self.elapsedSeconds = r.currentTime
                let db = r.averagePower(forChannel: 0)
                let norm = max(0.08, min(1.0, Double((db + 50.0) / 50.0)))
                self.capturedSamples.append(norm)
                self.liveLevels.append(norm)
                if self.liveLevels.count > 44 {
                    self.liveLevels.removeFirst(self.liveLevels.count - 44)
                }
            }
        }
    }

    /// Keep the only source file until the editor has accepted the clip. A failed
    /// read is retryable; leaving the UI while Stop is running does not cancel an accepted save.
    func finish(retry: Bool = false, deliver: @MainActor @Sendable (RecordedVoiceClip, VoiceCaptureDestination) -> Bool) async {
        guard lease.attached, !isEncoding, let url = recordingURL, let store = workspace, let origin, let editor else { return }
        let bound: VoiceCaptureDestination
        if retry {
            guard let renewed = store.renewVoiceDestination(origin, editorID: editor.documentID) else { return }
            bound = renewed
        } else { bound = origin }
        let generation = lease.generation
        errorMessage = nil; isEncoding = true
        defer { isEncoding = false }
        stopCapture()
        let samples = capturedSamples, seconds = max(0.4, stoppedDuration)
        do {
            let clip = try await Task.detached(priority: .userInitiated) {
                let encoded = try RoweVoiceTransport.encodeCapture(at: url)
                return RecordedVoiceClip(base64: encoded, durationSeconds: seconds,
                    waveformSamples: Self.resampleWaveform(samples, targetCount: 40))
            }.value
            let accepted = lease.accept(generation, original: url) {
                workspace === store && store.voiceDestination(for: editor.documentID) == editor
                    && store.mayRecoverVoice(bound) && deliver(clip, bound)
            }
            guard accepted else { failedDelivery(); return }
            recordingURL = nil
        } catch { failedDelivery() }
    }

    private func failedDelivery() {
        errorMessage = "Recording not inserted. Retry in the original note or export the audio before quitting Rowe."
        if !lease.attached || !canAccessDraft { handOff() }
    }

    private func stopCapture() {
        if let recorder {
            stoppedDuration = max(elapsedSeconds, recorder.currentTime)
            meterTask?.cancel(); meterTask = nil
            recorder.stop(); self.recorder = nil
            isRecording = false; isPaused = false
            #if os(iOS)
            RoweAudioSessionOwners.shared.release(audioOwner)
            #endif
        }
    }

    private func handOff() {
        guard let workspace, let origin, let file = recordingURL else { return }
        RoweVoiceRecovery.shared.retain(.init(store: workspace, target: origin, url: file,
                                             seconds: stoppedDuration, samples: capturedSamples))
        recordingURL = nil
    }

    public func leaveView() {
        lease.leave(); permissionTask?.cancel()
        // The suspended encoder will notice the invalid generation and hand off the
        // same file. Never offer an in-flight file to a second recorder.
        if !isEncoding { stopCapture(); handOff() }
    }

    public func cancel() {
        guard !isEncoding else { return }
        permissionTask?.cancel()
        if recordingURL != nil && !canAccessDraft { stopCapture(); handOff(); return }
        stopCapture()
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
    }

    nonisolated private static func resampleWaveform(_ samples: [Double], targetCount: Int) -> [Double] {
        guard !samples.isEmpty else {
            return (0..<targetCount).map { idx in
                0.22 + 0.35 * abs(sin(Double(idx) * 0.45))
            }
        }
        if samples.count <= targetCount {
            return samples + Array(repeating: 0.14, count: max(0, targetCount - samples.count))
        }
        var out: [Double] = []
        out.reserveCapacity(targetCount)
        let stride = Double(samples.count) / Double(targetCount)
        for i in 0..<targetCount {
            let start = Int(Double(i) * stride)
            let end = min(samples.count, max(start + 1, Int(Double(i + 1) * stride)))
            let slice = samples[start..<end]
            let avg = slice.reduce(0, +) / Double(slice.count)
            out.append(max(0.10, min(1.0, avg)))
        }
        return out
    }
}

@MainActor
@Observable
public final class RoweAudioPlaybackManager {
    public static let shared = RoweAudioPlaybackManager()

    public var activeBlockId: String? = nil
    public var isPlaying: Bool = false
    public var currentTime: Double = 0
    public var duration: Double = 0

    public private(set) var isPreparing = false
    public private(set) var failedBlockId: String?
    private let worker = RoweVoiceTransport()
    private var epoch: UInt64 = 0
    private var revision: UInt64 = 0
    private var seekRevision: UInt64 = 0
    private var wantsToPlay = false
    private var pendingSeek: Double?
    private var prepareTask: Task<Void, Never>?
    private var command: Task<Void, Never>?
    private var seekTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?

    private init() {}

    public func togglePlayback(blockId: String, audioBase64: String, fallbackDuration: Double) {
        if activeBlockId == blockId {
            if isPreparing { stop() } else { setPlaying(!wantsToPlay) }
            return
        }
        stop()
        epoch &+= 1
        let id = epoch
        activeBlockId = blockId
        duration = fallbackDuration.isFinite ? max(0, fallbackDuration) : 0
        isPreparing = true
        prepareTask = Task { [weak self, worker] in
            do {
                let value = try await worker.prepare(audioBase64, epoch: id)
                guard !Task.isCancelled, let self, self.epoch == id else { return }
                self.duration = value.duration
                self.isPreparing = false
                if let pending = self.pendingSeek {
                    self.seek(blockId: blockId, fraction: pending)
                }
                self.setPlaying(true)
            } catch {
                guard !Task.isCancelled, let self, self.epoch == id else { return }
                self.stop()
                self.failedBlockId = blockId
            }
        }
    }

    private func setPlaying(_ play: Bool) {
        let id = epoch
        revision &+= 1
        let order = revision
        wantsToPlay = play
        command?.cancel()
        progressTask?.cancel()
        command = Task { [weak self, worker] in
            let state = await worker.setPlaying(play, epoch: id, revision: order)
            guard !Task.isCancelled, let self, self.epoch == id, self.revision == order else { return }
            guard let state else {
                let failed = self.activeBlockId; self.stop(); self.failedBlockId = failed
                return
            }
            self.isPlaying = state.playing
            self.wantsToPlay = state.playing
            if self.pendingSeek == nil { self.currentTime = state.elapsed }
            if state.playing { self.startProgressLoop(id: id) }
        }
    }

    public func seek(blockId: String, fraction: Double) {
        guard activeBlockId == blockId, fraction.isFinite else { return }
        let value = max(0, min(1, fraction))
        pendingSeek = value
        currentTime = value * duration
        guard !isPreparing else { return }
        let id = epoch
        seekRevision &+= 1
        let order = seekRevision
        seekTask?.cancel()
        seekTask = Task { [weak self, worker] in
            let state = await worker.seek(value, epoch: id, revision: order)
            guard !Task.isCancelled, let self, self.epoch == id, self.seekRevision == order else { return }
            self.pendingSeek = nil
            if let state { self.currentTime = state.elapsed }
        }
    }

    public func stop() {
        epoch &+= 1
        let cutoff = epoch
        prepareTask?.cancel(); prepareTask = nil
        command?.cancel(); command = nil
        seekTask?.cancel(); seekTask = nil
        progressTask?.cancel(); progressTask = nil
        Task { [worker] in await worker.stop(through: cutoff) }
        activeBlockId = nil; failedBlockId = nil
        isPreparing = false; isPlaying = false; wantsToPlay = false
        currentTime = 0; duration = 0; pendingSeek = nil
    }

    private func startProgressLoop(id: UInt64) {
        progressTask?.cancel()
        progressTask = Task { [weak self, worker] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                let state = await worker.state(epoch: id)
                guard !Task.isCancelled, let self, let state, self.epoch == id else { return }
                if self.pendingSeek == nil { self.currentTime = state.elapsed }
                if !state.playing { self.isPlaying = false; self.wantsToPlay = false; return }
            }
        }
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? min(315_360_000, max(0, seconds.rounded())) : 0)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - Editorial Light-Flare Capsule Audio Card (Full-Width Adaptive Light & Dark Mode)

public struct RoweVoiceBlockCard: View {
    public let blockId: String
    public let title: String
    public let audioBase64: String?
    public let durationSeconds: Double
    public let waveformSamples: [Double]
    public let inkColor: Color
    public var onDelete: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    private let playback = RoweAudioPlaybackManager.shared

    public init(
        blockId: String,
        title: String,
        audioBase64: String?,
        durationSeconds: Double,
        waveformSamples: [Double],
        inkColor: Color = .primary,
        onDelete: (() -> Void)? = nil
    ) {
        self.blockId = blockId
        self.title = title
        self.audioBase64 = audioBase64
        self.durationSeconds = durationSeconds
        self.waveformSamples = waveformSamples
        self.inkColor = inkColor
        self.onDelete = onDelete
    }

    private var isDark: Bool { colorScheme == .dark }
    private var isThisActive: Bool { playback.activeBlockId == blockId }
    private var isThisPlaying: Bool { isThisActive && playback.isPlaying }

    private var effectiveSamples: [Double] {
        if !waveformSamples.isEmpty { return waveformSamples.count <= 64 ? waveformSamples : (0..<64).map { waveformSamples[$0 * (waveformSamples.count - 1) / 63] } }
        return (0..<36).map { idx in 0.22 + 0.56 * abs(sin(Double(idx) * 0.48 + 0.3)) }
    }

    private var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? "VOICE NOTE" : trimmed).uppercased()
    }

    private var preparing: Bool { isThisActive && playback.isPreparing }
    private func toggleClip() {
        guard let audioBase64, !audioBase64.isEmpty else { return }
        playback.togglePlayback(blockId: blockId, audioBase64: audioBase64, fallbackDuration: durationSeconds)
    }

    private var capsuleBaseColor: Color {
        isDark ? Color(red: 0.085, green: 0.09, blue: 0.105) : Color.white
    }

    private var primaryTextColor: Color {
        isDark ? Color.white : Color(red: 0.09, green: 0.095, blue: 0.11)
    }

    private var secondaryTextColor: Color {
        isDark ? Color.white.opacity(0.46) : Color.black.opacity(0.42)
    }

    private var equalizerTint: Color {
        if isDark {
            return isThisPlaying ? Color(red: 0.18, green: 0.86, blue: 0.64) : Color(red: 0.18, green: 0.86, blue: 0.64).opacity(0.72)
        } else {
            return isThisPlaying ? Color(red: 0.82, green: 0.56, blue: 0.28) : Color(red: 0.78, green: 0.58, blue: 0.34).opacity(0.75)
        }
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            capsuleBaseColor
                .contentShape(Capsule())
                .onTapGesture(perform: toggleClip)
                .accessibilityHidden(true)

            // Isolated + GPU-rasterized flare backdrop so 8 Hz playhead ticks never re-run offscreen blurs.
            RoweAudioCardFlareBackdrop(isDark: isDark)
                .equatable()
                .allowsHitTesting(false)

            // Isolated bottom progress hairline observes `playback.currentTime` without invalidating parent blur/layout.
            if isThisActive {
                RoweAudioProgressHairline(
                    playback: playback,
                    primaryTextColor: primaryTextColor,
                    equalizerTint: equalizerTint
                )
                .allowsHitTesting(false)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3.5) {
                    Text(displayTitle)
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .tracking(0.35)
                        .foregroundStyle(primaryTextColor)
                        .lineLimit(1)

                    RoweAudioSubtitleLabel(
                        blockId: blockId,
                        isActive: isThisActive,
                        preparing: preparing,
                        durationSeconds: durationSeconds,
                        playback: playback,
                        secondaryTextColor: secondaryTextColor
                    )
                }
                .layoutPriority(1)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggleClip)

                #if os(macOS)
                // Single-Canvas scrubbable hairline waveform (1 view instead of 64 Capsule views)
                // isolated so 8 Hz playback ticks only repaint the waveform canvas.
                RoweAudioWaveformCanvas(
                    blockId: blockId,
                    isActive: isThisActive,
                    isDark: isDark,
                    bars: effectiveSamples,
                    audioBase64: audioBase64,
                    durationSeconds: durationSeconds,
                    playback: playback,
                    primaryTextColor: primaryTextColor,
                    equalizerTint: equalizerTint
                )
                .frame(height: 26)
                .padding(.horizontal, 6)
                #else
                Spacer(minLength: 12)
                #endif

                Button {
                    guard let b64 = audioBase64, !b64.isEmpty else { return }
                    playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
                } label: {
                    ZStack {
                        Circle()
                            .fill(isDark ? Color.black.opacity(0.45) : Color.white.opacity(0.82))
                            .overlay(
                                Circle()
                                    .strokeBorder(primaryTextColor.opacity(isDark ? 0.24 : 0.12), lineWidth: 0.85)
                            )
                            .frame(width: 38, height: 38)
                        RoweIcon(preparing ? "xmark" : isThisPlaying ? "pause.fill" : "play.fill", size: 13, weight: .bold)
                            .foregroundStyle(primaryTextColor)
                            .offset(x: isThisPlaying ? 0 : 1)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preparing ? "Cancel audio loading" : isThisPlaying ? "Pause voice note" : "Play voice note")
            }
            .padding(.leading, 24)
            .padding(.trailing, 16)
            .padding(.vertical, 14)
        }
        #if os(macOS)
        .frame(maxWidth: 560, minHeight: 72, maxHeight: 76)
        #else
        .frame(maxWidth: .infinity, minHeight: 66, maxHeight: 70)
        #endif
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06),
                    lineWidth: 0.8
                )
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.34 : 0.08),
            radius: isDark ? 14 : 12,
            y: isDark ? 6 : 5
        )
        .contentShape(Capsule())

        .contextMenu {
            Button {
                guard let b64 = audioBase64, !b64.isEmpty else { return }
                playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
            } label: {
                RoweFunctionalLabel(Text(preparing ? "Cancel loading" : isThisPlaying ? "Pause" : "Play"),
                                    symbol: preparing ? "xmark" : isThisPlaying ? "pause.fill" : "play.fill")
            }
            if let onDelete {
                Button(role: .destructive) {
                    if isThisActive { playback.stop() }
                    onDelete()
                } label: {
                    RoweFunctionalLabel(Text("Delete Voice Note"), symbol: "trash")
                }
            }
        }
    }
}

private struct RoweAudioProgressHairline: View {
    let playback: RoweAudioPlaybackManager
    let primaryTextColor: Color
    let equalizerTint: Color

    private var progress: Double {
        guard playback.duration > 0 else { return 0 }
        return max(0, min(1, playback.currentTime / playback.duration))
    }

    var body: some View {
        GeometryReader { geo in
            VStack {
                Spacer()
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(primaryTextColor.opacity(0.08))
                        .frame(height: 2.5)
                    Rectangle()
                        .fill(equalizerTint)
                        .frame(width: max(0, geo.size.width * progress), height: 2.5)
                }
            }
        }
    }
}

private struct RoweAudioSubtitleLabel: View {
    let blockId: String
    let isActive: Bool
    let preparing: Bool
    let durationSeconds: Double
    let playback: RoweAudioPlaybackManager
    let secondaryTextColor: Color

    private var subtitleText: String {
        if preparing { return "Preparing audio…" }
        if playback.failedBlockId == blockId { return "Couldn’t play · Retry" }
        if isActive {
            return "\(RoweAudioPlaybackManager.formatDuration(playback.currentTime)) / \(RoweAudioPlaybackManager.formatDuration(playback.duration))"
        }
        return "AUDIO · \(RoweAudioPlaybackManager.formatDuration(durationSeconds))"
    }

    var body: some View {
        Text(subtitleText)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .tracking(0.4)
            .foregroundStyle(secondaryTextColor)
    }
}

#if os(macOS)
private struct RoweAudioWaveformCanvas: View {
    let blockId: String
    let isActive: Bool
    let isDark: Bool
    let bars: [Double]
    let audioBase64: String?
    let durationSeconds: Double
    let playback: RoweAudioPlaybackManager
    let primaryTextColor: Color
    let equalizerTint: Color

    private var progress: Double {
        guard isActive, playback.duration > 0 else { return 0 }
        return max(0, min(1, playback.currentTime / playback.duration))
    }

    var body: some View {
        GeometryReader { geo in
            let currentProgress = progress
            Canvas { ctx, sz in
                let count = bars.count
                guard count > 0, sz.width > 0, sz.height > 0 else { return }
                let spacing: CGFloat = 2.5
                let barWidth = max(1.5, (sz.width - spacing * CGFloat(max(0, count - 1))) / CGFloat(count))
                let unplayedColor = primaryTextColor.opacity(isDark ? 0.24 : 0.16)
                for idx in 0..<count {
                    let frac = Double(idx) / Double(max(1, count - 1))
                    let h = max(4, CGFloat(bars[idx]) * sz.height)
                    let x = CGFloat(idx) * (barWidth + spacing)
                    let y = (sz.height - h) * 0.5
                    let rect = CGRect(x: x, y: y, width: barWidth, height: h)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth * 0.5)
                    let isPlayed = isActive && frac <= currentProgress
                    ctx.fill(path, with: .color(isPlayed ? equalizerTint : unplayedColor))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard geo.size.width > 0 else { return }
                        if !isActive, let b64 = audioBase64, !b64.isEmpty {
                            playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
                        }
                        let frac = Double(val.location.x / geo.size.width)
                        playback.seek(blockId: blockId, fraction: frac)
                    }
            )
        }
    }
}
#endif

private struct RoweAudioCardFlareBackdrop: View, Equatable {
    let isDark: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if isDark {
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color(red: 1.0, green: 0.84, blue: 0.52).opacity(0.45),
                                    Color.white.opacity(0.92),
                                    Color(red: 0.56, green: 0.82, blue: 1.0).opacity(0.55)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: w * 0.52, height: h * 0.42)
                        .rotationEffect(.degrees(-8))
                        .offset(x: w * 0.36, y: -h * 0.28)
                        .blur(radius: 10)

                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color(red: 0.32, green: 0.62, blue: 1.0).opacity(0.65),
                                    Color.white.opacity(0.95)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: w * 0.40, height: h * 0.48)
                        .rotationEffect(.degrees(14))
                        .offset(x: w * 0.40, y: h * 0.34)
                        .blur(radius: 11)
                } else {
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color(red: 0.94, green: 0.80, blue: 0.62).opacity(0.58),
                                    Color(red: 0.87, green: 0.86, blue: 0.72).opacity(0.52)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: w * 0.60, height: h * 1.15)
                        .rotationEffect(.degrees(-6))
                        .offset(x: w * 0.32, y: -h * 0.08)
                        .blur(radius: 14)

                    Ellipse()
                        .fill(Color.white.opacity(0.75))
                        .frame(width: w * 0.40, height: h * 0.36)
                        .rotationEffect(.degrees(-10))
                        .offset(x: w * 0.26, y: h * 0.08)
                        .blur(radius: 9)
                }
            }
            .frame(width: w, height: h)
        }
        .drawingGroup()
    }
}

// MARK: - Live Horizontal Liquid Glass Capsule Voice Recorder Pill

private struct RoweVoiceGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule())
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: 16, y: 6)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.09),
                        lineWidth: 0.85
                    )
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: 14, y: 5)
    }
}

public struct RoweCompactVoiceRecorderView: View {
    public var reduceMotion: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    public var onSave: @MainActor @Sendable (RecordedVoiceClip, VoiceCaptureDestination) -> Bool
    public let store: WorkspaceStore
    public let target: VoiceCaptureDestination
    public var onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var recorder = RoweAudioRecorder()

    public init(store: WorkspaceStore, target: VoiceCaptureDestination, reduceMotion: Bool = false, onSave: @escaping @MainActor @Sendable (RecordedVoiceClip, VoiceCaptureDestination) -> Bool, onCancel: @escaping () -> Void) {
        self.store = store; self.target = target
        self.reduceMotion = reduceMotion
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var isDark: Bool { colorScheme == .dark }

    private var inkPrimary: Color {
        isDark ? Color.white : Color(red: 0.10, green: 0.105, blue: 0.12)
    }

    public var body: some View {
        VStack(spacing: 8) {
            if let err = recorder.errorMessage {
                HStack(spacing: 10) {
                    RoweIcon("mic.slash.fill", size: 15)
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(inkPrimary)
                    Spacer()
                    if let url = recorder.recoveryURL { ShareLink(item: url) { Text("Export") } }
                    if recorder.canRetrySave {
                        Button("Retry") { Task { await recorder.finish(retry: true, deliver: onSave) } }
                    }
                    Button(recorder.recoveryURL != nil ? "Discard" : "Close") {
                        recorder.cancel()
                        onCancel()
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .modifier(RoweVoiceGlassCapsuleModifier())
            } else {
                HStack(spacing: 10) {
                    // Red concentric Live indicator + monospaced timer
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(recorder.isPaused ? Color.secondary.opacity(0.35) : Color.red)
                                .frame(width: 14, height: 14)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 4.5, height: 4.5)
                        }
                        Text(recorder.isEncoding ? "Saving" : recorder.isPaused ? "Paused" : "Live")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(inkPrimary)
                        Text(RoweAudioPlaybackManager.formatDuration(recorder.elapsedSeconds))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(inkPrimary.opacity(0.58))
                    }
                    .fixedSize()

                    // High-density fine vertical waveform with soft edge fade
                    HStack(alignment: .center, spacing: 2) {
                        let levels = (systemReduceMotion || reduceMotion) ? Array(repeating: 0.3, count: 44) : recorder.liveLevels
                        ForEach(Array(levels.enumerated()), id: \.offset) { idx, lvl in
                            let centerDist = abs(Double(idx) / Double(max(1, levels.count - 1)) - 0.5) * 2.0
                            let edgeFade = max(0.18, 1.0 - pow(centerDist, 1.6) * 0.82)
                            let barHeight = max(3, CGFloat(lvl) * 24 * CGFloat(0.45 + 0.55 * edgeFade))
                            Capsule()
                                .fill(inkPrimary.opacity(edgeFade * (recorder.isPaused ? 0.35 : 0.90)))
                                .frame(width: 1.6, height: barHeight)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)


                    // Pause / Resume circle button
                    Button {
                        recorder.togglePause()
                    } label: {
                        RoweIcon(recorder.isPaused ? "play.fill" : "pause.fill", size: 11.5, weight: .bold)
                            .foregroundStyle(inkPrimary)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.75))
                            )
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(recorder.isPaused ? "Resume recording" : "Pause recording")

                    // Solid Stop & Insert pill
                    Button {
                        Task { await recorder.finish(deliver: onSave) }
                    } label: {
                        HStack(spacing: 5) {
                            RoweIcon("stop.fill", size: 9, weight: .bold)
                                .foregroundStyle(isDark ? Color.black : Color.white)
                                .accessibilityHidden(true)
                            Text("Stop")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isDark ? Color.black : Color.white)
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                        .background(
                            Capsule()
                                .fill(isDark ? Color.white : Color(red: 0.13, green: 0.135, blue: 0.15))
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop and insert voice note")
                    .disabled(!recorder.isRecording)
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 8)
                .modifier(RoweVoiceGlassCapsuleModifier())
            }

            HStack(spacing: 12) {
                Text("Live preview — Playable card inserted on Stop")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Button("Discard") {
                    guard !recorder.isEncoding else { return }
                    recorder.cancel()
                    onCancel()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        #if os(macOS)
        .frame(minWidth: 380, maxWidth: 460)
        #else
        .frame(minWidth: 316, maxWidth: 368)
        #endif
        .onAppear {
            recorder.enter(store: store, target: target)
        }
        .interactiveDismissDisabled(recorder.isEncoding || recorder.canRetrySave)
        .onDisappear { recorder.leaveView() }
    }
}
