import SwiftUI
import RoweCore

struct RoweOfflineLockMenuItem: View {
    @Bindable var store: WorkspaceStore
    let id: String
    var body: some View {
        if let status = store.offlineLockStatus(for: id) {
            RoweFunctionalLabel(Text(status == .deviceOnly ? "Locked · Only on This Device" : "Locked · Cloud Removal Pending"), symbol: "icloud.slash")
            if store.unlockedDocumentIds.contains(id) {
                Button(role: .destructive) {
                    store.requestOfflineLock(for: id, action: .deleteLocal)
                } label: {
                    RoweFunctionalLabel(Text("Delete Device Copy…"), symbol: "trash")
                }.disabled(status != .deviceOnly)
            }
        } else if store.canMakeOfflineLocked(docId: id) {
            Button {
                store.requestOfflineLock(for: id)
            } label: {
                RoweFunctionalLabel(Text("Keep Offline & Lock…"), symbol: "lock.icloud")
            }
        }
    }
}

struct RoweOfflineLockSheet: View {
    @Bindable var store: WorkspaceStore
    let request: OfflineLockRequest
    var onRemove: (String) -> Void = { _ in }
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var submitting = false
    private var deleting: Bool { request.action == .deleteLocal }
    private var validPIN: Bool {
        guard !pin.isEmpty, pin.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
        if let length = request.pinLength { return pin.utf8.count == length }
        return !deleting && (pin.utf8.count == 4 || pin.utf8.count == 6) && pin == confirmation
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RoweFunctionalLabel(Text(deleting ? "Delete Device Copy?" : "Keep Offline & Lock?"), symbol: deleting ? "trash" : "lock.icloud")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if deleting {
                    if store.isCurrentOfflineLockRequest(request), let doc = store.document(for: request.documentID) {
                        Text(doc.displayTitle).bold().privacySensitive()
                    }
                    Text("This permanently deletes the only copy in Rowe. It won’t go to Trash and cannot be restored. Enter your PIN again to confirm.")
                } else {
                    Text("Only this device will keep the document. It will use your vault PIN offline, hide previews, and stop uploading edits.")
                    Text("If it has synced, Rowe will remove the active cloud copy. Other devices lose access when they next sync. Without a connection, cloud removal stays pending until the server confirms it.")
                    Text("Earlier exports and backups may still contain copies. If you lose this device or its local data, Rowe cannot restore the document.")
                }
                secureInput(request.pinLength.map { "Enter your \($0)-digit PIN" } ?? "Choose a 4- or 6-digit PIN", text: $pin)
                if request.pinLength == nil && !deleting { secureInput("Confirm new PIN", text: $confirmation) }
                if let error { Text(error).foregroundStyle(.red).accessibilityLabel("Error: \(error)") }
                HStack {
                    Button("Cancel") { close() }.disabled(submitting)
                    Spacer()
                    Button(deleting ? "Delete Device Copy" : "Keep Offline & Lock", role: .destructive) { submit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!validPIN || submitting || !store.isCurrentOfflineLockRequest(request))
                }
            }.padding(24)
        }
        #if os(macOS)
        .frame(width: 490, height: deleting ? 330 : 460)
        #endif
        .interactiveDismissDisabled(submitting)
        .onChange(of: store.voiceOwnerGeneration) { _, _ in close() }
        .onDisappear { pin = ""; confirmation = "" }
    }
    private func secureInput(_ label: String, text: Binding<String>) -> some View {
        SecureField(label, text: text)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .textFieldStyle(.roundedBorder).privacySensitive().disabled(submitting)
    }
    private func close() {
        pin = ""; confirmation = ""
        if store.offlineLockRequest?.id == request.id { store.offlineLockRequest = nil }
    }
    private func submit() {
        guard !submitting, validPIN, store.isCurrentOfflineLockRequest(request) else { return }
        let value = pin
        pin = ""; confirmation = ""; submitting = true; error = nil
        Task { @MainActor in
            defer { submitting = false }
            guard store.isCurrentOfflineLockRequest(request) else { close(); return }
            do {
                if deleting {
                    try await store.deleteOfflineLocked(docId: request.documentID, pin: value)
                } else {
                    try await store.makeOfflineLocked(docId: request.documentID, pin: value)
                }
                guard store.voiceOwnerGeneration == request.ownerGeneration else { close(); return }
                if deleting { onRemove(request.documentID) }
                PinDecodedImageCache.shared.invalidateForDocumentPrivacy()
                #if os(iOS)
                await stackPreviewCache.invalidateForDocumentPrivacy()
                await IOSFocusManager.shared.invalidatePreview(for: request.documentID)
                await IOSLiveActivitySyncManager.shared.invalidateDocumentPreviews()
                #elseif os(macOS)
                FocusNudgeHUDController.shared.hidePreview(for: request.documentID)
                #endif
                close()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
