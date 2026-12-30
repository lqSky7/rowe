import AppKit
import SwiftUI

/// The window routes commands here before they can reach the workspace behind the tour.
@MainActor @Observable
final class MacShortcutPractice {
    enum Shortcut: String, CaseIterable {
        case sidebar = "[", search = "K", compose = "L"

        var title: String {
            switch self {
            case .sidebar: "Toggle sidebar"
            case .search: "Search anywhere"
            case .compose: "Compose anywhere"
            }
        }

        init?(_ event: NSEvent) {
            guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return nil }
            if let key = Self(rawValue: event.charactersIgnoringModifiers?.uppercased() ?? "") {
                self = key
            } else {
                switch event.keyCode {
                case 33: self = .sidebar
                case 40: self = .search
                case 37: self = .compose
                default: return nil
                }
            }
        }
    }

    var active = false
    var tried = Set<Shortcut>()
    var complete: Bool { tried.count == Shortcut.allCases.count }
    var sidebarVisible = true
    var pins = false
    var last: Shortcut?
    var press = 0
    var keyPresses: [Shortcut: Int] = [:]

    var recording: String {
        switch last {
        case .sidebar: sidebarVisible ? "show" : "hide"
        case .search: "search"
        case .compose: pins ? "pin" : "task"
        case nil: "hide"
        }
    }

    func perform(_ shortcut: Shortcut) {
        tried.insert(shortcut)
        press += 1
        keyPresses[shortcut, default: 0] += 1
        if shortcut == .sidebar { sidebarVisible.toggle() }
        if shortcut == .compose {
            pins = last == .compose && !pins
        }
        last = shortcut
    }
}

struct MacShortcutLesson: View {
    @Environment(MacShortcutPractice.self) private var demo
    let calm: Bool
    private var hint: String {
        switch demo.last {
        case .sidebar: "Press ⌘[ again to \(demo.sidebarVisible ? "hide" : "show") the sidebar."
        case .search: "Search starts on this page, then expands across Rowe."
        case .compose: "\(demo.pins ? "New pin on Pins." : "New task on Tasks.") Press ⌘L to try \(demo.pins ? "Tasks" : "Pins")."
        case nil: "Press each shortcut or click a key pair."
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                ForEach(MacShortcutPractice.Shortcut.allCases, id: \.self) { key in
                    Button {
                        demo.perform(key)
                    } label: {
                        VStack(spacing: 8) {
                            HStack(spacing: 5) {
                                ForEach(["⌘", key.rawValue], id: \.self) { symbol in
                                    Text(symbol)
                                        .font(.system(size: 18, weight: .medium, design: .rounded))
                                        .frame(width: 38, height: 34)
                                        .background(.regularMaterial, in: .rect(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.primary.opacity(0.13)))
                                        .shadow(color: .black.opacity(0.12), radius: 1, y: 2)
                                }
                            }
                            .modifier(PracticeKeyPress(trigger: demo.keyPresses[key, default: 0], calm: calm))
                            RoweMacIconLabel(Text(key.title), icon: demo.tried.contains(key) ? "checkmark.circle.fill" : "circle")
                                .font(.callout.weight(.medium))
                        }
                        .frame(width: 150, height: 76)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Command \(key == .sidebar ? "left bracket" : key.rawValue), \(key.title)")
                    .accessibilityValue(demo.tried.contains(key) ? "Tried" : "Try now")
                }
            }
            OnboardingRecording(name: demo.recording, replay: demo.press, calm: calm, paused: demo.last == nil)
                .frame(width: 450, height: 310)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.1), radius: 12, y: 6)
            Text(hint).foregroundStyle(.secondary)
        }
    }
}

private struct PracticeKeyPress: ViewModifier {
    let trigger: Int
    let calm: Bool
    func body(content: Content) -> some View {
        content.phaseAnimator([false, true, false], trigger: trigger) { view, down in
            view.scaleEffect(down && !calm ? 0.91 : 1)
                .offset(y: down && !calm ? 3 : 0)
        } animation: { down in
            down ? .easeOut(duration: 0.08) : .spring(duration: 0.24)
        }
    }
}
