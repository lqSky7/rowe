import SwiftUI

/// The header never travels. Reveal the natural-height drawer under its top edge;
/// keep the same width proposal and full text metrics for the entire transition.
private struct HabitDrawerLayout: Layout {
    var fraction: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: natural.height * min(1, max(0, fraction)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
    }
}

private struct HabitDrawerReveal: AnimatableModifier {
    var animatableData: CGFloat
    func body(content: Content) -> some View {
        HabitDrawerLayout(fraction: animatableData) { content }.clipped()
    }
}

extension AnyTransition {
    static var roweHabitDrawer: AnyTransition {
        .modifier(active: HabitDrawerReveal(animatableData: 0), identity: HabitDrawerReveal(animatableData: 1))
    }
}
