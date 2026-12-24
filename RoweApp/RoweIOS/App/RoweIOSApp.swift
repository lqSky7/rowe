import SwiftUI
import RoweCore

@main
struct RoweIOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = WorkspaceStore()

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
                    .onChange(of: scenePhase) { _, phase in
                        switch phase {
                        case .active:
                            store.handleAppBecameActive()
                            if store.focusBehavior.isEnabled {
                                IOSFocusManager.shared.importSharedDeviceActivityEvents()
                            }
                        case .background, .inactive:
                            Task { @MainActor in
                                await store.flushPendingPersistenceNow()
                            }
                            IOSLiveActivitySyncManager.shared.flushPendingOnBackground(store: store)
                        @unknown default:
                            break
                        }
                    }
            }
        }
    }
}
