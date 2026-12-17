import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - RoweMicroKit Motion & Tactile Feedback

/// Playful, elastic motion presets shared across macOS and iOS.
/// Respects `reduceMotion` cleanly whenever enabled.
public enum RoweMotion {
    public static func elasticBouncy(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.14)
            : .bouncy(duration: 0.42, extraBounce: 0.16)
    }

    public static func dropletSwitch(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.12)
            : .spring(response: 0.34, dampingFraction: 0.64)
    }

    public static func pillGlide(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.10)
            : .spring(response: 0.28, dampingFraction: 0.76)
    }

    public static func iconSnap(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.10)
            : .spring(response: 0.26, dampingFraction: 0.56)
    }

    public static func dioramaMorph(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.44, dampingFraction: 0.70)
    }
}

/// Cross-platform tactile feedback helper for micro-interactions.
@MainActor
public enum RoweMicroFeedback {
    public static func tap(enabled: Bool = true) {
        guard enabled else { return }
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #elseif canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    public static func snap(enabled: Bool = true) {
        guard enabled else { return }
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #elseif canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    public static func detent(enabled: Bool = true) {
        guard enabled else { return }
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #elseif canImport(UIKit)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #endif
    }
}

// MARK: - Celebratory Radial Tick Burst

/// Subtle radial tick burst that fires outward when a task, habit, or star is completed.
public struct RoweRadialTickBurst: View {
    public let trigger: Int
    public var color: Color
    public var size: CGFloat
    public var tickCount: Int
    public var reduceMotion: Bool

    @State private var progress: CGFloat = 0
    @State private var isBursting = false
    @State private var burstTask: Task<Void, Never>?

    public init(
        trigger: Int,
        color: Color = .accentColor,
        size: CGFloat = 34,
        tickCount: Int = 6,
        reduceMotion: Bool = false
    ) {
        self.trigger = trigger
        self.color = color
        self.size = size
        self.tickCount = tickCount
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        Canvas { ctx, canvasSize in
            guard isBursting, !reduceMotion else { return }
            let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            let maxR = min(canvasSize.width, canvasSize.height) * 0.5
            let innerR = maxR * (0.42 + 0.34 * progress)
            let outerR = maxR * (0.64 + 0.32 * progress)
            let alpha = max(0, 1.0 - progress)

            for i in 0..<tickCount {
                let angle = (CGFloat(i) / CGFloat(tickCount)) * (.pi * 2.0) - (.pi * 0.5)
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
                tick.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
                ctx.stroke(
                    tick,
                    with: .color(color.opacity(Double(alpha) * 0.9)),
                    style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                )
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            guard !reduceMotion else { return }
            burstTask?.cancel()
            progress = 0
            isBursting = true
            withAnimation(.easeOut(duration: 0.42)) {
                progress = 1.0
            }
            burstTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 430_000_000)
                guard !Task.isCancelled else { return }
                isBursting = false
                progress = 0
            }
        }
        .onDisappear { burstTask?.cancel() }
    }
}

// MARK: - Tactile Card Hover Lift

public struct RoweTactileCardModifier: ViewModifier {
    public let isHovered: Bool
    public let reduceMotion: Bool

    public func body(content: Content) -> some View {
        content
            .offset(y: (isHovered && !reduceMotion) ? -2.5 : 0)
            .scaleEffect((isHovered && !reduceMotion) ? 1.012 : 1.0)
            .animation(RoweMotion.pillGlide(reduceMotion: reduceMotion), value: isHovered)
    }
}

public extension View {
    func roweTactileCard(isHovered: Bool = false, reduceMotion: Bool = false) -> some View {
        modifier(RoweTactileCardModifier(isHovered: isHovered, reduceMotion: reduceMotion))
    }
}

// MARK: - Cross-Platform Color Hex Helper

extension Color {
    init(roweMicroHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}
