import SwiftUI
import RoweCore

@main
struct RoweIOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = WorkspaceStore()
    @State private var concealInactiveDocument = false

    var body: some Scene {
        WindowGroup {
            RoweWorkspaceLaunchGate(store: store) {
                IOSRootShellView(store: store)
                    .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
                    .environment(\.roweArtworkSuspended, scenePhase != .active)
                    .modifier(RoweMascotActivityScope(store: store))
                    .onAppear {
                        if store.focusBehavior.isEnabled {
                            IOSFocusManager.shared.configure(with: store)
                        } else {
                            IOSFocusManager.shared.stopScreenTimeMonitoring()
                        }
                        store.onTaskMutatedForLiveSync = { title in
                            IOSLiveActivitySyncManager.shared.syncTaskInBackground(store: store, taskTitle: title)
                        }
                    }
                    .onChange(of: store.focusBehavior.isEnabled) { _, enabled in
                        if enabled {
                            IOSFocusManager.shared.configure(with: store)
                        } else {
                            IOSFocusManager.shared.stopScreenTimeMonitoring()
                        }
                    }
                    .overlay {
                        if concealInactiveDocument && scenePhase != .active {
                            Color(uiColor: .systemBackground).ignoresSafeArea()
                                .overlay { RoweIcon("lock.fill", size: 22, pack: store.settings.iconPack) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Locked Document")
                                .accessibilityAddTraits(.isImage)
                        }
                    }
                    .onChange(of: scenePhase) { _, phase in
                        switch phase {
                        case .active:
                            concealInactiveDocument = false
                            store.handleAppBecameActive()
                            if store.focusBehavior.isEnabled {
                                IOSFocusManager.shared.importSharedDeviceActivityEvents()
                            }
                        case .background, .inactive:
                            if !store.unlockedDocumentIds.isEmpty { concealInactiveDocument = true }
                            store.sealOfflineDocumentsForPrivacy()
                            Task { @MainActor in
                                await store.flushPendingPersistenceNow()
                            }
                            IOSLiveActivitySyncManager.shared.flushPendingOnBackground(store: store)
                        @unknown default:
                            break
                        }
                    }
            }
            // Set the pack outside presentation modifiers so it reaches login,
            // PIN, and creation sheets as well as the normal shell.
            .environment(\.roweIconPack, store.settings.iconPack)
        }
    }
}
