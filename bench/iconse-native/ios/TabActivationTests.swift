import QuartzCore
import UIKit
import XCTest
@testable import IconSeProbe

/// This is a real UIWindow + UITabBarController in the Apple-hosted simulator,
/// not a screenshot of the standalone icon renderer.
@MainActor
final class TabActivationTests: XCTestCase {
    private let names = ["house.fill", "books.vertical.fill", "pin.fill", "checklist", "calendar"]
    private let labels = ["Home", "Classes", "Pinboard", "Tasks", "Calendar"]

    private func fixture() throws -> (UIWindow, UITabBarController, UIWindow?) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "No foreground native app scene")
        let oldWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let host = UITabBarController()
        host.overrideUserInterfaceStyle = .light
        host.tabBar.tintColor = UIColor(red: 0.86, green: 0.08, blue: 0.80, alpha: 1)
        host.tabBar.unselectedItemTintColor = .gray
        host.viewControllers = names.enumerated().map { idx, name in
            let child = UIViewController()
            child.view.backgroundColor = .white
            let pair = RoweIconRenderer.tabBarImages(systemName: name, size: 22, pack: .iconSe,
                                                      displayScale: scene.traitCollection.displayScale)
            child.tabBarItem = UITabBarItem(title: nil, image: pair.image, selectedImage: pair.selectedImage)
            child.tabBarItem.tag = idx
            child.tabBarItem.accessibilityLabel = labels[idx]
            return child
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        return (window, host, oldWindow)
    }

    private func barSnapshot(_ bar: UITabBar) throws -> UIImage {
        XCTAssertGreaterThan(bar.bounds.width, 100)
        XCTAssertGreaterThan(bar.bounds.height, 20)
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        CATransaction.flush()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        var painted = false
        let shot = UIGraphicsImageRenderer(bounds: bar.bounds, format: format).image { _ in
            painted = bar.drawHierarchy(in: bar.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(painted, "Live native bar failed to draw")
        return shot
    }

    /// Only count strongly tinted selected ink, not glass/glare animation or
    /// UIKit's selection background. Prevents blank captures from passing.
    private func selectedInk(_ shot: UIImage) throws -> [Bool] {
        let cg = try XCTUnwrap(shot.cgImage)
        let w = cg.width, h = cg.height
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: w*h*4)
        try bytes.withUnsafeMutableBytes { buf in
            let context = try XCTUnwrap(CGContext(data: buf.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w*4, space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        }
        return stride(from: 0, to: bytes.count, by: 4).map { k in
            let r = Int(bytes[k]), g = Int(bytes[k+1]), b = Int(bytes[k+2])
            return r-g > 60 && b-g > 60 && bytes[k+3] > 160
        }
    }

    private func png(_ item: UITabBarItem) throws -> Data {
        try XCTUnwrap(item.selectedImage?.pngData())
    }

    private func coverage(_ cg: CGImage) throws -> [UInt8] {
        let w = cg.width, h = cg.height
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var rgba = [UInt8](repeating: 0, count: w*h*4)
        try rgba.withUnsafeMutableBytes { buf in
            let context = try XCTUnwrap(CGContext(data: buf.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w*4, space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .none
            context.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        }
        return stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
    }

    func testNativeTabViewportPreservesHighCoverageOverhang() throws {
        for name in names {
            let size: CGFloat = 22
            let e = try XCTUnwrap(RoweIconSe.resolve(name, size: size * 1.18))
            for scale: CGFloat in [2, 3] {
                for frame in [0, 12, 21, 33, 47, 65, 83] {
                    let full = try XCTUnwrap(RoweIconSe.planes(e, size: size * 1.18, scale: scale, frame: frame, padded: true))
                    let actual = try XCTUnwrap(RoweIconRenderer.tabBarSelectedFrame(systemName: name, size: size, displayScale: scale, frame: frame))
                    let pixels = try coverage(try XCTUnwrap(actual.cgImage))
                    let reference = try coverage(full.silhouette)
                    XCTAssertEqual(actual.size.width, size * 1.35, accuracy: 0.01)
                    XCTAssertEqual(actual.size.height, size * 1.35, accuracy: 0.01)
                    for threshold: UInt8 in [32, 128, 220] {
                        XCTAssertEqual(pixels.filter { $0 > threshold }.count,
                                       reference.filter { $0 > threshold }.count, "Clipped tab ink: " + name)
                    }
                }
            }
        }
    }

    func testEveryNativeSelectedItemPaintsMotionWithoutChangingGeometryOrOtherItems() throws {
        let (window, host, oldWindow) = try fixture()
        let playback = IOSTabIconPlayback()
        defer { playback.stop(); window.isHidden = true; oldWindow?.makeKey() }
        let items = try XCTUnwrap(host.tabBar.items)
        let rest = try items.map(png)
        for i in items.indices {
            UIView.performWithoutAnimation { host.selectedIndex = i; host.view.layoutIfNeeded() }
            let selected = items[i]
            let start = try barSnapshot(host.tabBar)
            let baseline = try selectedInk(start)
            XCTAssertGreaterThan(baseline.filter { $0 }.count, 12, "Missing selected ink: " + names[i])
            let size = try XCTUnwrap(selected.selectedImage).size
            let bounds = host.tabBar.bounds, frame = host.tabBar.frame
            playback.play(names[i], in: host, allowed: true)
            XCTAssertTrue(playback.isPlaying)
            var strongest = 0
            var changed: UIImage?
            for t in [0.15, 0.35, 0.55, 0.82, 1.05] {
                playback.sample(elapsed: t)
                let shot = try barSnapshot(host.tabBar)
                let ink = try selectedInk(shot)
                XCTAssertEqual(ink.count, baseline.count)
                let delta = zip(ink, baseline).filter { $0.0 != $0.1 }.count
                if delta > strongest { strongest = delta; changed = shot }
                XCTAssertEqual(selected.selectedImage?.size, size)
                XCTAssertEqual(selected.selectedImage?.renderingMode, .alwaysTemplate)
                XCTAssertEqual(host.tabBar.bounds, bounds)
                XCTAssertEqual(host.tabBar.frame, frame)
                XCTAssertEqual(host.selectedIndex, i)
                for j in items.indices where j != i { XCTAssertEqual(try png(items[j]), rest[j]) }
            }
            XCTAssertGreaterThan(strongest, 5, "No authored ink moved on actual UITabBar: " + names[i])
            if let changed {
                for (suffix, shot) in [("rest", start), ("active", changed)] {
                    let attachment = XCTAttachment(image: shot)
                    attachment.name = "native-tab-" + labels[i] + "-" + suffix
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
            playback.sample(elapsed: 1.4)
            XCTAssertFalse(playback.isPlaying)
            XCTAssertEqual(try png(selected), rest[i], "Final pose must be the original selected image")
            XCTAssertEqual(selected.accessibilityLabel, labels[i])
        }
    }

    func testInterruptRetapPolicyAndRealDisplayLink() async throws {
        let (window, host, oldWindow) = try fixture()
        let playback = IOSTabIconPlayback()
        defer { playback.stop(); window.isHidden = true; oldWindow?.makeKey() }
        let items = try XCTUnwrap(host.tabBar.items)
        let home = try png(items[0]), books = try png(items[1])
        playback.play(names[0], in: host, allowed: false)
        XCTAssertFalse(playback.isPlaying)
        playback.play(names[0], in: host, allowed: true)
        playback.sample(elapsed: 0.35)
        // A same-tab press restarts from the real rest pose, not a previous in-flight image.
        playback.play(names[0], in: host, allowed: true)
        XCTAssertEqual(try png(items[0]), home)
        playback.sample(elapsed: 0.4)
        host.selectedIndex = 1
        playback.play(names[1], in: host, allowed: true)
        XCTAssertEqual(try png(items[0]), home)
        playback.sample(elapsed: 0.35)
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(try png(items[1]), books)
        playback.play(names[1], in: host, allowed: true)
        playback.sample(elapsed: 0.45)
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: window.windowScene)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(try png(items[1]), books)
        playback.play(names[1], in: host, allowed: true)
        var observedLiveFrame = false
        let cutoff = ContinuousClock.now.advanced(by: .seconds(4))
        while playback.isPlaying && ContinuousClock.now < cutoff {
            try await Task.sleep(for: .milliseconds(25))
            if try png(items[1]) != books { observedLiveFrame = true }
        }
        XCTAssertTrue(observedLiveFrame, "No actual display-link repaint occurred")
        XCTAssertFalse(playback.isPlaying, "Display link leaked after playback")
        XCTAssertEqual(try png(items[1]), books)
        playback.play(names[1], in: host, allowed: true)
        playback.sample(elapsed: 0.35)
        host.selectedIndex = 0
        playback.sample(elapsed: 0.4)
        XCTAssertFalse(playback.isPlaying, "Programmatic selection must cancel without replay")
        XCTAssertEqual(try png(items[1]), books)
        playback.play(names[0], in: host, allowed: true)
        playback.sample(elapsed: 0.35)
        host.tabBar.isHidden = true
        playback.sample(elapsed: 0.40)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(try png(items[0]), home)
        host.tabBar.isHidden = false
        // An unrelated static/unknown symbol must not acquire a clock.
        playback.play("no.such.tab", in: host, allowed: true)
        XCTAssertFalse(playback.isPlaying)
    }
}
