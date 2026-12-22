import Foundation

/// Owns the timer, never the sync operation it starts. A manual sync or a new edit
/// can supersede a sleeping timer without cancelling a request already on the wire.
@MainActor
final class DelayedCloudSync {
    private var pending: Task<Void, Never>?

    func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    @discardableResult
    func schedule(afterNanoseconds delay: UInt64, operation: @escaping @MainActor @Sendable () async -> Void) -> Task<Void, Never> {
        cancelPending()
        let timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            await operation()
        }
        pending = timer
        return timer
    }
}
