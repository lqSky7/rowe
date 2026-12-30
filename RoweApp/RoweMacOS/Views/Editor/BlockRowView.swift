import AppKit
import SwiftUI
import RoweCore

private struct TableCellCoord: Hashable {
    let row: Int
    let col: Int
}

struct BlockRowView: View, Equatable {
    @Environment(\.colorScheme) private var effectiveColorScheme
    /// Non-bound store reference used strictly in action closures so SwiftUI never subscribes
    /// every visible BlockRowView to WorkspaceStore's @Observable document mutations!
    let store: WorkspaceStore
    let documentId: String
    let documentStyle: DocumentStyle
    let block: Block
    let listNumberIndex: Int
    let isBlockSelected: Bool
    let isBlockSelectionMode: Bool
    let isActiveBlock: Bool
    let targetedCaretRequest: BlockCaretRequest?
    let completedTaskStyle: CompletedTaskStyle
    let largeDocumentImages: Bool
    let prefersDarkCheckmark: Bool
    let reduceMotion: Bool
    let childDocument: RoweDocument?
    let childSubdocCount: Int
    var onOpenSlashMenu: (_ blockId: String, _ caretWindowRect: CGRect?) -> Void

    nonisolated static func == (lhs: BlockRowView, rhs: BlockRowView) -> Bool {
        lhs.documentId == rhs.documentId &&
        lhs.documentStyle == rhs.documentStyle &&
        lhs.block == rhs.block &&
        lhs.listNumberIndex == rhs.listNumberIndex &&
        lhs.isBlockSelected == rhs.isBlockSelected &&
        lhs.isBlockSelectionMode == rhs.isBlockSelectionMode &&
        lhs.isActiveBlock == rhs.isActiveBlock &&
        lhs.targetedCaretRequest?.id == rhs.targetedCaretRequest?.id &&
        lhs.completedTaskStyle == rhs.completedTaskStyle &&
        lhs.largeDocumentImages == rhs.largeDocumentImages &&
        lhs.prefersDarkCheckmark == rhs.prefersDarkCheckmark &&
        lhs.reduceMotion == rhs.reduceMotion &&
        lhs.childDocument?.id == rhs.childDocument?.id &&
        lhs.childDocument?.title == rhs.childDocument?.title &&
        lhs.childDocument?.updatedAt == rhs.childDocument?.updatedAt &&
        lhs.childSubdocCount == rhs.childSubdocCount
    }

    @State private var isHovered = false
    @State private var isDropTargeted = false
    @State private var collectionSearch = ""
    @State private var editingCellCoord: TableCellCoord?
    @State private var editingCollectionCellKey: String?
    @State private var renamingColumnId: String?
    @State private var renameColumnDraft: String = ""
    @FocusState private var focusedTableCell: TableCellCoord?

    private var effectiveFontFamily: FontFamily {
        block.fontOverride ?? documentStyle.fontFamily
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                blockHandle
                    .padding(.top, handleTopPadding)

                blockContentBody
                    .frame(maxWidth: .infinity, alignment: blockFrameAlignment)
            }
            .padding(.leading, CGFloat(block.indentLevel) * 24)
            .padding(.horizontal, 4)
            .padding(.top, 2 + blockTopSpacing)
            .padding(.bottom, 2 + blockBottomSpacing)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isBlockSelected
                            ? Color.accentColor.opacity(0.14)
                            : (isActiveBlock ? Color.primary.opacity(0.022) : Color.clear)
                    )
                    .animation(CraftTheme.hoverEase(reduceMotion: reduceMotion), value: isBlockSelected)
            }
            .overlay(alignment: .bottom) {
                if isDropTargeted {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(height: 2.5)
                        .padding(.leading, CGFloat(block.indentLevel) * 24 + 26)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, raw.hasPrefix("block:") else { return false }
                let sourceId = String(raw.dropFirst("block:".count))
                guard sourceId != block.id else { return false }
                HapticsManager.shared.boundarySnap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.reorderBlock(in: documentId, sourceId: sourceId, targetId: block.id, placeAfter: true)
                }
                return true
            } isTargeted: { targeted in
                if isDropTargeted != targeted {
                    isDropTargeted = targeted
                }
            }

            // Legacy nested subblocks (if any exist)
            if !block.subblocks.isEmpty && (block.listStyle != .toggle || block.isToggleExpanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(block.subblocks.enumerated()), id: \.element.id) { idx, child in
                        BlockRowView(
                            store: store,
                            documentId: documentId,
                            documentStyle: documentStyle,
                            block: child,
                            listNumberIndex: idx + 1,
                            isBlockSelected: false,
                            isBlockSelectionMode: isBlockSelectionMode,
                            isActiveBlock: false,
                            targetedCaretRequest: nil,
                            completedTaskStyle: completedTaskStyle,
                            largeDocumentImages: largeDocumentImages,
                            prefersDarkCheckmark: prefersDarkCheckmark,
                            reduceMotion: reduceMotion,
                            childDocument: nil,
                            childSubdocCount: 0,
                            onOpenSlashMenu: onOpenSlashMenu
                        )
                        .equatable()
                    }
                }
                .padding(.leading, 24)
                .transition(.roweUnblur)
            }
        }
    }

    private var blockTopSpacing: CGFloat {
        guard block.kind == .text else { return 0 }
        switch block.textStyle {
        case .title: return 10
        case .subtitle: return 7
        case .heading: return 7
        default: return 0
        }
    }

    private var blockBottomSpacing: CGFloat {
        guard block.kind == .text else { return 0 }
        switch block.textStyle {
        case .title: return 5
        case .subtitle: return 4
        case .heading: return 4
        default: return 0
        }
    }

    private var handleTopPadding: CGFloat {
        if block.kind == .line { return 6 }
        switch block.textStyle {
        case .title: return 5
        case .subtitle: return 4
        case .heading: return 3
        default: return 1
        }
    }

    private var blockHandle: some View {
        let showSelector = isHovered || isBlockSelected || isBlockSelectionMode
        let prefersDarkCheck = prefersDarkCheckmark

        return ZStack {
            if isBlockSelected {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 17, height: 17)
                RoweIcon("checkmark", size: 9, weight: .bold)
                    .foregroundStyle(prefersDarkCheck ? Color.black.opacity(0.88) : Color.white)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            } else {
                Circle()
                    .strokeBorder(
                        pageInkColor.opacity(isHovered ? 0.52 : 0.28),
                        lineWidth: 1.5
                    )
                    .background(
                        Circle()
                            .fill(isHovered ? pageInkColor.opacity(0.06) : Color.clear)
                    )
                    .frame(width: 17, height: 17)
            }
        }
        .opacity(showSelector ? 1.0 : 0.0)
        .scaleEffect(showSelector ? 1.0 : 0.85)
        .animation(.spring(response: 0.2, dampingFraction: 0.78), value: isBlockSelected)
        .animation(.easeOut(duration: 0.14), value: showSelector)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .draggable("block:\(block.id)") {
            HStack(spacing: 6) {
                RoweIcon("line.3.horizontal", size: 11)
                    .foregroundStyle(.secondary)
                Text(block.content.isEmpty ? "Block" : String(block.content.prefix(36)))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .onTapGesture {
            HapticsManager.shared.tap()
            let flags = NSEvent.modifierFlags
            NSApp.keyWindow?.makeFirstResponder(nil)
            if flags.contains(.shift) {
                store.extendBlockSelection(in: documentId, to: block.id)
            } else if flags.contains(.command) || isBlockSelectionMode {
                store.toggleBlockSelection(block.id)
            } else {
                store.selectSingleBlock(block.id)
            }
        }
        .contextMenu {
            Button("Open Command Menu (/)") { onOpenSlashMenu(block.id, nil) }
            Button("Duplicate") { store.duplicateBlock(in: documentId, blockId: block.id) }
            Button("Move Up") { store.moveBlock(in: documentId, blockId: block.id, offset: -1) }
            Button("Move Down") { store.moveBlock(in: documentId, blockId: block.id, offset: 1) }
            Divider()
            Button("Delete Block", role: .destructive) {
                HapticsManager.shared.destructive()
                store.deleteBlock(in: documentId, blockId: block.id)
            }
        }
        .help("Click to select · Drag to reorder · Right-click for options")
    }

    private func inactiveLightweightTextView(_ visibleBlock: Block, sourceStart: Int = 0, shouldStrike: Bool,
                                             inlineMath: [RoweMathReading.InlineEquation] = []) -> some View {
        RoweStaticBlockTextView(
            block: visibleBlock,
            fontFamily: effectiveFontFamily,
            textColor: resolvedNSColor,
            isStruckCompletedTask: shouldStrike,
            inlineMath: inlineMath,
            dark: effectiveColorScheme == .dark,
            onTapCharacterIndex: { offset in
                store.enterInlineEditing(blockId: block.id, utf16Offset: sourceStart + offset)
            }
        )
    }
    private var blockFrameAlignment: Alignment {
        switch block.alignment {
        case .leading, .justified: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    @ViewBuilder
    private var blockContentBody: some View {
        switch block.kind {
        case .line:
            separatorView
        case .code:
            codeBlockView
        case .image:
            imageBlockView
        case .audio:
            audioBlockView
        case .table:
            tableBlockView
        case .objectList:
            collectionBlockView
        case .url:
            urlBlockView
        default:
            if block.isSubdocumentBlock {
                subdocumentBlockView
            } else {
                textBlockView
            }
        }
    }

    @ViewBuilder
    private var subdocumentBlockView: some View {
        let childDoc = childDocument
        let titleText = {
            let t = (childDoc?.title ?? block.content).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? (block.textStyle == .pageCard ? "Untitled Card" : "Untitled Page") : t
        }()
        let isCard = block.textStyle == .pageCard
        let subCount = childSubdocCount
        let blockCount = childDoc?.blocks.reduce(0) { $0 + (($1.deletedAt == nil && !$1.isEmptyPlainBody) ? 1 : 0) } ?? 0

        Button {
            HapticsManager.shared.tap()
            if let childId = childDoc?.id {
                store.navigate(to: .document(childId))
            } else {
                _ = store.convertBlockToSubdocument(docId: block.documentId, blockId: block.id, style: block.textStyle, openImmediately: true)
            }
        } label: {
            if isCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        RoweIcon("rectangle.on.rectangle", size: 13.5, weight: .semibold)
                            .foregroundStyle(Color.accentColor)
                        Text(titleText)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(pageInkColor)
                            .lineLimit(1)
                        Spacer()
                        if subCount > 0 {
                            RoweMacIconLabel(Text("\(subCount)"), icon: "doc.on.doc", size: 11)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        RoweIcon("chevron.right", size: 11, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                    if let snippet = childDoc?.previewSnippet, !snippet.isEmpty, snippet != "Empty Document" {
                        Text(snippet)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else {
                        Text("\(blockCount) \(blockCount == 1 ? "block" : "blocks")")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                HStack(spacing: 9) {
                    RoweIcon("doc.plaintext", size: 13.5, weight: .medium)
                        .foregroundStyle(.secondary)
                    Text(titleText)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(pageInkColor)
                        .lineLimit(1)
                    Spacer()
                    if subCount > 0 {
                        Text("\(subCount) \(subCount == 1 ? "page" : "pages")")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    RoweIcon("chevron.right", size: 11, weight: .semibold)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open \(isCard ? "Card" : "Page")") {
                if let childId = childDoc?.id {
                    store.navigate(to: .document(childId))
                } else {
                    _ = store.convertBlockToSubdocument(docId: block.documentId, blockId: block.id, style: block.textStyle, openImmediately: true)
                }
            }
            Button(isCard ? "Convert to Page" : "Convert to Card") {
                let nextStyle: BlockTextStyle = isCard ? .pageRegular : .pageCard
                _ = store.convertBlockToSubdocument(docId: block.documentId, blockId: block.id, style: nextStyle, openImmediately: false)
            }
            Divider()
            Button("Delete", role: .destructive) {
                store.deleteBlock(in: block.documentId, blockId: block.id)
            }
        }
    }

    // MARK: - Native AppKit Text / Todo / Toggle / Card Block

    private var pageInkColor: Color {
        if let hex = documentStyle.safeTextColorHex {
            return Color(hex: hex)
        }
        return .primary
    }

    private var resolvedNSColor: NSColor {
        if block.color != .primary {
            return NSColor(hex: block.color.hex)
        }
        if let hex = documentStyle.safeTextColorHex {
            return NSColor(hex: hex)
        }
        return NSColor.labelColor
    }

    private var textBlockView: some View {
        let taskState = block.task?.state ?? .pending
        let isCompletedTask = block.listStyle == .todo && taskState != .pending
        let shouldStrike = isCompletedTask && completedTaskStyle == .strikethrough
        let reading = isActiveBlock || targetedCaretRequest != nil ? nil :
            RoweMathReading.readingRows(in: block, canRender: RoweMathView.canRender)

        return HStack(alignment: .top, spacing: 8) {
            listPrefixView

            VStack(alignment: .leading, spacing: 4) {
                if let reading {
                    mathReadingRows(reading, shouldStrike: shouldStrike)
                } else {
                ZStack(alignment: .topLeading) {
                    if block.content.isEmpty && isActiveBlock && block.textStyle == .body && block.listStyle == .none {
                        Text("Type '/' for commands…")
                            .font(CraftTheme.font(for: .body, family: effectiveFontFamily))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                    } else if block.content.isEmpty && block.textStyle != .body {
                        Text(block.textStyle.displayName)
                            .font(CraftTheme.font(for: block.textStyle, family: effectiveFontFamily, isBold: block.isBold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                    }

                    if isActiveBlock || targetedCaretRequest != nil {
                        RoweBlockTextView(
                            block: block,
                            fontFamily: effectiveFontFamily,
                            textColor: resolvedNSColor,
                            isStruckCompletedTask: shouldStrike,
                            isActiveBlock: isActiveBlock,
                            caretRequest: targetedCaretRequest,
                            onContentChange: { newText, newRuns, caretOffset in
                                store.activeCaretUTF16Offset = caretOffset
                                store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                    blk.content = newText
                                    blk.runs = newRuns
                                }
                            },
                            onSelectionRangeChange: { offset, length in
                                store.activeCaretUTF16Offset = offset
                                store.activeSelectionLength = length
                            },
                            onFocusGained: {
                                if store.activeBlockId != block.id {
                                    store.activeBlockId = block.id
                                }
                                if !store.selectedBlockIds.isEmpty {
                                    store.selectedBlockIds.removeAll()
                                }
                                if store.editorSelectionMode != .inlineSelection {
                                    store.editorSelectionMode = .inlineSelection
                                }
                            },
                            onReturnSplit: { utf16Offset in
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                                    store.splitBlock(in: documentId, blockId: block.id, atUTF16Offset: utf16Offset)
                                }
                            },
                            onCmdReturn: {
                                if block.listStyle == .todo {
                                    let next: TaskCompletionState = (block.task?.state ?? .pending) == .pending ? .completed : .pending
                                    if next == .completed { HapticsManager.shared.taskComplete() } else { HapticsManager.shared.tap() }
                                    store.setTaskState(docId: documentId, blockId: block.id, state: next)
                                } else if block.listStyle == .toggle {
                                    HapticsManager.shared.toggle()
                                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.isToggleExpanded.toggle() }
                                    }
                                }
                            },
                            onBackspaceAtStart: {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                                    store.backspaceAtStart(in: documentId, blockId: block.id)
                                }
                            },
                            onForwardDeleteAtEnd: {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                                    store.forwardDeleteAtEnd(in: documentId, blockId: block.id)
                                }
                            },
                            onIndent: { delta in
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                                    store.indentBlocks(in: documentId, blockIds: [block.id], delta: delta)
                                }
                            },
                            onMoveVertical: { direction, desiredX, extendSelection in
                                store.focusAdjacentBlock(
                                    in: documentId,
                                    from: block.id,
                                    direction: direction,
                                    desiredX: desiredX,
                                    extendSelection: extendSelection
                                )
                            },
                            onEscalateSelectAll: {
                                HapticsManager.shared.tap()
                                store.selectAllBlocks(in: documentId)
                            },
                            onEscapeToBlockSelection: {
                                HapticsManager.shared.tap()
                                store.selectSingleBlock(block.id)
                            },
                            onOpenSlashMenu: { caretWindowRect in
                                onOpenSlashMenu(block.id, caretWindowRect)
                            },
                            onApplyPrefixTransform: { transform in
                                applyPrefixTransform(transform)
                            },
                            onPasteContent: { offset, length, text, html in
                                store.pasteContent(
                                    in: documentId,
                                    blockId: block.id,
                                    atUTF16Offset: offset,
                                    selectionLength: length,
                                    text: text,
                                    html: html
                                )
                            },
                            onPasteImage: { image in
                                if let b64 = DocumentEditorView.encodeImageToBase64(image) {
                                    HapticsManager.shared.tap()
                                    _ = store.insertImageBlock(in: documentId, after: block.id, imageBase64: b64)
                                }
                            },
                            onRegisterPendingFlush: { handler in
                                store.pendingTextFlushHandler = handler
                            }
                        )
                    } else {
                        inactiveLightweightTextView(block, shouldStrike: shouldStrike)
                    }
                }
                }
            }
        }
        .padding(.leading, block.decoration == .focus ? 12 : (block.decoration == .block ? 12 : 0))
        .padding(.vertical, block.decoration == .block || block.textStyle == .pageCard ? 10 : 2)
        .padding(.trailing, block.decoration == .block || block.textStyle == .pageCard ? 12 : 0)
        .background {
            if block.decoration == .block || block.textStyle == .pageCard {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            }
        }
        .overlay(alignment: .leading) {
            if block.decoration == .focus {
                Capsule()
                    .fill(Color.accentColor.opacity(0.8))
                    .frame(width: 3.5)
                    .padding(.vertical, 2)
            }
        }
    }

    private func applyPrefixTransform(_ transform: RoweBlockTextView.BlockPrefixTransform) {
        HapticsManager.shared.tap()
        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
            switch transform {
            case .textStyle(let style):
                store.updateBlock(in: documentId, blockId: block.id) { $0.textStyle = style }
            case .listStyle(let style, let checked, let number):
                store.updateBlock(in: documentId, blockId: block.id) { blk in
                    blk.listStyle = style
                    blk.userDefinedListNumber = number
                    if style == .todo {
                        blk.task = TaskMetadata(state: checked ? .completed : .pending)
                    }
                }
            case .decoration(let dec):
                store.updateBlock(in: documentId, blockId: block.id) { $0.decoration = dec }
            case .separator:
                store.insertOrUpdateSeparator(in: documentId, after: block.id, style: documentStyle.separatorStyle)
            case .codeBlock:
                let code = Block(documentId: documentId, kind: .code, content: "", codeLanguage: "swift")
                _ = store.insertStructuredBlock(in: documentId, after: block.id, block: code, focusTrailingBody: false)
            }
        }
    }

    @ViewBuilder
    private var listPrefixView: some View {
        switch block.listStyle {
        case .none:
            EmptyView()
        case .bullet:
            Circle()
                .fill(Color.primary.opacity(0.65))
                .frame(width: 5.5, height: 5.5)
                .padding(.top, 9.5)
        case .numbered:
            Text("\(listNumberIndex).")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 20, alignment: .trailing)
                .padding(.top, 2)
        case .todo:
            TaskCheckboxControl(
                state: block.task?.state ?? .pending,
                prefersDarkCheckmark: prefersDarkCheckmark,
                reduceMotion: reduceMotion
            ) { newState in
                store.setTaskState(docId: documentId, blockId: block.id, state: newState)
            }
            .padding(.top, 1.5)
        case .toggle:
            Button {
                HapticsManager.shared.toggle()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.isToggleExpanded.toggle() }
                }
            } label: {
                RoweIcon("arrowtriangle.right.fill", size: 9)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(block.isToggleExpanded ? 90 : 0))
                    .animation(.spring(response: 0.25, dampingFraction: 0.78), value: block.isToggleExpanded)
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(block.isToggleExpanded ? "Collapse block" : "Expand block"))
            .buttonStyle(.plain)
        }
    }

    // MARK: - Selectable Separator, Code, URL

    private var separatorView: some View {
        let effectiveStyle: SeparatorStyle = (block.separatorStyle == .regular && (documentStyle.separatorStyle == .washi || documentStyle.separatorStyle == .doodle))
            ? documentStyle.separatorStyle
            : block.separatorStyle
        let ink = pageInkColor

        return Group {
            switch effectiveStyle {
            case .light:
                Rectangle().fill(ink.opacity(0.16)).frame(height: 1)
            case .regular:
                Rectangle().fill(ink.opacity(0.28)).frame(height: 1.5)
            case .strong:
                Rectangle().fill(ink.opacity(0.52)).frame(height: 2.5)
            case .dotted:
                HStack(spacing: 8) {
                    Spacer()
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(ink.opacity(0.45)).frame(width: 4, height: 4)
                    }
                    Spacer()
                }
            case .wave:
                Text("〰〰〰〰〰")
                    .font(.system(size: 12))
                    .foregroundStyle(ink.opacity(0.55))
                    .frame(maxWidth: .infinity)
            case .doodle:
                DoodleSeparatorView(color: ink)
            case .washi:
                WashiTapeSeparatorView(
                    patternId: documentStyle.washiPatternId ?? "peachy_peach",
                    customImageBase64: documentStyle.customWashiBase64,
                    height: 24
                )
            case .pageBreak:
                HStack(spacing: 8) {
                    Rectangle().fill(ink.opacity(0.18)).frame(height: 1)
                    Text("PAGE BREAK")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.45))
                    Rectangle().fill(ink.opacity(0.18)).frame(height: 1)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            HapticsManager.shared.tap()
            NSApp.keyWindow?.makeFirstResponder(nil)
            let flags = NSEvent.modifierFlags
            if flags.contains(.shift) {
                store.extendBlockSelection(in: documentId, to: block.id)
            } else if flags.contains(.command) {
                store.toggleBlockSelection(block.id)
            } else {
                store.selectSingleBlock(block.id)
            }
        }
    }

    private var codeBlockView: some View {
        let isLightPaper = documentStyle.explicitPaperIsLight ?? (effectiveColorScheme == .light)
        let detectedLang = RoweSyntaxHighlighter.detectLanguage(for: block.content, hint: block.codeLanguage)
        let codeBaseInk: NSColor = isLightPaper ? NSColor(hex: "#2B2F36") : NSColor(hex: "#E6EAF0")

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                RoweGlassMenuPicker(
                    items: RoweSyntaxHighlighter.supportedLanguages,
                    selection: Binding(
                        get: { block.codeLanguage.isEmpty ? "auto" : block.codeLanguage.lowercased() },
                        set: { lang in
                            store.updateBlock(in: documentId, blockId: block.id) { $0.codeLanguage = lang }
                        }
                    ),
                    titleForItem: { lang in
                        if lang == "auto" {
                            return "Auto (\(detectedLang.capitalized))"
                        }
                        switch lang {
                        case "javascript": return "JavaScript"
                        case "typescript": return "TypeScript"
                        case "json": return "JSON"
                        case "sql": return "SQL"
                        default: return lang.capitalized
                        }
                    }
                )

                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(block.content, forType: .string)
                } label: {
                    RoweMacIconLabel(Text("Copy"), icon: "doc.on.doc", size: 11)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(RowePressScaleButtonStyle())
            }
            if isActiveBlock {
                RoweCodeTextView(
                    code: block.content,
                    language: block.codeLanguage,
                    isLightPaper: isLightPaper,
                    baseInkColor: codeBaseInk,
                    onCodeChange: { newVal in
                        store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { $0.content = newVal }
                    },
                    onFocusGained: {
                        store.activeBlockId = block.id
                    }
                )
            } else {
                Text(block.content.isEmpty ? "Code…" : block.content)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(block.content.isEmpty ? Color(nsColor: codeBaseInk).opacity(0.42) : Color(nsColor: codeBaseInk))
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isLightPaper ? Color.black.opacity(0.045) : Color.white.opacity(0.055))
        )
        .onTapGesture {
            store.activeBlockId = block.id
        }
    }

    @ViewBuilder
    private var imageBlockView: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let b64 = block.imageBase64, !b64.isEmpty {
                MacCachedDocumentImageView(
                    blockId: block.id,
                    base64: b64,
                    largeDocumentImages: largeDocumentImages,
                    pageInkColor: pageInkColor,
                    onDelete: { store.deleteBlock(in: documentId, blockId: block.id) }
                )
            } else {
                HStack(spacing: 8) {
                    RoweIcon("photo", size: 15)
                        .foregroundStyle(pageInkColor.opacity(0.45))
                    Text("Image unavailable")
                        .font(.system(size: 12.5))
                        .foregroundStyle(pageInkColor.opacity(0.55))
                }
                .padding(14)
                .frame(maxWidth: 360, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(pageInkColor.opacity(0.05)))
            }
            TextField("Add caption…", text: Binding(
                get: { block.content },
                set: { val in store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { $0.content = val } }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(pageInkColor.opacity(0.58))
        }
        .padding(.vertical, 6)
        .onTapGesture {
            store.selectSingleBlock(block.id)
        }
    }

    private var audioBlockView: some View {
        RoweVoiceBlockCard(
            blockId: block.id,
            title: block.content,
            audioBase64: block.audioBase64,
            durationSeconds: block.audioDurationSeconds ?? 0,
            waveformSamples: block.audioWaveformSamples ?? [],
            inkColor: pageInkColor,
            onDelete: {
                HapticsManager.shared.destructive()
                store.deleteBlock(in: documentId, blockId: block.id)
            }
        )
        .padding(.vertical, 6)
    }

    private var urlBlockView: some View {
        HStack(spacing: 10) {
            RoweIcon("link.circle.fill", size: 18)
                .foregroundStyle(.secondary)
            TextField("https://...", text: Binding(
                get: { block.urlString ?? block.content },
                set: { val in
                    store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) {
                        $0.urlString = val
                        $0.content = val
                    }
                }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .foregroundStyle(pageInkColor)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        .onTapGesture {
            store.selectSingleBlock(block.id)
        }
    }

    // MARK: - Intuitive Table Block with Edge '+' Strips, Arrow Controls & Tab/Return Navigation

    private func columnLetter(_ col: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if col < letters.count { return String(letters[col]) }
        return "C\(col + 1)"
    }

    private func focusTableCell(_ coord: TableCellCoord?, in table: TableData) {
        guard let coord else {
            editingCellCoord = nil
            focusedTableCell = nil
            return
        }
        let r = max(0, min(coord.row, table.cells.count - 1))
        let maxCol = (table.cells.first?.count ?? 1) - 1
        let c = max(0, min(coord.col, maxCol))
        let clamped = TableCellCoord(row: r, col: c)
        store.activeBlockId = block.id
        editingCellCoord = clamped
        DispatchQueue.main.async {
            focusedTableCell = clamped
        }
    }

    private func advanceTableCellTab(from coord: TableCellCoord, backwards: Bool, table: TableData) {
        let rows = table.cells.count
        let cols = table.cells.first?.count ?? 1
        if backwards {
            if coord.col > 0 {
                focusTableCell(TableCellCoord(row: coord.row, col: coord.col - 1), in: table)
            } else if coord.row > 0 {
                focusTableCell(TableCellCoord(row: coord.row - 1, col: cols - 1), in: table)
            }
        } else {
            if coord.col + 1 < cols {
                focusTableCell(TableCellCoord(row: coord.row, col: coord.col + 1), in: table)
            } else if coord.row + 1 < rows {
                focusTableCell(TableCellCoord(row: coord.row + 1, col: 0), in: table)
            } else {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendRow() }
                let nextCoord = TableCellCoord(row: rows, col: 0)
                editingCellCoord = nextCoord
                DispatchQueue.main.async { focusedTableCell = nextCoord }
            }
        }
    }

    private func advanceTableCellReturn(from coord: TableCellCoord, table: TableData) {
        let rows = table.cells.count
        if coord.row + 1 < rows {
            focusTableCell(TableCellCoord(row: coord.row + 1, col: coord.col), in: table)
        } else {
            store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendRow() }
            let nextCoord = TableCellCoord(row: rows, col: coord.col)
            editingCellCoord = nextCoord
            DispatchQueue.main.async { focusedTableCell = nextCoord }
        }
    }

    private static let tableWidthCache: NSCache<NSString, NSArray> = {
        let c = NSCache<NSString, NSArray>()
        c.countLimit = 256
        return c
    }()

    private func computedTableColumnWidths(table: TableData, evaluated: [[EvaluatedTableCell]]?) -> [CGFloat] {
        let colCount = table.cells.first?.count ?? 1
        var hasher = Hasher()
        hasher.combine(table.hasHeaderRow)
        hasher.combine(table.hasHeaderColumn)
        hasher.combine(table.cells.count)
        hasher.combine(colCount)
        for rowIdx in 0..<table.cells.count {
            let row = table.cells[rowIdx]
            for colIdx in 0..<min(colCount, row.count) {
                hasher.combine(row[colIdx].rawContent)
                if let ev = evaluated, rowIdx < ev.count, colIdx < ev[rowIdx].count {
                    hasher.combine(ev[rowIdx][colIdx].displayText)
                }
            }
        }
        let cacheKey = "\(block.id)-\(hasher.finalize())" as NSString
        if let cached = Self.tableWidthCache.object(forKey: cacheKey) as? [CGFloat], cached.count == colCount {
            return cached
        }

        let baseMin: CGFloat = colCount <= 2 ? 220 : (colCount == 3 ? 180 : 148)
        let maxColWidth: CGFloat = 460
        let regularFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let headerFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        var widths = Array(repeating: baseMin, count: colCount)

        for rowIdx in 0..<table.cells.count {
            let row = table.cells[rowIdx]
            for colIdx in 0..<min(colCount, row.count) {
                let isHeader = (rowIdx == 0 && table.hasHeaderRow) || (colIdx == 0 && table.hasHeaderColumn)
                let font = isHeader ? headerFont : regularFont
                let raw = row[colIdx].rawContent
                let evalText = (evaluated != nil && rowIdx < evaluated!.count && colIdx < evaluated![rowIdx].count)
                    ? evaluated![rowIdx][colIdx].displayText
                    : raw
                let rawW = (raw as NSString).size(withAttributes: [.font: font]).width
                let evalW = (evalText as NSString).size(withAttributes: [.font: font]).width
                let needed = ceil(max(rawW, evalW)) + 34
                widths[colIdx] = min(maxColWidth, max(widths[colIdx], needed))
            }
        }
        Self.tableWidthCache.setObject(widths as NSArray, forKey: cacheKey)
        return widths
    }

    @ViewBuilder
    private var tableBlockView: some View {
        if let table = block.tableData {
            RoweEvaluatedTable(table: table) { evaluated in
                renderedTable(evaluated: evaluated)
            }
        }
    }

    @ViewBuilder
    private func renderedTable(evaluated: [[EvaluatedTableCell]]?) -> some View {
        if let table = block.tableData {
            let rowCount = table.cells.count
            let colCount = table.cells.first?.count ?? 1
            let colWidths = computedTableColumnWidths(table: table, evaluated: evaluated)
            let totalGridWidth = colWidths.reduce(0, +) + 28
            let activeCoord = editingCellCoord
            let showControls = activeCoord != nil

            VStack(alignment: .leading, spacing: 6) {
                if showControls {
                    tableContextualControlBar(table: table, activeCoord: activeCoord, rowCount: rowCount, colCount: colCount)
                        .transition(.opacity)
                }

                if activeCoord == nil {
                    RoweStaticTableView(
                        table: table,
                        evaluated: evaluated,
                        colWidths: colWidths,
                        inkColor: resolvedNSColor,
                        onTapCell: { row, col in
                            HapticsManager.shared.tap()
                            focusTableCell(TableCellCoord(row: row, col: col), in: table)
                        }
                    )
                } else {
                RowePassThroughHorizontalScrollContainer(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 4) {
                            VStack(spacing: 0) {
                                // Subtle spreadsheet column header strip with inline <- / -> / + arrows when active
                                HStack(spacing: 0) {
                                    Text("")
                                        .frame(width: 28, height: 22)
                                    ForEach(0..<colCount, id: \.self) { colIdx in
                                        let isColActive = activeCoord?.col == colIdx
                                        HStack(spacing: 3) {
                                            if isColActive && colCount > 1 {
                                                Button {
                                                    guard colIdx > 0 else { return }
                                                    HapticsManager.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveColumn(from: colIdx, to: colIdx - 1)
                                                    }
                                                    editingCellCoord = TableCellCoord(row: activeCoord?.row ?? 0, col: colIdx - 1)
                                                    focusedTableCell = editingCellCoord
                                                } label: {
                                                    RoweIcon("arrow.left", size: 8.5, weight: .bold)
                                                }
                                                .accessibilityLabel(Text("Move Column Left"))
                                                .buttonStyle(.plain)
                                                .disabled(colIdx == 0)
                                                .opacity(colIdx == 0 ? 0.25 : 0.85)
                                                .help("Move Column Left")
                                            }

                                            Spacer(minLength: 0)
                                            Text(columnLetter(colIdx))
                                                .font(.system(size: 10, weight: isColActive ? .bold : .medium, design: .rounded))
                                                .foregroundStyle(isColActive ? Color.accentColor : pageInkColor.opacity(0.45))
                                            Spacer(minLength: 0)

                                            if isColActive && colCount > 1 {
                                                Button {
                                                    guard colIdx + 1 < colCount else { return }
                                                    HapticsManager.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveColumn(from: colIdx, to: colIdx + 1)
                                                    }
                                                    editingCellCoord = TableCellCoord(row: activeCoord?.row ?? 0, col: colIdx + 1)
                                                    focusedTableCell = editingCellCoord
                                                } label: {
                                                    RoweIcon("arrow.right", size: 8.5, weight: .bold)
                                                }
                                                .accessibilityLabel(Text("Move Column Right"))
                                                .buttonStyle(.plain)
                                                .disabled(colIdx >= colCount - 1)
                                                .opacity(colIdx >= colCount - 1 ? 0.25 : 0.85)
                                                .help("Move Column Right")
                                            }
                                        }
                                        .padding(.horizontal, 6)
                                        .frame(width: colWidths[colIdx], height: 22)
                                        .background(isColActive ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.025))
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            focusTableCell(TableCellCoord(row: activeCoord?.row ?? 0, col: colIdx), in: table)
                                        }
                                    }
                                }
                                .overlay(alignment: .bottom) { Divider().opacity(0.25) }

                                ForEach(0..<rowCount, id: \.self) { rowIdx in
                                    let isRowActive = activeCoord?.row == rowIdx
                                    HStack(spacing: 0) {
                                        // Row gutter with row number & quick Up / Down arrows when active
                                        VStack(spacing: 1) {
                                            if isRowActive && rowCount > 1 && rowIdx > 0 {
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveRow(from: rowIdx, to: rowIdx - 1)
                                                    }
                                                    editingCellCoord = TableCellCoord(row: rowIdx - 1, col: activeCoord?.col ?? 0)
                                                    focusedTableCell = editingCellCoord
                                                } label: {
                                                    RoweIcon("chevron.up", size: 7.5, weight: .bold)
                                                }
                                                .accessibilityLabel(Text("Move Row Up"))
                                                .buttonStyle(.plain)
                                                .help("Move Row Up")
                                            }
                                            Text("\(rowIdx + 1)")
                                                .font(.system(size: 9.5, weight: isRowActive ? .bold : .medium, design: .monospaced))
                                                .foregroundStyle(isRowActive ? Color.accentColor : pageInkColor.opacity(0.42))
                                            if isRowActive && rowCount > 1 && rowIdx + 1 < rowCount {
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveRow(from: rowIdx, to: rowIdx + 1)
                                                    }
                                                    editingCellCoord = TableCellCoord(row: rowIdx + 1, col: activeCoord?.col ?? 0)
                                                    focusedTableCell = editingCellCoord
                                                } label: {
                                                    RoweIcon("chevron.down", size: 7.5, weight: .bold)
                                                }
                                                .accessibilityLabel(Text("Move Row Down"))
                                                .buttonStyle(.plain)
                                                .help("Move Row Down")
                                            }
                                        }
                                        .frame(width: 28)
                                        .frame(maxHeight: .infinity)
                                        .background(isRowActive ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.025))
                                        .overlay(Rectangle().stroke(Color.primary.opacity(0.09), lineWidth: 0.5))

                                        ForEach(0..<table.cells[rowIdx].count, id: \.self) { colIdx in
                                            let coord = TableCellCoord(row: rowIdx, col: colIdx)
                                            let cell = table.cells[rowIdx][colIdx]
                                            let isHeader = (rowIdx == 0 && table.hasHeaderRow) || (colIdx == 0 && table.hasHeaderColumn)
                                            let isEditing = activeCoord == coord
                                            let evalDisplay = (evaluated != nil && rowIdx < evaluated!.count && colIdx < evaluated![rowIdx].count)
                                                ? evaluated![rowIdx][colIdx].displayText
                                                : cell.rawContent

                                            Group {
                                                if isEditing {
                                                    TextField("", text: Binding(
                                                        get: { cell.rawContent },
                                                        set: { newVal in
                                                            store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                                                if rowIdx < (blk.tableData?.cells.count ?? 0),
                                                                   colIdx < (blk.tableData?.cells[rowIdx].count ?? 0) {
                                                                    blk.tableData?.cells[rowIdx][colIdx].rawContent = newVal
                                                                }
                                                            }
                                                        }
                                                    ))
                                                    .textFieldStyle(.plain)
                                                    .focused($focusedTableCell, equals: coord)
                                                    .onSubmit {
                                                        advanceTableCellReturn(from: coord, table: table)
                                                    }
                                                    .onKeyPress(.tab) {
                                                        let shift = NSEvent.modifierFlags.contains(.shift)
                                                        advanceTableCellTab(from: coord, backwards: shift, table: table)
                                                        return .handled
                                                    }
                                                    .onKeyPress(.upArrow) {
                                                        if coord.row > 0 {
                                                            focusTableCell(TableCellCoord(row: coord.row - 1, col: coord.col), in: table)
                                                            return .handled
                                                        }
                                                        return .ignored
                                                    }
                                                    .onKeyPress(.downArrow) {
                                                        if coord.row + 1 < rowCount {
                                                            focusTableCell(TableCellCoord(row: coord.row + 1, col: coord.col), in: table)
                                                            return .handled
                                                        }
                                                        return .ignored
                                                    }
                                                    .onKeyPress(.escape) {
                                                        focusTableCell(nil, in: table)
                                                        return .handled
                                                    }
                                                } else {
                                                    Text(evalDisplay.isEmpty ? " " : evalDisplay)
                                                        .lineLimit(nil)
                                                        .fixedSize(horizontal: false, vertical: true)
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                        .contentShape(Rectangle())
                                                        .onTapGesture {
                                                            HapticsManager.shared.tap()
                                                            focusTableCell(coord, in: table)
                                                        }
                                                }
                                            }
                                            .font(.system(size: 13, weight: isHeader ? .semibold : .regular))
                                            .foregroundStyle(evalDisplay.hasPrefix("#") ? Color.red : pageInkColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .frame(width: colWidths[colIdx], alignment: .leading)
                                            .background(
                                                isEditing
                                                    ? Color.accentColor.opacity(0.09)
                                                    : (isHeader ? Color.primary.opacity(0.055) : ((isRowActive || activeCoord?.col == colIdx) ? Color.primary.opacity(0.02) : Color.clear))
                                            )
                                            .overlay(
                                                Rectangle()
                                                    .stroke(isEditing ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isEditing ? 1.4 : 0.5)
                                            )
                                            .contextMenu {
                                                tableCellContextMenu(rowIdx: rowIdx, colIdx: colIdx, rowCount: rowCount, colCount: colCount, table: table)
                                            }
                                        }
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.16), lineWidth: 0.75))

                            // Right-edge vertical '+' button right where columns grow
                            Button {
                                HapticsManager.shared.tap()
                                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendColumn() }
                                focusTableCell(TableCellCoord(row: activeCoord?.row ?? 0, col: colCount), in: table)
                            } label: {
                                VStack {
                                    Spacer(minLength: 4)
                                    RoweIcon("plus", size: 11, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                }
                                .frame(width: 24)
                                .frame(maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(showControls ? 0.055 : 0.02)))
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text("Add Column"))
                            .buttonStyle(.plain)
                            .opacity(showControls ? 1.0 : 0.35)
                            .help("Add Column")
                        }

                        // Bottom-edge horizontal '+' bar right where rows grow
                        Button {
                            HapticsManager.shared.tap()
                            store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendRow() }
                            let next = TableCellCoord(row: rowCount, col: activeCoord?.col ?? 0)
                            editingCellCoord = next
                            DispatchQueue.main.async { focusedTableCell = next }
                        } label: {
                            HStack(spacing: 4) {
                                Spacer()
                                RoweIcon("plus", size: 10, weight: .semibold)
                                Text("Row")
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(.secondary)
                            .frame(width: totalGridWidth, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(showControls ? 0.055 : 0.02)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        .opacity(showControls ? 1.0 : 0.35)
                        .help("Add Row")
                    }
                }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func tableContextualControlBar(table: TableData, activeCoord: TableCellCoord?, rowCount: Int, colCount: Int) -> some View {
        let r = activeCoord?.row ?? 0
        let c = activeCoord?.col ?? 0

        return HStack(spacing: 8) {
            // Cell coordinate badge + 4-way cell arrow stepper
            HStack(spacing: 3) {
                Text(activeCoord != nil ? "\(columnLetter(c))\(r + 1)" : "\(rowCount)×\(colCount)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(activeCoord != nil ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6)

                tableMiniIconBtn("arrow.left", help: "Select Cell Left", disabled: activeCoord == nil || c == 0) {
                    focusTableCell(TableCellCoord(row: r, col: c - 1), in: table)
                }
                tableMiniIconBtn("arrow.up", help: "Select Cell Above", disabled: activeCoord == nil || r == 0) {
                    focusTableCell(TableCellCoord(row: r - 1, col: c), in: table)
                }
                tableMiniIconBtn("arrow.down", help: "Select Cell Below", disabled: activeCoord == nil || r >= rowCount - 1) {
                    focusTableCell(TableCellCoord(row: r + 1, col: c), in: table)
                }
                tableMiniIconBtn("arrow.right", help: "Select Cell Right", disabled: activeCoord == nil || c >= colCount - 1) {
                    focusTableCell(TableCellCoord(row: r, col: c + 1), in: table)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))

            // Row controls (Move Up ↑, Move Down ↓, Insert Below +, Delete Row)
            HStack(spacing: 3) {
                Text("Row")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                tableMiniIconBtn("arrow.up", help: "Move Row Up", disabled: activeCoord == nil || r == 0) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: r, to: r - 1) }
                    editingCellCoord = TableCellCoord(row: r - 1, col: c)
                    focusedTableCell = editingCellCoord
                }
                tableMiniIconBtn("arrow.down", help: "Move Row Down", disabled: activeCoord == nil || r >= rowCount - 1) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: r, to: r + 1) }
                    editingCellCoord = TableCellCoord(row: r + 1, col: c)
                    focusedTableCell = editingCellCoord
                }
                tableMiniIconBtn("plus", help: "Insert Row Below", disabled: false) {
                    let insertAt = activeCoord != nil ? (r + 1) : rowCount
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: insertAt) }
                    editingCellCoord = TableCellCoord(row: insertAt, col: c)
                    DispatchQueue.main.async { focusedTableCell = editingCellCoord }
                }
                tableMiniIconBtn("trash", help: "Delete Row", destructive: true, disabled: activeCoord == nil || rowCount <= 1) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteRow(at: r) }
                    editingCellCoord = TableCellCoord(row: max(0, min(r, rowCount - 2)), col: c)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))

            // Column controls (Move Left ←, Move Right →, Insert Right +, Delete Col)
            HStack(spacing: 3) {
                Text("Col")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                tableMiniIconBtn("arrow.left", help: "Move Column Left", disabled: activeCoord == nil || c == 0) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: c, to: c - 1) }
                    editingCellCoord = TableCellCoord(row: r, col: c - 1)
                    focusedTableCell = editingCellCoord
                }
                tableMiniIconBtn("arrow.right", help: "Move Column Right", disabled: activeCoord == nil || c >= colCount - 1) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: c, to: c + 1) }
                    editingCellCoord = TableCellCoord(row: r, col: c + 1)
                    focusedTableCell = editingCellCoord
                }
                tableMiniIconBtn("plus", help: "Insert Column Right", disabled: false) {
                    let insertAt = activeCoord != nil ? (c + 1) : colCount
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: insertAt) }
                    editingCellCoord = TableCellCoord(row: r, col: insertAt)
                    DispatchQueue.main.async { focusedTableCell = editingCellCoord }
                }
                tableMiniIconBtn("trash", help: "Delete Column", destructive: true, disabled: activeCoord == nil || colCount <= 1) {
                    store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteColumn(at: c) }
                    editingCellCoord = TableCellCoord(row: r, col: max(0, min(c, colCount - 2)))
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))

            RoweGlassActionMenu(
                items: [
                    RoweGlassActionMenuItem(
                        title: "Header Row",
                        isSelected: table.hasHeaderRow
                    ) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.hasHeaderRow.toggle() }
                    },
                    RoweGlassActionMenuItem(
                        title: "Header Column",
                        isSelected: table.hasHeaderColumn
                    ) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.hasHeaderColumn.toggle() }
                    }
                ],
                minWidth: 165,
                helpText: "Table Header Options"
            ) {
                RoweIcon("slider.horizontal.3", size: 11, weight: .medium)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    .contentShape(Rectangle())
            }
        }
    }

    private func tableMiniIconBtn(_ icon: String, help: String, destructive: Bool = false, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticsManager.shared.tap()
            action()
        } label: {
            RoweIcon(icon, size: 10, weight: .semibold)
                .foregroundStyle(disabled ? Color.secondary.opacity(0.35) : (destructive ? Color.red : Color.primary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(help))
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    @ViewBuilder
    private func tableCellContextMenu(rowIdx: Int, colIdx: Int, rowCount: Int, colCount: Int, table: TableData) -> some View {
        Section("Row \(rowIdx + 1)") {
            Button("Insert Row Above") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: rowIdx) }
            }
            Button("Insert Row Below") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: rowIdx + 1) }
            }
            Button("Move Row Up ↑") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: rowIdx, to: rowIdx - 1) }
            }
            .disabled(rowIdx == 0)
            Button("Move Row Down ↓") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: rowIdx, to: rowIdx + 1) }
            }
            .disabled(rowIdx >= rowCount - 1)
            Button("Delete Row", role: .destructive) {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteRow(at: rowIdx) }
            }
            .disabled(rowCount <= 1)
        }
        Section("Column \(columnLetter(colIdx))") {
            Button("Insert Column Left") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: colIdx) }
            }
            Button("Insert Column Right") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: colIdx + 1) }
            }
            Button("Move Column Left ←") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: colIdx, to: colIdx - 1) }
            }
            .disabled(colIdx == 0)
            Button("Move Column Right →") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: colIdx, to: colIdx + 1) }
            }
            .disabled(colIdx >= colCount - 1)
            Button("Delete Column", role: .destructive) {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteColumn(at: colIdx) }
            }
            .disabled(colCount <= 1)
        }
        Section("Headers") {
            Button(table.hasHeaderRow ? "Unpin Header Row" : "Use Header Row") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.hasHeaderRow.toggle() }
            }
            Button(table.hasHeaderColumn ? "Unpin Header Column" : "Use Header Column") {
                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.hasHeaderColumn.toggle() }
            }
        }
    }

    // MARK: - Collection Block (Table / Gallery / Kanban)

    @ViewBuilder
    private var collectionBlockView: some View {
        if let collection = block.collectionData {
            let visibleRows = collection.rows.filter { row in
                guard !collectionSearch.isEmpty else { return true }
                return row.values.values.contains(where: { $0.localizedCaseInsensitiveContains(collectionSearch) })
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("Collection Title", text: Binding(
                        get: { collection.title },
                        set: { newTitle in
                            store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) {
                                $0.collectionData?.title = newTitle
                                $0.content = newTitle
                            }
                        }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .bold))

                    Spacer()

                    HStack(spacing: 6) {
                        RoweIcon("magnifyingglass", size: 11).foregroundStyle(.secondary)
                        TextField("Filter…", text: $collectionSearch)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 110)
                    }
                    .roweGlassInput(cornerRadius: 14)

                    GlassCircleButton(systemImage: "rectangle.split.3x1", helpText: "Add Column", size: 28, iconSize: 11) {
                        store.updateBlock(in: documentId, blockId: block.id) { blk in
                            let nextColNum = (blk.collectionData?.columns.count ?? 0) + 1
                            blk.collectionData?.appendColumn(title: "Field \(nextColNum)")
                        }
                    }

                    GlassCircleButton(systemImage: "plus", helpText: "Add Row", size: 28) {
                        store.updateBlock(in: documentId, blockId: block.id) { blk in
                            guard var col = blk.collectionData else { return }
                            var vals: [String: String] = [:]
                            if let firstCol = col.columns.first { vals[firstCol.id] = "New Item" }
                            col.rows.append(CollectionRow(values: vals))
                            blk.collectionData = col
                        }
                    }
                }

                LiquidGlassSegmentedControl(
                    items: CollectionViewMode.allCases,
                    selection: Binding(
                        get: { collection.viewMode },
                        set: { mode in
                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.viewMode = mode }
                        }
                    ),
                    height: 30,
                    title: \.rawValue
                )
                .frame(width: 240)

                switch collection.viewMode {
                case .table:
                    RowePassThroughHorizontalScrollContainer(showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                Text("#")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34)
                                ForEach(Array(collection.columns.enumerated()), id: \.element.id) { colIdx, col in
                                    HStack(spacing: 4) {
                                        RoweIcon(iconForFieldType(col.type), size: 10.5)
                                            .foregroundStyle(.secondary)
                                        Text(col.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        if collection.columns.count > 1 && isHovered {
                                            Button {
                                                store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: -1) }
                                            } label: {
                                                RoweIcon("arrow.left", size: 8.5, weight: .semibold)
                                            }
                                            .accessibilityLabel(Text("Move \(col.title) left"))
                                            .buttonStyle(.plain)
                                            .disabled(colIdx == 0)
                                            .opacity(colIdx == 0 ? 0.2 : 0.7)

                                            Button {
                                                store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: 1) }
                                            } label: {
                                                RoweIcon("arrow.right", size: 8.5, weight: .semibold)
                                            }
                                            .accessibilityLabel(Text("Move \(col.title) right"))
                                            .buttonStyle(.plain)
                                            .disabled(colIdx >= collection.columns.count - 1)
                                            .opacity(colIdx >= collection.columns.count - 1 ? 0.2 : 0.7)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(width: col.width, alignment: .leading)
                                    .contextMenu {
                                        Button("Rename Column…") {
                                            renameColumnDraft = col.title
                                            renamingColumnId = col.id
                                        }
                                        Menu("Field Type") {
                                            ForEach(CollectionFieldType.allCases, id: \.self) { fType in
                                                Button(fType.rawValue.capitalized) {
                                                    store.updateBlock(in: documentId, blockId: block.id) { blk in
                                                        if let idx = blk.collectionData?.columns.firstIndex(where: { $0.id == col.id }) {
                                                            blk.collectionData?.columns[idx].type = fType
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                        Button("Move Left ←") {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: -1) }
                                        }
                                        .disabled(colIdx == 0)
                                        Button("Move Right →") {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: 1) }
                                        }
                                        .disabled(colIdx >= collection.columns.count - 1)
                                        Divider()
                                        Button("Delete Column", role: .destructive) {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteColumn(id: col.id) }
                                        }
                                        .disabled(collection.columns.count <= 1)
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                            .background(Color.primary.opacity(0.03))
                            .overlay(alignment: .bottom) { Divider().opacity(0.35) }

                            ForEach(Array(visibleRows.enumerated()), id: \.element.id) { idx, row in
                                HStack(spacing: 0) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 34)
                                    ForEach(collection.columns) { col in
                                        let value = row.values[col.id] ?? ""
                                        let cellKey = "\(row.id):\(col.id)"
                                        Group {
                                            if col.type == .checkbox {
                                                let checked = (value.lowercased() == "true" || value == "1" || value == "yes")
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) { blk in
                                                        if let rIdx = blk.collectionData?.rows.firstIndex(where: { $0.id == row.id }) {
                                                            blk.collectionData?.rows[rIdx].values[col.id] = checked ? "false" : "true"
                                                        }
                                                    }
                                                } label: {
                                                    RoweIcon(checked ? "checkmark.square.fill" : "square", size: 13.5)
                                                        .foregroundStyle(checked ? Color.accentColor : .secondary)
                                                }
                                                .accessibilityLabel(Text(checked ? "Uncheck \(col.title)" : "Check \(col.title)"))
                                                .buttonStyle(.plain)
                                            } else if col.type == .singleSelect && !value.isEmpty && editingCollectionCellKey != cellKey {
                                                Text(value)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 3)
                                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pillTint(for: value)))
                                                    .onTapGesture {
                                                        editingCollectionCellKey = cellKey
                                                    }
                                            } else {
                                                TextField(col.type == .singleSelect ? "Tag…" : "", text: Binding(
                                                    get: { value },
                                                    set: { updated in
                                                        store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                                            if let rIdx = blk.collectionData?.rows.firstIndex(where: { $0.id == row.id }) {
                                                                blk.collectionData?.rows[rIdx].values[col.id] = updated
                                                            }
                                                        }
                                                    }
                                                ))
                                                .textFieldStyle(.plain)
                                                .font(.system(size: 13))
                                                .foregroundStyle(col.type == .url ? .secondary : .primary)
                                                .onSubmit {
                                                    if editingCollectionCellKey == cellKey {
                                                        editingCollectionCellKey = nil
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .frame(width: col.width, alignment: .leading)
                                    }
                                }
                                .padding(.vertical, 8)
                                .overlay(alignment: .bottom) { Divider().opacity(0.2) }
                                .contextMenu {
                                    Button("Move Row Up ↑") {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveRow(id: row.id, delta: -1) }
                                    }
                                    .disabled(idx == 0)
                                    Button("Move Row Down ↓") {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveRow(id: row.id, delta: 1) }
                                    }
                                    .disabled(idx >= visibleRows.count - 1)
                                    Divider()
                                    Button("Delete Row", role: .destructive) {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteRow(id: row.id) }
                                    }
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.75))
                    }
                case .gallery:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                        ForEach(visibleRows) { row in
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(collection.columns.prefix(3)) { col in
                                    let val = row.values[col.id] ?? ""
                                    if col.id == collection.columns.first?.id {
                                        TextField("Untitled", text: Binding(
                                            get: { val },
                                            set: { updated in
                                                store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                                    if let rIdx = blk.collectionData?.rows.firstIndex(where: { $0.id == row.id }) {
                                                        blk.collectionData?.rows[rIdx].values[col.id] = updated
                                                    }
                                                }
                                            }
                                        ))
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    } else if !val.isEmpty {
                                        Text(val)
                                            .font(.system(size: 11.5))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(pillTint(for: val)))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                            .contextMenu {
                                Button("Delete Item", role: .destructive) {
                                    store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteRow(id: row.id) }
                                }
                            }
                        }
                    }
                case .kanban:
                    let groupCol = collection.columns.first(where: { $0.type == .singleSelect }) ?? collection.columns.first
                    let groups = Array(Set(visibleRows.compactMap { row in groupCol.flatMap { row.values[$0.id] } })).sorted()
                    RowePassThroughHorizontalScrollContainer(showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(groups, id: \.self) { group in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(group.isEmpty ? "Unassigned" : group)
                                        .font(.system(size: 12, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(RoundedRectangle(cornerRadius: 6).fill(pillTint(for: group)))

                                    ForEach(visibleRows.filter { ($0.values[groupCol?.id ?? ""] ?? "") == group }) { row in
                                        Text(row.values[collection.columns.first?.id ?? ""] ?? "Item")
                                            .font(.system(size: 13, weight: .medium))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(10)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                                            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                                            .contextMenu {
                                                Button("Delete Item", role: .destructive) {
                                                    store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteRow(id: row.id) }
                                                }
                                            }
                                    }
                                }
                                .padding(10)
                                .frame(width: 210, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .alert("Rename Column", isPresented: Binding(
                get: { renamingColumnId != nil },
                set: { if !$0 { renamingColumnId = nil } }
            )) {
                TextField("Column name", text: $renameColumnDraft)
                Button("Save") {
                    if let cId = renamingColumnId {
                        let trimmed = renameColumnDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.updateBlock(in: documentId, blockId: block.id) { blk in
                                if let idx = blk.collectionData?.columns.firstIndex(where: { $0.id == cId }) {
                                    blk.collectionData?.columns[idx].title = trimmed
                                }
                            }
                        }
                    }
                    renamingColumnId = nil
                }
                Button("Cancel", role: .cancel) { renamingColumnId = nil }
            }
        }
    }

    private func iconForFieldType(_ type: CollectionFieldType) -> String {
        switch type {
        case .url: "link"
        case .singleSelect: "tag"
        case .checkbox: "checkmark.square"
        case .number: "number"
        case .date: "calendar"
        case .text: "textformat"
        }
    }

    /// The common single native text row (including any inline equations)
    /// stays shallow. Only explicit double-dollar display math adds card rows.
    @ViewBuilder
    private func mathReadingRows(_ rows: [RoweMathReading.ReadingRow], shouldStrike: Bool) -> some View {
        if rows.count == 1 {
            mathReadingRow(rows[0], shouldStrike: shouldStrike)
        } else {
            ForEach(rows) { row in mathReadingRow(row, shouldStrike: shouldStrike) }
        }
    }

    @ViewBuilder
    private func mathReadingRow(_ row: RoweMathReading.ReadingRow, shouldStrike: Bool) -> some View {
        switch row {
        case .text(let range, let inline):
            let prose = range.location == 0 && range.length == block.content.utf16.count ?
                block : RoweMathReading.prose(range, in: block)
            if !inline.isEmpty || !prose.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                inactiveLightweightTextView(prose, sourceStart: range.location, shouldStrike: shouldStrike, inlineMath: inline)
            }
        case .display(_, let latex, let offset):
            equationCard(latex: latex, editOffset: offset)
        }
    }

    private func equationCard(latex: String, editOffset: Int) -> some View {
        HStack(spacing: 8) {
            RoweIcon("function", size: 11, weight: .medium)
                .foregroundStyle(pageInkColor.opacity(0.45))
            let formula = RoweMathView(latex: latex, fontSize: 15.5, inkColor: pageInkColor)
                .equatable()
                .padding(.vertical, 2)
            ViewThatFits(in: .horizontal) {
                formula
                RowePassThroughHorizontalScrollContainer(showsIndicators: false) { formula }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(pageInkColor.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(pageInkColor.opacity(0.09), lineWidth: 0.75)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture { store.enterInlineEditing(blockId: block.id, utf16Offset: editOffset) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Equation: \(latex)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.enterInlineEditing(blockId: block.id, utf16Offset: editOffset) }
    }

    private func pillTint(for value: String) -> Color {
        switch value.lowercased() {
        case "usa", "active": Color.green.opacity(0.18)
        case "canada", "review": Color.cyan.opacity(0.18)
        case "europe", "fresh grad": Color.mint.opacity(0.22)
        case "india", "intern": Color.yellow.opacity(0.28)
        case "indonesia": Color.purple.opacity(0.16)
        case "malaysia", "planned": Color.blue.opacity(0.16)
        default: Color.primary.opacity(0.08)
        }
    }
}

private final class MacDocumentImageAspectCache: @unchecked Sendable {
    static let shared = MacDocumentImageAspectCache()
    private let cache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 1024
        return c
    }()
    func aspect(for key: String) -> CGFloat? { cache.object(forKey: key as NSString).map { CGFloat($0.doubleValue) } }
    func store(_ aspect: CGFloat, for key: String) { cache.setObject(NSNumber(value: Double(aspect)), forKey: key as NSString) }
}

/// Off-main-thread cached image renderer for macOS document image blocks.
private struct MacCachedDocumentImageView: View {
    let blockId: String
    let base64: String
    let largeDocumentImages: Bool
    let pageInkColor: Color
    let onDelete: () -> Void

    @State private var cgImage: CGImage?
    @State private var failedToDecode = false

    private var maxPixel: Int { largeDocumentImages ? 1800 : 960 }
    private var cacheId: String { "mac-doc-img-\(blockId)-\(maxPixel)-\(RoweImageDimensionProbe.fastBase64CacheId(base64))" }

    var body: some View {
        let resolved = cgImage ?? PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: maxPixel)
        Group {
            if let cg = resolved {
                let imgW = max(1, CGFloat(cg.width))
                let imgH = max(1, CGFloat(cg.height))
                let aspect = imgW / imgH
                let maxH: CGFloat = largeDocumentImages ? 820 : 320
                let maxW: CGFloat = largeDocumentImages ? .infinity : 440
                let effectiveMaxW = min(maxW, maxH * aspect)

                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: effectiveMaxW)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(pageInkColor.opacity(0.10), lineWidth: 0.75)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contextMenu {
                        Button("Copy Image") {
                            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([nsImg])
                        }
                        Button("Delete Image", role: .destructive) {
                            HapticsManager.shared.destructive()
                            onDelete()
                        }
                    }
            } else if failedToDecode {
                HStack(spacing: 8) {
                    RoweIcon("photo", size: 15)
                        .foregroundStyle(pageInkColor.opacity(0.45))
                    Text("Image unavailable")
                        .font(.system(size: 12.5))
                        .foregroundStyle(pageInkColor.opacity(0.55))
                }
                .padding(14)
                .frame(maxWidth: 360, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(pageInkColor.opacity(0.05)))
            } else {
                let probedSize = RoweImageDimensionProbe.probeBase64(base64)
                let knownAspect = MacDocumentImageAspectCache.shared.aspect(for: cacheId)
                    ?? probedSize.map { max(1, $0.width) / max(1, $0.height) }
                let maxH: CGFloat = largeDocumentImages ? 820 : 320
                let maxW: CGFloat = largeDocumentImages ? .infinity : 440
                let aspect = knownAspect ?? 1.6
                let placeholderW = min(maxW, maxH * aspect)
                let placeholderH = knownAspect != nil ? min(maxH, placeholderW / max(0.2, aspect)) : 200
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(pageInkColor.opacity(0.06))
                    .frame(maxWidth: placeholderW, minHeight: placeholderH, maxHeight: placeholderH)
                    .overlay(ProgressView().controlSize(.small))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: cacheId) {
            if let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: maxPixel) {
                let aspect = max(1, CGFloat(cached.width)) / max(1, CGFloat(cached.height))
                MacDocumentImageAspectCache.shared.store(aspect, for: cacheId)
                cgImage = cached
                failedToDecode = false
                return
            }
            let decoded = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: base64, maxPixel: maxPixel)
            if let decoded {
                let aspect = max(1, CGFloat(decoded.width)) / max(1, CGFloat(decoded.height))
                MacDocumentImageAspectCache.shared.store(aspect, for: cacheId)
            }
            cgImage = decoded
            failedToDecode = (decoded == nil)
        }
    }
}

/// Horizontal-only `NSScrollView` wrapper that forwards all vertical `scrollWheel` events directly
/// to the outer document `NSScrollView`, eliminating trackpad scroll resistance over tables & collections.
final class RowePassThroughHorizontalNSScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        let canScrollH = (documentView?.frame.width ?? 0) > contentView.bounds.width + 1
        if !canScrollH || abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}

private struct RowePassThroughHorizontalScrollContainer<Content: View>: NSViewRepresentable {
    let showsIndicators: Bool
    @ViewBuilder let content: () -> Content

    // This nested NSHostingView has its own SwiftUI environment. Keep it typed
    // rather than adding AnyView erasure to every horizontally scrolling table.
    private struct HostedContent: View {
        let content: Content
        let environment: EnvironmentValues
        var body: some View { content.environment(\.self, environment) }
    }

    private func root(in context: Context) -> HostedContent {
        HostedContent(content: content(), environment: context.environment)
    }

    func makeNSView(context: Context) -> RowePassThroughHorizontalNSScrollView {
        let sv = RowePassThroughHorizontalNSScrollView()
        sv.drawsBackground = false
        sv.hasHorizontalScroller = showsIndicators
        sv.hasVerticalScroller = false
        sv.autohidesScrollers = true
        sv.usesPredominantAxisScrolling = true
        let hosting = NSHostingView(rootView: root(in: context))
        let fit = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: fit)
        sv.documentView = hosting
        return sv
    }

    func updateNSView(_ sv: RowePassThroughHorizontalNSScrollView, context: Context) {
        if let hosting = sv.documentView as? NSHostingView<HostedContent> {
            hosting.rootView = root(in: context)
            let fit = hosting.fittingSize
            if abs(hosting.frame.size.width - fit.width) > 0.5 || abs(hosting.frame.size.height - fit.height) > 0.5 {
                hosting.frame = NSRect(origin: .zero, size: fit)
                sv.invalidateIntrinsicContentSize()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RowePassThroughHorizontalNSScrollView, context: Context) -> CGSize? {
        guard let hosting = nsView.documentView as? NSHostingView<HostedContent> else { return nil }
        // makeNSView and updateNSView already measured the unconstrained
        // content. A proposal only changes the scroll viewport width.
        let fit = hosting.frame.size
        let w: CGFloat
        if let pw = proposal.width, pw.isFinite, pw > 0 {
            w = pw
        } else {
            w = fit.width
        }
        return CGSize(width: w, height: fit.height)
    }
}

/// Pure CoreGraphics static table renderer for inactive macOS tables (zero SwiftUI cell subviews).
private struct RoweStaticTableView: NSViewRepresentable {
    let table: TableData
    let evaluated: [[EvaluatedTableCell]]?
    let colWidths: [CGFloat]
    let inkColor: NSColor
    let onTapCell: (Int, Int) -> Void

    func makeNSView(context: Context) -> RowePassThroughHorizontalNSScrollView {
        let sv = RowePassThroughHorizontalNSScrollView()
        sv.drawsBackground = false
        sv.hasHorizontalScroller = true
        sv.hasVerticalScroller = false
        sv.autohidesScrollers = true
        sv.usesPredominantAxisScrolling = true
        let docView = RoweStaticTableNSView()
        docView.onTapCell = onTapCell
        docView.update(table: table, evaluated: evaluated, colWidths: colWidths, inkColor: inkColor)
        sv.documentView = docView
        return sv
    }

    func updateNSView(_ sv: RowePassThroughHorizontalNSScrollView, context: Context) {
        if let docView = sv.documentView as? RoweStaticTableNSView {
            docView.onTapCell = onTapCell
            docView.update(table: table, evaluated: evaluated, colWidths: colWidths, inkColor: inkColor)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RowePassThroughHorizontalNSScrollView, context: Context) -> CGSize? {
        guard let docView = nsView.documentView as? RoweStaticTableNSView else { return nil }
        let w: CGFloat
        if let pw = proposal.width, pw.isFinite, pw > 0 {
            w = pw
        } else {
            w = docView.totalSize.width
        }
        return CGSize(width: w, height: docView.totalSize.height)
    }
}

final class RoweStaticTableNSView: NSView {
    private var table: TableData = TableData()
    private var evaluated: [[EvaluatedTableCell]]?
    private var colWidths: [CGFloat] = []
    private var rowHeights: [CGFloat] = []
    private var inkColor: NSColor = .labelColor
    private(set) var totalSize: CGSize = .zero
    var onTapCell: ((Int, Int) -> Void)?

    private let gutterW: CGFloat = 28
    private let headerH: CGFloat = 22
    private let minRowH: CGFloat = 30

    private var lastTableSig: Int = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(table: TableData, evaluated: [[EvaluatedTableCell]]?, colWidths: [CGFloat], inkColor: NSColor) {
        var hasher = Hasher()
        hasher.combine(table.cells.count)
        hasher.combine(colWidths.count)
        hasher.combine(table.hasHeaderRow)
        hasher.combine(table.hasHeaderColumn)
        hasher.combine(evaluated?.count ?? 0)
        for r in 0..<table.cells.count {
            for c in 0..<table.cells[r].count {
                hasher.combine(table.cells[r][c].rawContent)
            }
        }
        let sig = hasher.finalize()
        if sig == lastTableSig && !rowHeights.isEmpty {
            return
        }
        lastTableSig = sig
        self.table = table
        self.evaluated = evaluated
        self.colWidths = colWidths
        self.inkColor = inkColor

        let rowCount = table.cells.count
        var heights: [CGFloat] = []
        heights.reserveCapacity(rowCount)
        var totalH = headerH
        for _ in 0..<rowCount {
            heights.append(minRowH)
            totalH += minRowH
        }
        self.rowHeights = heights
        let totalW = gutterW + colWidths.reduce(0, +)
        self.totalSize = CGSize(width: totalW, height: totalH)
        if frame.size != totalSize {
            frame = NSRect(origin: .zero, size: totalSize)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !rowHeights.isEmpty, !colWidths.isEmpty else { return }
        let borderColor = NSColor.labelColor.withAlphaComponent(0.12)
        let headerBg = NSColor.labelColor.withAlphaComponent(0.055)
        let gutterBg = NSColor.labelColor.withAlphaComponent(0.025)
        let regFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let hdrFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let gutterFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        let colHdrFont = NSFont.systemFont(ofSize: 10, weight: .medium)

        // Column header strip
        gutterBg.setFill()
        NSRect(x: 0, y: 0, width: totalSize.width, height: headerH).fill()

        var x: CGFloat = gutterW
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for (cIdx, cw) in colWidths.enumerated() {
            let label = cIdx < letters.count ? String(letters[cIdx]) : "C\(cIdx + 1)"
            let attr: [NSAttributedString.Key: Any] = [.font: colHdrFont, .foregroundColor: inkColor.withAlphaComponent(0.45)]
            let sz = (label as NSString).size(withAttributes: attr)
            (label as NSString).draw(at: NSPoint(x: x + (cw - sz.width) * 0.5, y: (headerH - sz.height) * 0.5), withAttributes: attr)
            x += cw
        }

        var y: CGFloat = headerH
        for rIdx in 0..<table.cells.count {
            let rh = rowHeights[rIdx]
            if y + rh < dirtyRect.minY || y > dirtyRect.maxY {
                y += rh
                continue
            }
            gutterBg.setFill()
            NSRect(x: 0, y: y, width: gutterW, height: rh).fill()
            let rLabel = "\(rIdx + 1)" as NSString
            let rAttr: [NSAttributedString.Key: Any] = [.font: gutterFont, .foregroundColor: inkColor.withAlphaComponent(0.42)]
            let rSz = rLabel.size(withAttributes: rAttr)
            rLabel.draw(at: NSPoint(x: (gutterW - rSz.width) * 0.5, y: y + (rh - rSz.height) * 0.5), withAttributes: rAttr)

            var cx = gutterW
            let row = table.cells[rIdx]
            for cIdx in 0..<min(colWidths.count, row.count) {
                let cw = colWidths[cIdx]
                let cellRect = NSRect(x: cx, y: y, width: cw, height: rh)
                let isHeader = (rIdx == 0 && table.hasHeaderRow) || (cIdx == 0 && table.hasHeaderColumn)
                if isHeader {
                    headerBg.setFill()
                    cellRect.fill()
                }
                borderColor.setStroke()
                NSBezierPath.stroke(cellRect)

                let text = (evaluated != nil && rIdx < evaluated!.count && cIdx < evaluated![rIdx].count)
                    ? evaluated![rIdx][cIdx].displayText
                    : row[cIdx].rawContent
                if !text.isEmpty {
                    let fg = text.hasPrefix("#") ? NSColor.systemRed : inkColor
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: isHeader ? hdrFont : regFont,
                        .foregroundColor: fg
                    ]
                    let textRect = NSRect(x: cx + 10, y: y + 7, width: max(1, cw - 20), height: max(1, rh - 14))
                    (text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
                }
                cx += cw
            }
            y += rh
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard pt.y >= headerH, pt.x >= gutterW else { return }
        var y = headerH
        var hitRow = -1
        for (rIdx, rh) in rowHeights.enumerated() {
            if pt.y >= y && pt.y < y + rh {
                hitRow = rIdx
                break
            }
            y += rh
        }
        guard hitRow >= 0 else { return }
        var x = gutterW
        for (cIdx, cw) in colWidths.enumerated() {
            if pt.x >= x && pt.x < x + cw {
                onTapCell?(hitRow, cIdx)
                return
            }
            x += cw
        }
    }
}
