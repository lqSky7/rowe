import SwiftUI
import UIKit

@main struct IconSeProbeApp: App {
    var body: some Scene { WindowGroup { IconSeTabClickFixture() } }
}

/// Test-app-only fixture. The native UIKit tab view owns interaction and
/// directly calls the production IOSTabIconPlayback from its real delegate.
/// The test reads a status label that describes what the selectedImage
/// actually did, rather than synthesizing a delegate call or manually ticking.
struct IconSeTabClickFixture: UIViewControllerRepresentable {
    @Environment(\.displayScale) private var scale

    func makeUIViewController(context: Context) -> IconSeClickTabController {
        let host = IconSeClickTabController()
        host.configure(scale: scale)
        return host
    }

    func updateUIViewController(_ uiViewController: IconSeClickTabController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: IconSeClickTabController, coordinator: ()) {
        uiViewController.halt()
    }
}

@MainActor
final class IconSeClickTabController: UITabBarController, UITabBarControllerDelegate {
    private let symbols = ["house.fill", "books.vertical.fill", "pin.fill", "checklist", "calendar"]
    private let names = ["Home", "Classes", "Pinboard", "Tasks", "Calendar"]
    private var callbackCounts = [Int](repeating: 0, count: 5)
    private var originalImages: [Data?] = []
    private var statusLabels: [UILabel] = []
    private let playback = IOSTabIconPlayback()
    private var observation: Task<Void, Never>?

    func configure(scale: CGFloat) {
        viewControllers = names.enumerated().map { idx, name in
            let child = UIViewController()
            child.view.backgroundColor = .systemBackground
            let status = UILabel()
            status.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
            status.numberOfLines = 0
            status.textAlignment = .center
            status.translatesAutoresizingMaskIntoConstraints = false
            status.isAccessibilityElement = true
            status.accessibilityIdentifier = "iconse-click-status"
            child.view.addSubview(status)
            NSLayoutConstraint.activate([
                status.centerYAnchor.constraint(equalTo: child.view.centerYAnchor),
                status.leadingAnchor.constraint(equalTo: child.view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                status.trailingAnchor.constraint(equalTo: child.view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
            ])
            statusLabels.append(status)
            let pair = RoweIconRenderer.tabBarImages(systemName: symbols[idx], pack: .iconSe, displayScale: scale)
            let item = UITabBarItem(title: nil, image: pair.image, selectedImage: pair.selectedImage)
            item.tag = idx
            item.accessibilityLabel = name
            item.accessibilityIdentifier = "iconse-probe-tab-\(idx)"
            child.tabBarItem = item
            originalImages.append(pair.selectedImage?.pngData())
            return child
        }
        selectedIndex = 0
        delegate = self
        let loaded = originalImages.allSatisfy { $0 != nil }
        report(index: 0, suffix: loaded ? "initial idle" : "fixture images missing")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        halt()
    }

    func halt() {
        observation?.cancel()
        observation = nil
        playback.stop()
    }

    private func report(index: Int, suffix: String) {
        let message = "tab=\(index) callbacks=\(callbackCounts.map { String($0) }.joined(separator: ",")) \(suffix)"
        statusLabels[index].text = message
        statusLabels[index].accessibilityLabel = message
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        let index = viewController.tabBarItem.tag
        guard symbols.indices.contains(index), let original = originalImages[index] else { return }
        callbackCounts[index] += 1
        observation?.cancel()
        playback.play(symbols[index], in: self, allowed: true)
        guard playback.isPlaying else {
            report(index: index, suffix: "no timeline")
            return
        }
        report(index: index, suffix: "active")

        // Poll only inside this QA probe. Production uses its own display link
        // and we neither advance it ourselves nor alter the selected item.
        observation = Task { @MainActor [weak self, weak viewController] in
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            var moved = false
            var unchangedOthers = true
            while !Task.isCancelled {
                guard let self, let viewController else { return }
                if let now = viewController.tabBarItem.selectedImage?.pngData(), now != original { moved = true }
                for (i, vc) in (self.viewControllers ?? []).enumerated() where i != index {
                    unchangedOthers = unchangedOthers && vc.tabBarItem.selectedImage?.pngData() == self.originalImages[i]
                }
                if !self.playback.isPlaying || ContinuousClock.now >= deadline {
                    let restored = viewController.tabBarItem.selectedImage?.pngData() == original
                    let idle = !self.playback.isPlaying
                    let selected = self.selectedIndex == index
                    self.report(index: index, suffix:
                        "moved=\(moved) rest=\(restored) idle=\(idle) selected=\(selected) others=\(unchangedOthers)")
                    return
                }
                do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            }
        }
    }
}
