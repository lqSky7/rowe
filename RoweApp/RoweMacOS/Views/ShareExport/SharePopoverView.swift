import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

enum SharePopoverTab: String, CaseIterable {
    case share = "Share"
    case publish = "Publish"
    case export = "Export"
    case transfer = "Transfer"
}

struct SharePopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    private var displayStyle: DocumentStyle { document.style.resolved(forDarkAppearance: colorScheme == .dark) }
    let document: RoweDocument

    @State private var selectedTab: SharePopoverTab = .share
    @State private var inviteEmail: String = ""
    @State private var accessPolicy: String = "Only collaborators can access"
    @State private var statusBanner: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LiquidGlassSegmentedControl(
                items: SharePopoverTab.allCases,
                selection: $selectedTab,
                height: 32,
                title: \.rawValue
            )

            switch selectedTab {
            case .share:
                shareTabBody
            case .publish:
                publishTabBody
            case .export:
                exportTabBody
            case .transfer:
                transferTabBody
            }

            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    @ViewBuilder
    private var shareTabBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoweMacIconLabel(Text("Invite to Collaborate"), icon: "person.2", size: 13.5)
                .font(.system(size: 13.5, weight: .semibold))
            Text("For easy collaboration with anyone once sync backend is connected.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            TextField("Add emails to invite people", text: $inviteEmail)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.15)))
                .onSubmit {
                    if !inviteEmail.isEmpty {
                        HapticsManager.shared.tap()
                        statusBanner = "Invite queued for \(inviteEmail)"
                        inviteEmail = ""
                    }
                }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

        HStack(spacing: 8) {
            RoweGlassMenuPicker(
                items: [
                    "Only collaborators can access",
                    "Anyone with link can view",
                    "Anyone with link can edit"
                ],
                selection: $accessPolicy,
                titleForItem: { $0 }
            )

            Button {
                HapticsManager.shared.tap()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("rowe://doc/\(document.id)", forType: .string)
                statusBanner = "Copied deep link to clipboard"
            } label: {
                Text("Copy Link")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(RowePressScaleButtonStyle())
        }
    }

    @ViewBuilder
    private var publishTabBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoweMacIconLabel(Text("Publish to the Web"), icon: "globe", size: 13.5)
                .font(.system(size: 13.5, weight: .semibold))
            Text("Publish your doc to the web with a secret link and control who sees it.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            let previewInk = displayStyle.safeTextColorHex.map(Color.init(hex:)) ?? Color.primary
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(height: 180)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(displayStyle.documentColorHex.map(Color.init(hex:)) ?? Color(nsColor: .textBackgroundColor))
                        .padding(16)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(document.displayTitle)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(previewInk)
                                Text(document.previewSnippet)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(previewInk.opacity(0.65))
                                    .lineLimit(4)
                            }
                            .padding(26)
                        }
                }

            Button {
                HapticsManager.shared.tap()
                let url = "https://rowe.local/share/\(document.id.prefix(8))"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                statusBanner = "Local preview link copied: \(url)"
            } label: {
                Text("Create Link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(RowePressScaleButtonStyle())
        }
    }

    @ViewBuilder
    private var exportTabBody: some View {
        VStack(spacing: 6) {
            exportRow("PDF", icon: "doc.richtext") {
                Task { @MainActor in
                    let html = await store.exportDocumentHTML(document)
                    saveExportedPDF(html: html, defaultFilename: "\(sanitizedExportFilename(document.displayTitle)).pdf")
                }
            }
            exportRow("Markdown", icon: "doc.text") {
                Task { @MainActor in
                    let md = await store.exportDocumentMarkdown(document)
                    saveExportedString(md, defaultFilename: "\(sanitizedExportFilename(document.displayTitle)).md", contentType: .plainText)
                }
            }
        }
    }

    @ViewBuilder
    private var transferTabBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Transfer Document")
                .font(.system(size: 13.5, weight: .semibold))
            Text("Move this document into another folder in your space.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            ForEach(store.folders) { folder in
                Button {
                    HapticsManager.shared.tap()
                    store.moveDocument(docId: document.id, toFolderId: folder.id)
                    statusBanner = "Moved to \(folder.name)"
                } label: {
                    HStack {
                        RoweIcon(folder.iconName, size: 15)
                            .foregroundStyle(.secondary)
                        Text(folder.name)
                            .font(.system(size: 13))
                        Spacer()
                        if document.folderId == folder.id {
                            RoweIcon("checkmark", size: 11, weight: .semibold)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func exportRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticsManager.shared.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                RoweIcon(icon, size: 13)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13.5))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    private func sanitizedExportFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: invalid).joined(separator: "-")
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    private func saveExportedString(_ text: String, defaultFilename: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFilename
        panel.allowedContentTypes = [contentType]
        if panel.runModal() == .OK, let url = panel.url {
            try? text.write(to: url, atomically: true, encoding: .utf8)
            statusBanner = "Saved to \(url.lastPathComponent)"
        }
    }

    @MainActor
    private func saveExportedPDF(html: String, defaultFilename: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFilename
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        statusBanner = "Rendering PDF…"
        Task { @MainActor in
            let htmlData = await Task.detached(priority: .userInitiated) {
                html.data(using: .utf8)
            }.value
            guard let htmlData else {
                statusBanner = "Could not render PDF"
                return
            }

            let attributed = try? NSAttributedString(
                data: htmlData,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
            )
            guard let attributed else {
                statusBanner = "Could not render PDF"
                return
            }

            let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
            printInfo.paperSize = NSSize(width: 612, height: 792)
            printInfo.topMargin = 48
            printInfo.bottomMargin = 48
            printInfo.leftMargin = 48
            printInfo.rightMargin = 48
            printInfo.horizontalPagination = .fit
            printInfo.verticalPagination = .automatic
            printInfo.isHorizontallyCentered = false
            printInfo.isVerticallyCentered = false
            printInfo.jobDisposition = .save
            printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

            let printableWidth = printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin
            let printableHeight = printInfo.paperSize.height - printInfo.topMargin - printInfo.bottomMargin

            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight))
            textView.backgroundColor = .white
            textView.drawsBackground = true
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.textContainerInset = .zero
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.containerSize = NSSize(width: printableWidth, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true
            textView.textStorage?.setAttributedString(attributed)
            textView.layoutManager?.ensureLayout(for: textView.textContainer!)
            let usedRect = textView.layoutManager?.usedRect(for: textView.textContainer!) ?? NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight)
            textView.frame = NSRect(x: 0, y: 0, width: printableWidth, height: max(printableHeight, ceil(usedRect.height) + 16))

            let op = NSPrintOperation(view: textView, printInfo: printInfo)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            let success = op.run()
            statusBanner = success ? "Saved PDF to \(url.lastPathComponent)" : "Failed to export PDF"
        }
    }
}
