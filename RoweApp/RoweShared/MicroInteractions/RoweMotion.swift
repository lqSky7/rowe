import SwiftUI
import RoweCore
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - RoweMicroKit Motion & Tactile Feedback

extension Spring {
    /// Reading surfaces should settle into their bounds rather than pass them and return.
    /// Opt in per surface; finger-tracked gestures, connected heroes and glyphs keep their own springs.
    static func rowePanel(duration: TimeInterval) -> Spring {
        Spring(duration: duration, bounce: -0.12)
    }
}

/// Shared playful, elastic motion presets across macOS and iOS.
/// Respects `reduceMotion` cleanly whenever enabled.
public enum RoweMotion {
    public static func isReduced(app: Bool, system: Bool) -> Bool { app || system }

    public static func elasticBouncy(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.14)
            : .bouncy(duration: 0.42, extraBounce: 0.16)
    }

    public static func pillGlide(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.10)
            : .spring(response: 0.28, dampingFraction: 0.78)
    }

    public static func iconSnap(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.10)
            : .spring(response: 0.26, dampingFraction: 0.58)
    }

    public static func dioramaMorph(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.44, dampingFraction: 0.72)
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


// MARK: - Task state feedback

struct RoweStruckTitle: View {
    let text: String
    let isStruck: Bool
    let strikeColor: Color
    let font: Font
    let lineLimit: Int?
    let appReduced: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.layoutDirection) private var direction
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let reduced = RoweMotion.isReduced(app: appReduced, system: systemReduced)
        Text(text)
            .font(font)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .foregroundStyle(isStruck ? Color.secondary : Color.primary)
            .opacity(isStruck ? 0.58 : 1)
            .textRenderer(RoweStrikeRenderer(progress: isStruck ? 1 : 0, color: strikeColor,
                                            fallbackDirection: direction, displayScale: displayScale))
            // SwiftUI retargets the presented value when a user undoes the change mid-sweep.
            .animation(reduced ? nil : .easeInOut(duration: 0.20), value: isStruck)
            .transaction { transaction in
                if reduced { transaction.animation = nil; transaction.disablesAnimations = true }
            }
    }
}

/// A single state-driven visual; input, haptics and edit actions stay in the native callers.
/// The glyph retargets directly on undo/cross-out. No delayed resets or duplicate remote echo.
struct RoweTaskMark: View {
    let state: TaskCompletionState
    let accent: Color
    let checkInk: Color
    let pendingBorder: Color
    let size: CGFloat
    let appReduced: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduced

    var body: some View {
        let reduced = RoweMotion.isReduced(app: appReduced, system: systemReduced)
        let tint: Color = state == .canceled ? .red : accent
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            shape.fill(state == .pending ? Color.clear : tint)
            shape.strokeBorder(state == .pending ? pendingBorder : Color.clear, lineWidth: 1.3)
            if state != .pending {
                RoweIcon(state == .completed ? "checkmark" : "xmark", size: size * 0.6, weight: .bold)
                    .foregroundStyle(state == .completed ? checkInk : .white)
                    .id(state)
                    .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.88)))
            }
        }
        .frame(width: size, height: size)
        .animation(reduced ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: state)
        .transaction { transaction in
            if reduced { transaction.animation = nil; transaction.disablesAnimations = true }
        }
    }
}
