import SwiftUI
import RoweCore

/// Click changes the model immediately. The second click of a pair crosses out;
/// its model change simply retargets the same mark and strike.
struct TaskCheckboxControl: View {
    @Environment(\.roweAccentColor) private var roweAccentColor

    let state: TaskCompletionState
    var prefersDarkCheckmark: Bool = false
    var accentOverride: Color? = nil
    var reduceMotion: Bool = false
    let onChange: (TaskCompletionState) -> Void

    @State private var firstClickAt: TimeInterval?

    var body: some View {
        Button {
            let now = ProcessInfo.processInfo.systemUptime
            if let first = firstClickAt, now - first < 0.34 {
                firstClickAt = nil
                apply(.canceled)
            } else {
                firstClickAt = now
                apply(state == .pending ? .completed : .pending)
            }
        } label: {
            RoweTaskMark(state: state, accent: accentOverride ?? roweAccentColor,
                         checkInk: prefersDarkCheckmark ? Color.black.opacity(0.88) : .white,
                         pendingBorder: accentOverride?.opacity(0.65) ?? Color.primary.opacity(0.32),
                         size: 16, appReduced: reduceMotion)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to complete · Double-click to cross out")
        .accessibilityLabel("Task status")
        .accessibilityValue(state == .pending ? "Pending" : (state == .completed ? "Completed" : "Canceled"))
        .accessibilityAction(named: Text("Cross out")) { apply(.canceled) }
    }

    private func apply(_ next: TaskCompletionState) {
        guard next != state else { return }
        switch next {
        case .pending:
            HapticsManager.shared.tap()
        case .completed:
            HapticsManager.shared.taskComplete()
            SoundManager.shared.playComplete()
        case .canceled:
            HapticsManager.shared.taskCrossOutBuzz()
            SoundManager.shared.playSubtlePop()
        }
        onChange(next)
    }
}
