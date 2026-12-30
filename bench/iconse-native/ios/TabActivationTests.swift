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
        // A new test window is not guaranteed to adopt the hosting scene's
        // full frame before its first layout. Give UIKit the actual scene.
        window.frame = scene.coordinateSpace.bounds
        let host = UITabBarController()
        host.overrideUserInterfaceStyle = .light
        let selectedTint = UIColor(red: 0.86, green: 0.08, blue: 0.80, alpha: 1)
        window.tintColor = selectedTint
        host.view.tintColor = selectedTint
        host.tabBar.tintColor = selectedTint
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
        host.view.frame = window.bounds
        window.setNeedsLayout()
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(window.bounds.width, 250, "Test window must occupy an iPhone scene")
        XCTAssertGreaterThan(window.bounds.height, 400, "Test window must occupy an iPhone scene")
        XCTAssertEqual(host.view.bounds.size, window.bounds.size)
        XCTAssertTrue(host.view.window === window)
        return (window, host, oldWindow)
    }

    private func windowSnapshot(_ window: UIWindow, host: UITabBarController) throws -> UIImage {
        // Xcode 27.1 reported a 69pt-wide UITabBar in this fixture, and
        // drawHierarchy on that single proxy view omitted the selected ink
        // for all 5 items. Read the actual full scene window instead. Do not
        // look up private UIKit classes or assume where its glass pill lives.
        window.setNeedsLayout()
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertEqual(host.view.bounds.size, window.bounds.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        var painted = false
        let shot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            painted = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(painted, "Visible UIKit window failed to draw")
        XCTAssertEqual(shot.size, window.bounds.size)
        return shot
    }

    private struct InkMask {
        let pixels: Set<Int>
        let width: Int
        let height: Int

        var bounds: CGRect? {
            guard !pixels.isEmpty else { return nil }
            let x = pixels.map { $0 % width }
            let y = pixels.map { $0 / width }
            return CGRect(x: CGFloat(x.min()!), y: CGFloat(y.min()!),
                          width: CGFloat(x.max()! - x.min()! + 1),
                          height: CGFloat(y.max()! - y.min()! + 1))
        }
    }

    /// Retain exactly the original RGB and coverage thresholds. A sparse
    /// selected-tint mask identifies the glyph across the full visible window
    /// rather than letting changing glass/gray backgrounds satisfy the test.
    private func selectedInk(_ shot: UIImage) throws -> InkMask {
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
        var pixels = Set<Int>()
        for k in stride(from: 0, to: bytes.count, by: 4) {
            let r = Int(bytes[k]), g = Int(bytes[k+1]), b = Int(bytes[k+2])
            if r-g > 60 && b-g > 60 && bytes[k+3] > 160 { pixels.insert(k / 4) }
        }
        return InkMask(pixels: pixels, width: w, height: h)
    }

    private func attach(_ shot: UIImage, name: String) {
        let attachment = XCTAttachment(image: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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

    /// Presentation is sampled independently of clock timing. A simulator's
    /// drawHierarchy(afterScreenUpdates:) can pump the display link beyond
    /// 1.4 s while a capture is being prepared; that is not a missing pose.
    /// The following test exercises the same renderer and native selectedImage
    /// property as the player, while the next test proves actual clock playback.
    func testEveryNativeSelectedItemPaintsMotionWithoutChangingGeometryOrOtherItems() async throws {
        let (window, host, oldWindow) = try fixture()
        defer { window.isHidden = true; oldWindow?.makeKey() }
        let items = try XCTUnwrap(host.tabBar.items)
        let rest = try items.map(png)
        for i in items.indices {
            UIView.performWithoutAnimation { host.selectedIndex = i; host.view.layoutIfNeeded() }
            try await Task.sleep(for: .milliseconds(150))
            let selected = items[i]
            let original = try XCTUnwrap(selected.selectedImage)
            defer { UIView.performWithoutAnimation { selected.selectedImage = original } }
            let start = try windowSnapshot(window, host: host)
            attach(start, name: "native-tab-" + labels[i] + "-rest-window")
            let baseline = try selectedInk(start)
            XCTAssertGreaterThan(baseline.pixels.count, 12, "Missing selected ink: " + names[i])
            // A 2× 29.7pt canvas is ~60 pixels. Reject broad background tint
            // and test motion only in a fixed neighborhood of its resting ink.
            let local = baseline.bounds?.insetBy(dx: -32, dy: -32)
            if let bounds = baseline.bounds {
                XCTAssertLessThanOrEqual(bounds.width, 90, "Rest tint is not a localized glyph")
                XCTAssertLessThanOrEqual(bounds.height, 90, "Rest tint is not a localized glyph")
            }
            print("TAB WINDOW \(labels[i]) window=\(window.bounds) host=\(host.view.bounds) bar=\(host.tabBar.frame) restInk=\(baseline.pixels.count) inkBounds=\(String(describing: baseline.bounds))")
            let size = original.size
            let bounds = host.tabBar.bounds, frame = host.tabBar.frame
            var strongest = -1
            var changed: UIImage?
            for pose in [9, 21, 33, 49, 63] {
                let image = try XCTUnwrap(RoweIconRenderer.tabBarSelectedFrame(
                    systemName: names[i], displayScale: host.tabBar.traitCollection.displayScale, frame: pose))
                UIView.performWithoutAnimation { selected.selectedImage = image }
                try await Task.sleep(for: .milliseconds(70))
                let shot = try windowSnapshot(window, host: host)
                let ink = try selectedInk(shot)
                XCTAssertEqual(ink.width, baseline.width)
                XCTAssertEqual(ink.height, baseline.height)
                func insideGlyphRegion(_ k: Int) -> Bool {
                    local?.contains(CGPoint(x: CGFloat(k % ink.width), y: CGFloat(k / ink.width))) ?? false
                }
                // A disappeared/blank glyph is not evidence of motion. Every
                // painted frame must retain actual selected tint in this ROI.
                XCTAssertGreaterThan(ink.pixels.filter(insideGlyphRegion).count, 12,
                                     "Animated native glyph disappeared: " + names[i])
                let diff = ink.pixels.symmetricDifference(baseline.pixels)
                let delta = diff.filter(insideGlyphRegion).count
                if delta > strongest { strongest = delta; changed = shot }
                print("TAB POSE \(labels[i]) frame=\(pose) ink=\(ink.pixels.count) changedLocal=\(delta) changedOutside=\(diff.count-delta)")
                XCTAssertEqual(selected.selectedImage?.size, size)
                XCTAssertEqual(selected.selectedImage?.renderingMode, .alwaysTemplate)
                XCTAssertEqual(host.tabBar.bounds, bounds)
                XCTAssertEqual(host.tabBar.frame, frame)
                XCTAssertEqual(host.selectedIndex, i)
                for j in items.indices where j != i { XCTAssertEqual(try png(items[j]), rest[j]) }
            }
            // Save even a zero-delta failed capture. The previous failure
            // produced no tab PNG because 'changed' was never assigned.
            if let changed { attach(changed, name: "native-tab-" + labels[i] + "-active-window") }
            XCTAssertGreaterThan(strongest, 5, "No authored ink moved on actual UITabBar: " + names[i])
            UIView.performWithoutAnimation { selected.selectedImage = original }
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
