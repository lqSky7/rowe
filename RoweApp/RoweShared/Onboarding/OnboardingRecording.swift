import AVFoundation
import SwiftUI

/// One silent, bundled recording. Keep the final frame visible until the next attempt.
struct OnboardingRecording: View {
    let name: String
    let replay: Int
    let calm: Bool
    var paused = false
    @State private var player = AVPlayer()

    var body: some View {
        RecordingSurface(player: player)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: "\(name)-\(replay)-\(calm)-\(paused)") {
                guard let url = Bundle.main.url(forResource: name, withExtension: "mp4", subdirectory: "OnboardingPreviews") else { return }
                player.pause()
                player.isMuted = true
                let item = AVPlayerItem(url: url)
                player.replaceCurrentItem(with: item)
                if paused { return }
                if calm {
                    guard let duration = try? await item.asset.load(.duration), !Task.isCancelled else { return }
                    await player.seek(to: CMTimeSubtract(duration, CMTime(value: 1, timescale: 10)),
                                      toleranceBefore: .zero, toleranceAfter: .zero)
                } else {
                    player.play()
                }
            }
            .onDisappear { player.pause() }
    }
}

#if os(macOS)
import AppKit
private struct RecordingSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = AVPlayerLayer(player: player)
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
#else
import UIKit
private final class RecordingView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}
private struct RecordingSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> RecordingView { RecordingView() }
    func updateUIView(_ view: RecordingView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
#endif
