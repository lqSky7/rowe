import Foundation

/// Captures blocks + editor selection/caret state so Cmd+Z / Shift+Cmd+Z restores focus accurately.
public struct EditorUndoSnapshot: Equatable, Sendable {
    public var blocks: [Block]
    public var activeBlockId: String?
    public var selectedBlockIds: Set<String>
    public var caretUTF16Offset: Int?
    /// Internal COW revision identity token from `RoweDocument.countRevision`.
    /// Lets `UndoCoordinator` detect identical or definitely-changed block arrays in O(1)
    /// without comparing thousands of blocks across 35 fields on every edit.
    internal var blockRevision: DocumentCountRevision?

    public init(
        blocks: [Block],
        activeBlockId: String?,
        selectedBlockIds: Set<String>,
        caretUTF16Offset: Int? = nil
    ) {
        self.blocks = blocks
        self.activeBlockId = activeBlockId
        self.selectedBlockIds = selectedBlockIds
        self.caretUTF16Offset = caretUTF16Offset
        self.blockRevision = nil
    }

    internal init(
        blocks: [Block],
        activeBlockId: String?,
        selectedBlockIds: Set<String>,
        caretUTF16Offset: Int? = nil,
        blockRevision: DocumentCountRevision?
    ) {
        self.blocks = blocks
        self.activeBlockId = activeBlockId
        self.selectedBlockIds = selectedBlockIds
        self.caretUTF16Offset = caretUTF16Offset
        self.blockRevision = blockRevision
    }

    public static func == (lhs: EditorUndoSnapshot, rhs: EditorUndoSnapshot) -> Bool {
        guard lhs.activeBlockId == rhs.activeBlockId,
              lhs.selectedBlockIds == rhs.selectedBlockIds,
              lhs.caretUTF16Offset == rhs.caretUTF16Offset else {
            return false
        }
        if let lr = lhs.blockRevision, let rr = rhs.blockRevision, lr === rr {
            return true
        }
        return lhs.blocks == rhs.blocks
    }
}

/// Snapshot-based undo/redo coordinator matching Craft's TimedUndoManager 1.0s typing coalesce window.
@MainActor
public final class UndoCoordinator<Snapshot: Equatable> {
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var maxDepth: Int
    private var lastPushTime: Date = .distantPast

    public init(maxDepth: Int = 100) {
        self.maxDepth = max(1, maxDepth)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    /// Dynamically adapts undo depth (e.g., tighter cap for multi-thousand-block documents
    /// to prevent hundreds of MB of `[Block]` array spine retention).
    public func setMaxDepth(_ newLimit: Int) {
        let clamped = max(1, newLimit)
        maxDepth = clamped
        if undoStack.count > clamped {
            undoStack.removeFirst(undoStack.count - clamped)
        }
        if redoStack.count > clamped {
            redoStack.removeFirst(redoStack.count - clamped)
        }
    }

    public func shouldCoalesce(window: TimeInterval) -> Bool {
        guard window > 0, !undoStack.isEmpty else { return false }
        return Date().timeIntervalSince(lastPushTime) < window
    }

    public func record(before snapshot: Snapshot, coalesceWindow: TimeInterval = 1.0, assumeChanged: Bool = false) {
        let now = Date()
        if let last = undoStack.last {
            // Check coalesce window FIRST so rapid typing in large documents is O(1)
            // instead of deep-comparing every block (including media payloads) on every keystroke.
            if coalesceWindow > 0 && now.timeIntervalSince(lastPushTime) < coalesceWindow {
                lastPushTime = now
                if !redoStack.isEmpty { redoStack.removeAll() }
                return
            }
            if !assumeChanged && last == snapshot { return }
        }
        undoStack.append(snapshot)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        if !redoStack.isEmpty { redoStack.removeAll() }
        lastPushTime = now
    }

    public func breakGrouping() {
        lastPushTime = .distantPast
    }

    public func undo(current: Snapshot) -> Snapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        if redoStack.count > maxDepth {
            redoStack.removeFirst(redoStack.count - maxDepth)
        }
        lastPushTime = .distantPast
        return previous
    }

    public func redo(current: Snapshot) -> Snapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        lastPushTime = .distantPast
        return next
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

public extension UndoCoordinator where Snapshot == EditorUndoSnapshot {
    /// Returns true when the last recorded undo snapshot shares the exact same COW block revision token.
    internal func lastSnapshotMatchesRevision(_ revision: DocumentCountRevision) -> Bool {
        guard let last = undoStack.last, let lastRev = last.blockRevision else { return false }
        return lastRev === revision
    }
}
