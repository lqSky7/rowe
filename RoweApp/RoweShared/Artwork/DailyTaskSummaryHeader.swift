import SwiftUI

/// Compact inline summary header for the Calendar Tasks view (macOS & iOS):
/// "You have [calendar icon] X completed / and [checklist icon] Y tasks today"
/// paired with the mascot and, on iOS, a circular progress ring.
public struct DailyTaskSummaryHeader: View {
    public let completedCount: Int
    public let remainingCount: Int
    public var fontSize: CGFloat = 20
    public var ringSize: CGFloat = 48
    public var reduceMotion: Bool = false
    public var mascotShape: BloubShapeId = .circle
    public var mascotStyle: BloubRenderStyle = .plush
    public var mascotPlushTransition: BloubPlushTransition = .flip
    public var mascotColor: Color? = nil

    private var reactionBus: RoweMascotReactionBus { RoweMascotReactionBus.shared }

    public init(
        completedCount: Int,
        remainingCount: Int,
        fontSize: CGFloat = 20,
        ringSize: CGFloat = 48,
        reduceMotion: Bool = false,
        mascotShape: BloubShapeId = .circle,
        mascotStyle: BloubRenderStyle = .plush,
        mascotPlushTransition: BloubPlushTransition = .flip,
        mascotColor: Color? = nil
    ) {
        self.completedCount = max(0, completedCount)
        self.remainingCount = max(0, remainingCount)
        self.fontSize = fontSize
        self.ringSize = ringSize
        self.reduceMotion = reduceMotion
        self.mascotShape = mascotShape
        self.mascotStyle = mascotStyle
        self.mascotPlushTransition = mascotPlushTransition
        self.mascotColor = mascotColor
    }

    private var totalCount: Int {
        completedCount + remainingCount
    }

    #if os(macOS)
    @State private var nextTrick = 0

    private func playTaskReaction() {
        let tricks: [(BloubStateId, BloubExpressionId)] = [
            (.play, .happy), (.orbit, .proud), (.burst, .laughing),
            (.swirl, .excited), (.wink, .happy), (.comet, .curious)
        ]
        let trick = tricks[nextTrick]
        nextTrick = (nextTrick + 1) % tricks.count
        let done = remainingCount == 0 && totalCount > 0
        reactionBus.triggerTasks(state: trick.0, expression: trick.1,
                                 caption: done ? "All done!" : "\(remainingCount) left!",
                                 duration: done ? 2.6 : 2.0)
    }
    #else
    private var formattedTotalCount: String {
        if totalCount >= 10_000 {
            return String(format: "%.0fk", Double(totalCount) / 1000.0)
        } else if totalCount >= 1_000 {
            return String(format: "%.1fk", Double(totalCount) / 1000.0)
        }
        return "\(totalCount)"
    }

    private var progress: CGFloat {
        guard totalCount > 0 else { return 0 }
        return min(1, max(0, CGFloat(completedCount) / CGFloat(totalCount)))
    }

    #endif

    private var remainingWord: String {
        remainingCount == 1 ? "task" : "tasks"
    }

    private var iconSize: CGFloat {
        round(fontSize * 1.05)
    }

    private var baselineExpression: BloubExpressionId {
        if totalCount == 0 { return .sleepy }
        if remainingCount == 0 { return .proud }
        if completedCount > remainingCount { return .happy }
        if remainingCount >= 10 { return .attentive }
        return .neutral
    }

    private var effectiveMascotState: BloubStateId {
        reactionBus.tasksReaction.state
    }

    private var effectiveMascotExpression: BloubExpressionId {
        let r = reactionBus.tasksReaction
        if r.state == .idle && r.expression == .neutral {
            return baselineExpression
        }
        return r.expression
    }

    private var resolvedMascotColor: Color {
        mascotColor ?? Color.accentColor
    }

    private let warmAmber = Color(red: 0.99, green: 0.62, blue: 0.28)
    private let skyCyan = Color(red: 0.36, green: 0.78, blue: 0.92)
    private let ringGreen = Color(red: 0.26, green: 0.80, blue: 0.45)

    public var body: some View {
        let reaction = reactionBus.tasksReaction
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text("You have")
                        .font(.system(size: fontSize, weight: .regular))
                        .foregroundStyle(.secondary)

                    CalendarCompletedIcon(color: warmAmber)
                        .frame(width: iconSize, height: iconSize)

                    Text("\(completedCount) completed")
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)

                HStack(alignment: .center, spacing: 6) {
                    Text("and")
                        .font(.system(size: fontSize, weight: .regular))
                        .foregroundStyle(.secondary)

                    ChecklistRemainingIcon(color: skyCyan)
                        .frame(width: iconSize, height: iconSize)

                    Text("\(remainingCount) \(remainingWord)")
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())

                    Text("today")
                        .font(.system(size: fontSize, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            }
            .layoutPriority(1)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            HStack(spacing: 10) {
                BloubMascotView(
                    state: effectiveMascotState,
                    expression: effectiveMascotExpression,
                    shape: mascotShape,
                    style: mascotStyle,
                    plushTransition: mascotPlushTransition,
                    color: resolvedMascotColor,
                    size: round(ringSize * 1.12),
                    reducedMotion: reduceMotion,
                    interactive: true,
                    companionReaction: reaction
                ) {
                    #if os(macOS)
                    playTaskReaction()
                    #else
                    if remainingCount == 0 && totalCount > 0 {
                        reactionBus.triggerTasks(state: .orbit, expression: .proud, caption: "All done!", duration: 2.6)
                    } else {
                        reactionBus.triggerTasks(state: .wink, expression: .happy, caption: "\(remainingCount) left!", duration: 2.0)
                    }
                    #endif
                }
                .accessibilityLabel("Task mascot companion")
                #if os(macOS)
                .anchorPreference(key: TaskMascotAnchor.self, value: .bounds) {
                    reaction.caption?.isEmpty == false ? $0 : nil
                }
                #else
                .overlay(alignment: .top) {
                    if let caption = reaction.caption, !caption.isEmpty {
                        TaskMascotCaption(caption: caption)
                    }
                }
                #endif
                .zIndex(20)

                #if !os(macOS)
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.11), lineWidth: 3.5)

                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            ringGreen,
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))

                    Text(formattedTotalCount)
                        .font(.system(size: round(ringSize * 0.37), weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.horizontal, 4)
                        .contentTransition(.numericText())
                }
                .frame(width: ringSize, height: ringSize)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(completedCount) of \(totalCount) tasks completed today")
                #endif
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: completedCount)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: remainingCount)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: reaction.caption)
    }
}

private struct TaskMascotCaption: View {
    @Environment(\.colorScheme) private var colorScheme
    let caption: String

    var body: some View {
        Text(caption)
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, y: 3)
            )
            .offset(y: -30)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)).combined(with: .offset(y: 6)))
    }
}

#if os(macOS)
private struct TaskMascotAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let anchor = nextValue() { value = anchor }
    }
}

extension View {
    /// The caption crosses both the scroll clip and the toolbar's material.
    /// Resolve its anchor above those siblings without publishing scroll offsets.
    func taskMascotCaptionOverlay(reduceMotion: Bool) -> some View {
        overlayPreferenceValue(TaskMascotAnchor.self) { anchor in
            GeometryReader { proxy in
                if let anchor, let caption = RoweMascotReactionBus.shared.tasksReaction.caption {
                    let frame = proxy[anchor]
                    if frame.intersects(CGRect(origin: .zero, size: proxy.size)) {
                        Color.clear
                            .frame(width: frame.width, height: frame.height)
                            .overlay(alignment: .top) { TaskMascotCaption(caption: caption) }
                            .position(x: frame.midX, y: frame.midY)
                            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                    }
                }
            }
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82),
                       value: anchor != nil)
        }
    }
}
#endif

private struct CalendarCompletedIcon: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let line = max(1.5, w * 0.088)
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)

            let bodyRect = CGRect(x: w * 0.10, y: h * 0.20, width: w * 0.78, height: h * 0.68)
            ctx.stroke(
                Path(roundedRect: bodyRect, cornerRadius: w * 0.16),
                with: .color(color),
                style: style
            )

            // Top binding pegs
            var pegs = Path()
            pegs.move(to: CGPoint(x: w * 0.32, y: h * 0.10))
            pegs.addLine(to: CGPoint(x: w * 0.32, y: h * 0.26))
            pegs.move(to: CGPoint(x: w * 0.66, y: h * 0.10))
            pegs.addLine(to: CGPoint(x: w * 0.66, y: h * 0.26))
            ctx.stroke(pegs, with: .color(color), style: style)

            // Header divider line
            var header = Path()
            header.move(to: CGPoint(x: w * 0.10, y: h * 0.40))
            header.addLine(to: CGPoint(x: w * 0.88, y: h * 0.40))
            ctx.stroke(header, with: .color(color), style: style)

            // Crisp checkmark inside body
            var check = Path()
            check.move(to: CGPoint(x: w * 0.32, y: h * 0.63))
            check.addLine(to: CGPoint(x: w * 0.45, y: h * 0.75))
            check.addLine(to: CGPoint(x: w * 0.68, y: h * 0.53))
            ctx.stroke(check, with: .color(color), style: style)
        }
        .accessibilityHidden(true)
    }
}

private struct ChecklistRemainingIcon: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let line = max(1.5, w * 0.088)
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)

            let box = CGRect(x: w * 0.10, y: h * 0.12, width: w * 0.80, height: h * 0.76)
            ctx.stroke(
                Path(roundedRect: box, cornerRadius: w * 0.20),
                with: .color(color),
                style: style
            )

            // Row 1 check + line
            var r1 = Path()
            r1.move(to: CGPoint(x: w * 0.26, y: h * 0.39))
            r1.addLine(to: CGPoint(x: w * 0.34, y: h * 0.46))
            r1.addLine(to: CGPoint(x: w * 0.45, y: h * 0.33))
            r1.move(to: CGPoint(x: w * 0.55, y: h * 0.40))
            r1.addLine(to: CGPoint(x: w * 0.74, y: h * 0.40))
            ctx.stroke(r1, with: .color(color), style: style)

            // Row 2 check + line
            var r2 = Path()
            r2.move(to: CGPoint(x: w * 0.26, y: h * 0.63))
            r2.addLine(to: CGPoint(x: w * 0.34, y: h * 0.70))
            r2.addLine(to: CGPoint(x: w * 0.45, y: h * 0.57))
            r2.move(to: CGPoint(x: w * 0.55, y: h * 0.64))
            r2.addLine(to: CGPoint(x: w * 0.74, y: h * 0.64))
            ctx.stroke(r2, with: .color(color), style: style)
        }
        .accessibilityHidden(true)
    }
}
