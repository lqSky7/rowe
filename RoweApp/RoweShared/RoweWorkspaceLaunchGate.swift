import SwiftUI
import RoweCore

/// Never mount interactive views (or their onAppear side effects) against seed data.
/// The first workspace frame uses the local snapshot. Network sync is not a gate.
struct RoweWorkspaceLaunchGate<Content: View>: View {
    let store: WorkspaceStore
    @ViewBuilder var content: () -> Content

    var body: some View {
        if store.hasLoadedFromDisk {
            content()
        } else {
            RoweWorkspaceLaunchSurface(store: store)
        }
    }
}

struct RoweWorkspaceLaunchSurface: View {
    let store: WorkspaceStore

    private var launchScheme: ColorScheme? {
        switch store.settings.appearanceMode {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            RoweIsometricArtwork(kind: .documents, size: 56, isPaused: true)
                .accessibilityLabel("Opening workspace")
            if store.workspaceLoadFailed {
                Text("Couldn’t open this workspace.")
                Text("Your saved file hasn’t been changed.").font(.caption)
                Button("Try Again") { store.retryWorkspaceLoad() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .preferredColorScheme(launchScheme)
    }
}
