import AVFoundation
import Foundation
import Observation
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

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var meterTask: Task<Void, Never>?
    private var capturedSamples: [Double] = []

    public init() {}

    public func startRecording() {
        errorMessage = nil
        Task { @MainActor in
            let granted = await requestMicrophonePermission()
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
            rec.record()
            isPaused = false
        } else {
            rec.pause()
            isPaused = true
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
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            errorMessage = "Could not configure audio session."
            return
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
            guard rec.record() else {
                errorMessage = "Could not start recording."
                return
            }
            self.recorder = rec
            self.recordingURL = tmpURL
            self.elapsedSeconds = 0
            self.capturedSamples = []
            self.liveLevels = Array(repeating: 0.14, count: 44)
            self.isRecording = true
            self.isPaused = false

            meterTask?.cancel()
            meterTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 55_000_000)
                    guard let self, let r = self.recorder else { break }
                    if self.isPaused { continue }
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
        } catch {
            errorMessage = "Audio recorder failed: \(error.localizedDescription)"
        }
    }

    public func stopAndEncode() -> RecordedVoiceClip? {
        meterTask?.cancel()
        meterTask = nil
        let duration = max(elapsedSeconds, recorder?.currentTime ?? 0)
        recorder?.stop()
        recorder = nil
        isRecording = false
        isPaused = false

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        guard let url = recordingURL else { return nil }
        defer {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let downsampled = Self.resampleWaveform(capturedSamples, targetCount: 40)
        return RecordedVoiceClip(
            base64: data.base64EncodedString(),
            durationSeconds: max(0.4, duration),
            waveformSamples: downsampled
        )
    }

    public func cancel() {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        isPaused = false
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func resampleWaveform(_ samples: [Double], targetCount: Int) -> [Double] {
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

    private var player: AVAudioPlayer?
    private var progressTask: Task<Void, Never>?

    private init() {}

    public func togglePlayback(blockId: String, audioBase64: String, fallbackDuration: Double) {
        if activeBlockId == blockId, let p = player {
            if p.isPlaying {
                p.pause()
                isPlaying = false
                progressTask?.cancel()
            } else {
                p.play()
                isPlaying = true
                startProgressLoop()
            }
            return
        }

        stop()
        guard let data = Data(base64Encoded: audioBase64) else { return }

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif

        do {
            let p = try AVAudioPlayer(data: data)
            p.prepareToPlay()
            self.player = p
            self.activeBlockId = blockId
            self.duration = p.duration > 0 ? p.duration : fallbackDuration
            self.currentTime = 0
            p.play()
            self.isPlaying = true
            startProgressLoop()
        } catch {
            stop()
        }
    }

    public func seek(blockId: String, fraction: Double) {
        guard activeBlockId == blockId, let p = player, p.duration > 0 else { return }
        let clamped = max(0, min(1, fraction))
        p.currentTime = p.duration * clamped
        currentTime = p.currentTime
    }

    public func stop() {
        progressTask?.cancel()
        progressTask = nil
        player?.stop()
        player = nil
        activeBlockId = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    private func startProgressLoop() {
        progressTask?.cancel()
        progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, let p = self.player else { break }
                if p.isPlaying {
                    self.currentTime = p.currentTime
                } else {
                    self.isPlaying = false
                    if p.currentTime >= max(0.1, p.duration - 0.08) {
                        self.currentTime = 0
                    }
                    break
                }
            }
        }
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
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
    private var progress: Double {
        guard isThisActive, playback.duration > 0 else { return 0 }
        return max(0, min(1, playback.currentTime / playback.duration))
    }

    private var effectiveSamples: [Double] {
        if !waveformSamples.isEmpty { return waveformSamples }
        return (0..<36).map { idx in 0.22 + 0.56 * abs(sin(Double(idx) * 0.48 + 0.3)) }
    }

    private var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? "VOICE NOTE" : trimmed).uppercased()
    }

    private var subtitleText: String {
        if isThisActive {
            return "\(RoweAudioPlaybackManager.formatDuration(playback.currentTime)) / \(RoweAudioPlaybackManager.formatDuration(playback.duration))"
        }
        return "AUDIO · \(RoweAudioPlaybackManager.formatDuration(durationSeconds))"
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

            // Right-edge optical light-flare / warm sunbeam refraction
            audioCardFlareBackdrop
                .allowsHitTesting(false)

            // Subtle bottom progress hairline when actively playing
            if isThisActive {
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
                .allowsHitTesting(false)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3.5) {
                    Text(displayTitle)
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .tracking(0.35)
                        .foregroundStyle(primaryTextColor)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(subtitleText)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .tracking(0.4)
                            .foregroundStyle(secondaryTextColor)

                        RoweMiniEqualizerBars(isAnimating: isThisPlaying, tint: equalizerTint)
                    }
                }
                .layoutPriority(1)

                #if os(macOS)
                // Scrubbable hairline waveform fills the wider macOS document column cleanly
                GeometryReader { geo in
                    let bars = effectiveSamples
                    HStack(alignment: .center, spacing: 2.5) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                            let frac = Double(idx) / Double(max(1, bars.count - 1))
                            let isPlayed = frac <= progress && isThisActive
                            Capsule()
                                .fill(isPlayed ? equalizerTint : primaryTextColor.opacity(isDark ? 0.24 : 0.16))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, CGFloat(level) * geo.size.height))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                guard geo.size.width > 0 else { return }
                                if !isThisActive, let b64 = audioBase64, !b64.isEmpty {
                                    playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
                                }
                                let frac = Double(val.location.x / geo.size.width)
                                playback.seek(blockId: blockId, fraction: frac)
                            }
                    )
                }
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
                        Image(systemName: isThisPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(primaryTextColor)
                            .offset(x: isThisPlaying ? 0 : 1)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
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
        .onTapGesture {
            guard let b64 = audioBase64, !b64.isEmpty else { return }
            playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
        }
        .contextMenu {
            Button(isThisPlaying ? "Pause" : "Play", systemImage: isThisPlaying ? "pause.fill" : "play.fill") {
                guard let b64 = audioBase64, !b64.isEmpty else { return }
                playback.togglePlayback(blockId: blockId, audioBase64: b64, fallbackDuration: durationSeconds)
            }
            if let onDelete {
                Button("Delete Voice Note", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }

    /// Signature right-side chromatic prism streak (dark mode) or warm champagne/sand light wash (light mode).
    @ViewBuilder
    private var audioCardFlareBackdrop: some View {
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
    }
}

private struct RoweMiniEqualizerBars: View {
    let isAnimating: Bool
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimating)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let h1: CGFloat = isAnimating ? 4 + 5.5 * abs(sin(t * 7.2)) : 4.5
            let h2: CGFloat = isAnimating ? 4 + 6.5 * abs(sin(t * 7.2 + 1.4)) : 8.5
            let h3: CGFloat = isAnimating ? 4 + 5.0 * abs(sin(t * 7.2 + 2.7)) : 6.0

            HStack(alignment: .bottom, spacing: 1.8) {
                Capsule().fill(tint).frame(width: 2.2, height: h1)
                Capsule().fill(tint).frame(width: 2.2, height: h2)
                Capsule().fill(tint).frame(width: 2.2, height: h3)
            }
            .frame(height: 11, alignment: .bottom)
        }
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
    public var onSave: (RecordedVoiceClip) -> Void
    public var onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var recorder = RoweAudioRecorder()

    public init(onSave: @escaping (RecordedVoiceClip) -> Void, onCancel: @escaping () -> Void) {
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
                    Image(systemName: "mic.slash.fill")
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(inkPrimary)
                    Spacer()
                    Button("Close") {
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
                        Text(recorder.isPaused ? "Paused" : "Live")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(inkPrimary)
                        Text(RoweAudioPlaybackManager.formatDuration(recorder.elapsedSeconds))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(inkPrimary.opacity(0.58))
                    }
                    .fixedSize()

                    // High-density fine vertical waveform with soft edge fade
                    HStack(alignment: .center, spacing: 2) {
                        let levels = recorder.liveLevels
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
                    .animation(.easeOut(duration: 0.06), value: recorder.liveLevels)

                    // Pause / Resume circle button
                    Button {
                        recorder.togglePause()
                    } label: {
                        Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(inkPrimary)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.75))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    // Solid Stop & Insert pill
                    Button {
                        if let clip = recorder.stopAndEncode() {
                            onSave(clip)
                        } else {
                            onCancel()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(isDark ? Color.black : Color.white)
                                .frame(width: 9, height: 9)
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
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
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
            recorder.startRecording()
        }
        .onDisappear {
            if recorder.isRecording {
                recorder.cancel()
            }
        }
    }
}
