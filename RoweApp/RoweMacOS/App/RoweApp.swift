import AppKit
import SwiftUI
import RoweCore

@main
struct RoweApp: App {
    @Environment(\.accessibilityReduceMotion) private var systemMotionReduced
    private var macMotionReduced: Bool { systemMotionReduced || store.settings.reduceAnimations }
    @NSApplicationDelegateAdaptor(RoweQuitDelegate.self) private var quitDelegate
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup("Rowe") {
            RoweWorkspaceLaunchGate(store: store) {
                CraftWindowShell(store: store)
                    .modifier(RoweMascotActivityScope(store: store))
            }
                // Apply to the full scene, including sheets presented above the shell.
                .environment(\.roweIconPack, store.settings.iconPack)
                .environment(\.roweAppReduceMotion, store.settings.reduceAnimations)
                .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
                .onAppear { quitDelegate.store = store }
                .roweWorkspaceWindowBounds()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    HapticsManager.shared.tap()
                    store.selectedSettingsSectionId = SettingsCategory.about.rawValue
                    store.navigate(to: .settings)
                    MacAppUpdater.shared.checkForUpdates(userInitiated: true)
                }
                .disabled(!store.hasLoadedFromDisk)
            }

            CommandGroup(replacing: .newItem) {
                Group {
                    Button("New Document") {
                        HapticsManager.shared.tap()
                        store.createDocument()
                    }
                    .keyboardShortcut("n", modifiers: .command)

                    Button("New Tab") {
                        HapticsManager.shared.tap()
                        store.openNewTab()
                    }
                    .keyboardShortcut("t", modifiers: .command)

                    Button("New Task") {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            store.activeTaskEditor = .create(defaultDate: Calendar.current.startOfDay(for: Date()))
                        }
                    }
                    .keyboardShortcut("j", modifiers: .command)

                    Button("New Task on Calendar") {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            if store.currentDestination == .pinboard {
                                store.isPinComposerPresented.toggle()
                            } else if store.activeTaskEditor != nil {
                                store.activeTaskEditor = nil
                            } else {
                                store.activeTaskEditor = .create(defaultDate: Calendar.current.startOfDay(for: Date()))
                            }
                        }
                    }
                    .keyboardShortcut("l", modifiers: .command)

                    Divider()

                    Button("Sync Now") {
                        guard store.isSignedIn else { return }
                        HapticsManager.shared.tap()
                        store.triggerManualSync()
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!store.isSignedIn)

                    Button("Close Tab") {
                        HapticsManager.shared.tap()
                        store.closeTab(id: store.activeTabId)
                    }
                    .keyboardShortcut("w", modifiers: .command)
                }
                .disabled(!store.hasLoadedFromDisk)
            }

            CommandGroup(replacing: .undoRedo) {
                Group {
                    Button("Undo") {
                        performContextAwareUndo()
                    }
                    .keyboardShortcut("z", modifiers: .command)

                    Button("Redo") {
                        performContextAwareRedo()
                    }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                }
                .disabled(!store.hasLoadedFromDisk)
            }

            CommandMenu("Navigate") {
                Group {
                    Button("Global Search") {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            store.isQuickOpenPresented.toggle()
                        }
                    }
                    .keyboardShortcut("k", modifiers: .command)

                    Button("Quick Open") {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            store.isQuickOpenPresented.toggle()
                        }
                    }
                    .keyboardShortcut("o", modifiers: .command)

                    Divider()

                    Button("All Documents") { store.navigate(to: .allDocs) }
                        .keyboardShortcut("1", modifiers: [.command, .option])
                    Button("Shared with Me") { store.navigate(to: .sharedWithMe) }
                        .keyboardShortcut("3", modifiers: [.command, .option])
                    Button("Tasks") { store.navigate(to: .tasks) }
                        .keyboardShortcut("4", modifiers: [.command, .option])
                    Button("Calendar") { store.navigate(to: .calendar) }
                        .keyboardShortcut("5", modifiers: [.command, .option])

                    Divider()

                    Button("Back") { store.goBack() }
                        .keyboardShortcut(.leftArrow, modifiers: .command)
                    Button("Forward") { store.goForward() }
                        .keyboardShortcut(.rightArrow, modifiers: .command)
                }
                .disabled(!store.hasLoadedFromDisk)
            }

            CommandMenu("View") {
                Group {
                    Button("Toggle Left Sidebar") {
                        HapticsManager.shared.toggle()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            store.toggleLeftSidebar()
                        }
                    }
                    .keyboardShortcut("[", modifiers: .command)

                    Button("Focus Mode") {
                        HapticsManager.shared.toggle()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                            store.isFocusMode.toggle()
                        }
                    }
                    .keyboardShortcut(".", modifiers: .command)
                }
                .disabled(!store.hasLoadedFromDisk)
            }

            CommandGroup(replacing: .appSettings) {
                Group {
                    Button("Settings…") {
                        HapticsManager.shared.tap()
                        store.navigate(to: .settings)
                    }
                    .keyboardShortcut(",", modifiers: .command)
                }
                .disabled(!store.hasLoadedFromDisk)
            }
        }
    }

    /// Routes Cmd+Z to native AppKit text undo when typing inside modals/TextFields/CodeBlocks,
    /// and to WorkspaceStore's block-snapshot undo when editing document blocks.
    private func shouldUseNativeTextUndo() -> Bool {
        if store.activeTaskEditor != nil || store.isQuickOpenPresented || store.activeDocument == nil {
            return true
        }
        if let responder = NSApp.keyWindow?.firstResponder {
            if responder is RoweNSTextView {
                return false
            }
            if responder is NSTextView || responder is NSText {
                return true
            }
        }
        return false
    }

    private func performContextAwareUndo() {
        if shouldUseNativeTextUndo() {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        } else if let doc = store.activeDocument {
            store.undo(in: doc.id)
        }
    }

    private func performContextAwareRedo() {
        if shouldUseNativeTextUndo() {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
        } else if let doc = store.activeDocument {
            store.redo(in: doc.id)
        }
    }
}

/// A willTerminate notification is too late to start an async disk write.
/// Defer once, then explicitly reply to AppKit. On error/timeout stay open;
/// a late completion can never acknowledge a later quit attempt.
@MainActor
private final class RoweQuitDelegate: NSObject, NSApplicationDelegate {
    weak var store: WorkspaceStore?
    private var attempt: UUID?
    private var watchdog: Task<Void, Never>?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if attempt != nil { return .terminateLater }
        guard let store, store.hasLoadedFromDisk else { return .terminateNow }
        let id = UUID()
        attempt = id
        watchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.finish(id, sender: sender, saved: false)
        }
        Task { @MainActor [weak self] in
            let saved = await store.saveLocallyForQuit()
            self?.finish(id, sender: sender, saved: saved)
        }
        return .terminateLater
    }

    private func finish(_ id: UUID, sender: NSApplication, saved: Bool) {
        guard id == attempt else { return }
        attempt = nil
        watchdog?.cancel()
        watchdog = nil
        sender.reply(toApplicationShouldTerminate: saved)
        guard !saved else { return }
        let alert = NSAlert()
        alert.messageText = "Rowe stayed open to protect your changes."
        alert.informativeText = "The local save didn’t finish. Check that your disk has space and try quitting again."
        if let window = sender.keyWindow ?? sender.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }
}
