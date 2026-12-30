import QuartzCore
import UIKit

/// One short, interruptible authored timeline for the native tab bar. No overlay,
/// gesture recognizer, replacement tab item, or display link while at rest.
@MainActor
final class IOSTabIconPlayback: NSObject {
    private weak var host: UITabBarController?
    private weak var item: UITabBarItem?
    private var restImage: UIImage?
    private var link: CADisplayLink?
    private var observers: [NSObjectProtocol] = []
    private var symbol = ""
    private var frameCount = 0
    private var lastFrame = 0
    private var began = CFTimeInterval.zero

    var isPlaying: Bool { link != nil }

    private static func visibleScene(for host: UITabBarController) -> UIWindowScene? {
        guard let window = host.viewIfLoaded?.window, !window.isHidden,
              let scene = window.windowScene, scene.activationState == .foregroundActive,
              host.tabBar.window === window, !host.tabBar.isHidden, host.tabBar.alpha > 0.01
        else { return nil }
        return scene
    }

    /// Call only from UIKit's didSelect delegate (tap, accessibility activation,
    /// or reselect), never when restoring a saved tab or rebuilding its views.
    func play(_ name: String, in host: UITabBarController, allowed: Bool) {
        stop()
        guard allowed, !UIAccessibility.isReduceMotionEnabled,
              let scene = Self.visibleScene(for: host),
              let selected = host.selectedViewController?.tabBarItem,
              let original = selected.selectedImage,
              let entry = RoweIconSe.resolve(name, size: 22 * 1.18),
              entry.frames > 1 else { return }
        self.host = host
        item = selected
        restImage = original
        symbol = name
        frameCount = entry.frames
        lastFrame = 0
        began = CACurrentMediaTime()
        let center = NotificationCenter.default
        let cancellations: [(Notification.Name, AnyObject?)] = [
            (UIScene.willDeactivateNotification, scene),
            (UIAccessibility.reduceMotionStatusDidChangeNotification, nil)
        ]
        for (name, object) in cancellations {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 60)
        self.link = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ sender: CADisplayLink) {
        // Ignore a stale callback after a rapid re-tap. Missed refreshes sample
        // wall time; they never queue a backlog of all 85 vector renders.
        guard sender === link else { return }
        sample(elapsed: sender.targetTimestamp - began)
    }

    func sample(elapsed: CFTimeInterval) {
        guard isPlaying, let host, let item,
              host.selectedViewController?.tabBarItem === item,
              !UIAccessibility.isReduceMotionEnabled,
              Self.visibleScene(for: host) != nil,
              let frame = RoweIconSe.playbackFrame(elapsed: elapsed, frames: frameCount)
        else { stop(); return }
        guard frame > lastFrame else { return }
        guard let image = RoweIconRenderer.tabBarSelectedFrame(
            systemName: symbol, displayScale: host.tabBar.traitCollection.displayScale, frame: frame
        ) else { stop(); return }
        lastFrame = frame
        // Images share a fixed logical canvas. Let UIKit keep tint, selection,
        // labels, badges, VoiceOver and hit-testing; only replace its one glyph.
        UIView.performWithoutAnimation { item.selectedImage = image }
    }

    func stop() {
        link?.invalidate()
        link = nil
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll(keepingCapacity: true)
        if let item, let restImage, lastFrame != 0 {
            UIView.performWithoutAnimation { item.selectedImage = restImage }
        }
        item = nil
        host = nil
        restImage = nil
        lastFrame = 0
    }
}
