import Foundation

/// Background actor for Markdown import/export, HTML, and Plain Text conversion.
public actor ExportServiceActor {
    public init() {}

    public func exportMarkdown(document: RoweDocument) -> String {
        var lines: [String] = []
        if !document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# \(document.title)")
            lines.append("")
        }
        renderBlocksMarkdown(document.blocks, into: &lines)
        return lines.joined(separator: "\n")
    }

    public func exportPlainText(document: RoweDocument) -> String {
        var lines: [String] = []
        if !document.title.isEmpty {
            lines.append(document.title)
            lines.append("")
        }
        func walk(_ blocks: [Block]) {
            for b in blocks {
                let indent = String(repeating: "  ", count: b.indentLevel)
                switch b.kind {
                case .line:
                    lines.append("---")
                case .image:
                    let cap = b.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    lines.append(indent + (cap.isEmpty ? "[Photo]" : "[Photo: \(cap)]"))
                case .audio:
                    let title = b.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    let secs = Int((b.audioDurationSeconds ?? 0).rounded())
                    lines.append(indent + "[Voice Note: \(title.isEmpty ? "Voice Note" : title) (\(secs / 60):\(String(format: "%02d", secs % 60)))]")
                case .table:
                    if let table = b.tableData {
                        for row in table.cells {
                            lines.append(row.map(\.rawContent).joined(separator: "\t"))
                        }
                    }
                default:
                    lines.append(indent + b.content)
                }
                walk(b.subblocks)
            }
        }
        walk(document.blocks)
        return lines.joined(separator: "\n")
    }

    public func exportHTML(document: RoweDocument) -> String {
        let escapedTitle = escapeHTML(document.displayTitle)
        let activeBlocks = document.blocks.filter { $0.deletedAt == nil }
        let cssFont: String = {
            switch document.style.fontFamily {
            case .serif, .baskerville, .georgia, .palatino:
                return "Georgia, 'Times New Roman', serif"
            case .mono:
                return "'SF Mono', Menlo, Monaco, Consolas, monospace"
            case .rounded:
                return "ui-rounded, -apple-system, BlinkMacSystemFont, sans-serif"
            case .avenir:
                return "'Avenir Next', -apple-system, BlinkMacSystemFont, sans-serif"
            case .system:
                return "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif"
            }
        }()

        var bodyParts: [String] = ["<h1 class=\"doc-title\">\(escapedTitle)</h1>"]
        var numberedCounters: [Int: Int] = [:]
        renderBlocksHTML(activeBlocks, numberedCounters: &numberedCounters, into: &bodyParts)

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <title>\(escapedTitle)</title>
        <style>
          @page { margin: 44pt 48pt; }
          body {
            font-family: \(cssFont);
            color: #1A1C1F;
            font-size: 11.5pt;
            line-height: 1.58;
            margin: 0;
            padding: 0;
          }
          h1.doc-title {
            font-size: 22pt;
            font-weight: 700;
            letter-spacing: -0.02em;
            margin: 0 0 14pt 0;
            padding-bottom: 8pt;
            border-bottom: 1pt solid #E5E7EB;
          }
          h1 { font-size: 18pt; font-weight: 700; margin: 16pt 0 6pt 0; }
          h2 { font-size: 14.5pt; font-weight: 600; margin: 13pt 0 5pt 0; }
          h3 { font-size: 12.5pt; font-weight: 600; margin: 11pt 0 4pt 0; }
          p { margin: 4pt 0 6pt 0; }
          p.strong { font-weight: 600; }
          p.caption { font-size: 9.5pt; color: #6B7280; }
          .list-row { display: block; margin: 3pt 0; }
          .list-marker { font-weight: 600; color: #4B5563; margin-right: 5pt; }
          .todo-done { text-decoration: line-through; color: #6B7280; }
          blockquote {
            border-left: 3pt solid #1F2225;
            margin: 8pt 0;
            padding: 4pt 0 4pt 12pt;
            color: #374151;
          }
          .card-block {
            background: #F6F7F9;
            border: 0.75pt solid #E5E7EB;
            border-radius: 6pt;
            padding: 8pt 12pt;
            margin: 7pt 0;
          }
          pre {
            background: #F4F5F7;
            border: 0.75pt solid #E5E7EB;
            padding: 9pt 12pt;
            border-radius: 6pt;
            font-family: 'SF Mono', Menlo, monospace;
            font-size: 9.5pt;
            white-space: pre-wrap;
            word-wrap: break-word;
            margin: 8pt 0;
          }
          hr {
            border: none;
            border-top: 1pt solid #D1D5DB;
            margin: 12pt 0;
          }
          hr.strong { border-top: 2pt solid #4B5563; }
          hr.dotted { border-top: 1.5pt dotted #9CA3AF; }
          .page-break { page-break-before: always; break-before: page; height: 0; }
          table {
            border-collapse: collapse;
            width: 100%;
            margin: 10pt 0;
            font-size: 10pt;
          }
          th, td {
            border: 0.75pt solid #D1D5DB;
            padding: 6pt 8pt;
            text-align: left;
            vertical-align: top;
          }
          th { background: #F3F4F6; font-weight: 600; }
          figure { margin: 10pt 0; page-break-inside: avoid; }
          figure img { max-width: 100%; height: auto; border-radius: 6pt; }
          figcaption { font-size: 9.5pt; color: #6B7280; margin-top: 4pt; }
        </style>
        </head>
        <body>
        \(bodyParts.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    /// Parses Markdown into Rowe blocks (headings, code blocks, horizontal rules,
    /// blockquotes as `focus` decoration, lists, todos, tables, and inline formatting runs).
    public func importMarkdown(_ markdown: String, spaceId: String, folderId: String? = nil, defaultTitle: String = "Imported Document") -> RoweDocument {
        let docId = UUID().uuidString
        let parsed = MarkdownBlockParser.parseBlocks(
            from: markdown,
            documentId: docId,
            extractFirstH1AsTitle: true
        )
        let title = parsed.title ?? defaultTitle
        var blocks = parsed.blocks
        if blocks.isEmpty {
            blocks.append(Block(documentId: docId, content: ""))
        }
        return RoweDocument(id: docId, spaceId: spaceId, folderId: folderId, title: title, blocks: blocks)
    }

    private func renderBlocksMarkdown(_ blocks: [Block], into lines: inout [String]) {
        var numberedCounter = 0
        for block in blocks where block.deletedAt == nil {
            if block.listStyle == .numbered {
                numberedCounter += 1
            } else {
                numberedCounter = 0
            }
            let indent = String(repeating: "  ", count: block.indentLevel)

            switch block.kind {
            case .line:
                lines.append("---")
            case .image:
                let cap = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append(indent + "![\(cap.isEmpty ? "Photo" : cap)](rowe://image/\(block.id))")
            case .audio:
                let title = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                let secs = Int((block.audioDurationSeconds ?? 0).rounded())
                let dur = String(format: "%02d:%02d", secs / 60, secs % 60)
                lines.append(indent + "[Voice Note: \(title.isEmpty ? "Voice Note" : title) (\(dur))](rowe://audio/\(block.id))")
            case .code:
                lines.append("```\(block.codeLanguage)")
                lines.append(block.content)
                lines.append("```")
            case .table:
                if let table = block.tableData, !table.cells.isEmpty {
                    for (idx, row) in table.cells.enumerated() {
                        lines.append("| " + row.map(\.rawContent).joined(separator: " | ") + " |")
                        if idx == 0 {
                            lines.append("| " + row.map { _ in "---" }.joined(separator: " | ") + " |")
                        }
                    }
                }
            default:
                var prefix = ""
                if block.decoration == .focus { prefix += "> " }
                switch block.textStyle {
                case .title: prefix += "# "
                case .subtitle: prefix += "## "
                case .heading: prefix += "### "
                default: break
                }
                switch block.listStyle {
                case .bullet: prefix += "- "
                case .numbered: prefix += "\(numberedCounter). "
                case .toggle: prefix += "- "
                case .todo:
                    let mark: String
                    switch block.task?.state ?? .pending {
                    case .pending: mark = " "
                    case .completed: mark = "x"
                    case .canceled: mark = "-"
                    }
                    prefix += "- [\(mark)] "
                case .none: break
                }
                lines.append(indent + prefix + block.content)
            }

            if !block.subblocks.isEmpty {
                renderBlocksMarkdown(block.subblocks, into: &lines)
            }
        }
    }

    private func renderBlocksHTML(_ blocks: [Block], numberedCounters: inout [Int: Int], into out: inout [String]) {
        for block in blocks where block.deletedAt == nil {
            if block.listStyle == .numbered {
                let indent = block.indentLevel
                numberedCounters = numberedCounters.filter { $0.key <= indent }
                let next = block.userDefinedListNumber ?? ((numberedCounters[indent] ?? 0) + 1)
                numberedCounters[indent] = next
                out.append(renderBlockHTML(block, listNumber: next))
            } else {
                numberedCounters = numberedCounters.filter { $0.key < block.indentLevel }
                out.append(renderBlockHTML(block, listNumber: nil))
            }
            if !block.subblocks.isEmpty {
                renderBlocksHTML(block.subblocks, numberedCounters: &numberedCounters, into: &out)
            }
        }
    }

    private func renderBlockHTML(_ block: Block, listNumber: Int?) -> String {
        let content = escapeHTML(block.content).replacingOccurrences(of: "\n", with: "<br/>")
        let indentPt = block.indentLevel * 18
        let indentStyle = indentPt > 0 ? " style=\"margin-left:\(indentPt)pt;\"" : ""

        switch block.kind {
        case .line:
            switch block.separatorStyle {
            case .pageBreak: return "<div class=\"page-break\"></div>"
            case .strong: return "<hr class=\"strong\" />"
            case .dotted: return "<hr class=\"dotted\" />"
            default: return "<hr />"
            }
        case .image:
            if let b64 = block.imageBase64, !b64.isEmpty {
                let figcap = content.isEmpty ? "" : "<figcaption>\(content)</figcaption>"
                return "<figure\(indentStyle)><img src=\"data:image/jpeg;base64,\(b64)\" />\(figcap)</figure>"
            }
            return "<p\(indentStyle)>[Photo]</p>"
        case .audio:
            let label = content.isEmpty ? "Voice Note" : content
            let secs = Int((block.audioDurationSeconds ?? 0).rounded())
            let dur = String(format: "%d:%02d", secs / 60, secs % 60)
            return "<div class=\"card-block\"\(indentStyle)><strong>Voice Note:</strong> \(label) (\(dur))</div>"
        case .code:
            return "<pre\(indentStyle)><code>\(content)</code></pre>"
        case .table:
            guard let table = block.tableData else { return "" }
            let rowsHTML = table.cells.enumerated().map { idx, row in
                let tag = (idx == 0 && table.hasHeaderRow) ? "th" : "td"
                return "<tr>" + row.map { "<\(tag)>\(escapeHTML($0.rawContent))</\(tag)>" }.joined() + "</tr>"
            }.joined(separator: "\n")
            return "<table>\(rowsHTML)</table>"
        case .objectList:
            guard let col = block.collectionData else { return "<p\(indentStyle)>\(content)</p>" }
            let headerCells = col.columns.map { "<th>\(escapeHTML($0.title))</th>" }.joined()
            let rowLines = col.rows.map { row in
                "<tr>" + col.columns.map { "<td>\(escapeHTML(row.values[$0.id] ?? ""))</td>" }.joined() + "</tr>"
            }.joined(separator: "\n")
            return "<h3\(indentStyle)>\(escapeHTML(col.title))</h3><table><tr>\(headerCells)</tr>\(rowLines)</table>"
        default:
            var inner = content
            if block.isBold { inner = "<strong>\(inner)</strong>" }
            if block.isItalic { inner = "<em>\(inner)</em>" }
            if block.isStrikethrough { inner = "<s>\(inner)</s>" }
            if block.isInlineCode { inner = "<code>\(inner)</code>" }

            let element: String = {
                switch block.listStyle {
                case .bullet:
                    return "<p class=\"list-row\"\(indentStyle)><span class=\"list-marker\">&bull;</span>\(inner)</p>"
                case .numbered:
                    let num = listNumber ?? 1
                    return "<p class=\"list-row\"\(indentStyle)><span class=\"list-marker\">\(num).</span>\(inner)</p>"
                case .toggle:
                    return "<p class=\"list-row\"\(indentStyle)><span class=\"list-marker\">&#9656;</span>\(inner)</p>"
                case .todo:
                    let state = block.task?.state ?? .pending
                    let box = state == .completed ? "&#9745;" : (state == .canceled ? "&#9746;" : "&#9744;")
                    let cls = state != .pending ? "list-row todo-done" : "list-row"
                    return "<p class=\"\(cls)\"\(indentStyle)><span class=\"list-marker\">\(box)</span>\(inner)</p>"
                case .none:
                    switch block.textStyle {
                    case .title: return "<h1\(indentStyle)>\(inner)</h1>"
                    case .subtitle: return "<h2\(indentStyle)>\(inner)</h2>"
                    case .heading: return "<h3\(indentStyle)>\(inner)</h3>"
                    case .strong: return "<p class=\"strong\"\(indentStyle)>\(inner)</p>"
                    case .caption: return "<p class=\"caption\"\(indentStyle)>\(inner)</p>"
                    default: return "<p\(indentStyle)>\(inner)</p>"
                    }
                }
            }()

            if block.decoration == .focus {
                return "<blockquote\(indentStyle)>\(inner)</blockquote>"
            }
            if block.decoration == .block || block.textStyle == .pageCard {
                return "<div class=\"card-block\"\(indentStyle)>\(element)</div>"
            }
            return element
        }
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Recursively imports a Craft export folder (or single file) preserving subfolder structure as Rowe folders.
    /// Supports Craft Markdown exports (.md, .markdown, .txt) and Craft v2 JSON document exports (.json).
    public func importCraftDirectory(
        at rootURL: URL,
        spaceId: String,
        existingFolderNames: [String: String]
    ) -> (newFolders: [Folder], documents: [RoweDocument]) {
        let fm = FileManager.default
        var folderMap = existingFolderNames
        var newFolders: [Folder] = []
        var importedDocs: [RoweDocument] = []

        func ensureFolder(named name: String) -> String {
            if let existing = folderMap[name] { return existing }
            let created = Folder(spaceId: spaceId, name: name, iconName: "folder", sortOrder: folderMap.count)
            folderMap[name] = created.id
            newFolders.append(created)
            return created.id
        }

        let isDir = (try? rootURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let fileURLs: [URL]
        if isDir {
            var collected: [URL] = []
            if let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in enumerator {
                    let ext = url.pathExtension.lowercased()
                    if ["md", "markdown", "txt", "json"].contains(ext) {
                        collected.append(url)
                    }
                }
            }
            fileURLs = collected
        } else {
            fileURLs = [rootURL]
        }

        for fileURL in fileURLs {
            let ext = fileURL.pathExtension.lowercased()
            let baseName = fileURL.deletingPathExtension().lastPathComponent
            let parentName = fileURL.deletingLastPathComponent().lastPathComponent
            let folderName = (isDir && parentName != rootURL.lastPathComponent) ? parentName : "Craft Import"
            let folderId = ensureFolder(named: folderName)

            if ext == "json", let data = try? Data(contentsOf: fileURL),
               let jsonDoc = parseCraftJSONDocument(data: data, spaceId: spaceId, folderId: folderId, fallbackTitle: baseName) {
                importedDocs.append(jsonDoc)
            } else if let text = try? String(contentsOf: fileURL, encoding: .utf8),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let doc = importMarkdown(text, spaceId: spaceId, folderId: folderId, defaultTitle: baseName)
                importedDocs.append(doc)
            }
        }

        return (newFolders, importedDocs)
    }

    private func parseCraftJSONDocument(data: Data, spaceId: String, folderId: String?, fallbackTitle: String) -> RoweDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let docId = UUID().uuidString
        let title = (root["content"] as? String) ?? (root["title"] as? String) ?? fallbackTitle
        guard let subBlocks = root["subBlocks"] as? [[String: Any]] else { return nil }

        var blocks: [Block] = []
        for raw in subBlocks {
            let content = (raw["content"] as? String) ?? (raw["text"] as? String) ?? ""
            let typeStr = (raw["type"] as? String) ?? "text"
            let styleDict = raw["styleAttributes"] as? [String: Any]
            let indent = (styleDict?["indentationLevel"] as? Int) ?? 0

            if typeStr == "line" {
                blocks.append(Block(documentId: docId, kind: .line, content: "---", indentLevel: indent))
                continue
            }
            if typeStr == "code" {
                let lang = (raw["properties"] as? [String: Any])?["language"] as? String ?? "swift"
                blocks.append(Block(documentId: docId, kind: .code, content: content, indentLevel: indent, codeLanguage: lang))
                continue
            }

            let textStyle: BlockTextStyle = switch styleDict?["textStyle"] as? String {
            case "title": .title
            case "subtitle": .subtitle
            case "heading": .heading
            case "strong": .strong
            case "caption": .caption
            case "pageRegular": .pageRegular
            case "pageCard": .pageCard
            default: .body
            }
            let listStyle: BlockListStyle = switch styleDict?["listStyle"] as? String {
            case "bullet": .bullet
            case "numbered": .numbered
            case "todo": .todo
            case "toggle": .toggle
            default: .none
            }
            let decorations = styleDict?["decorations"] as? [String: Any]
            let dec: BlockDecoration = (decorations?["block"] != nil) ? .block : ((decorations?["focus"] != nil) ? .focus : .none)

            var taskMeta: TaskMetadata?
            if listStyle == .todo {
                let checked = (raw["properties"] as? [String: Any])?["isTodoChecked"] as? String
                let state: TaskCompletionState = checked == "1" ? .completed : (checked == "2" ? .canceled : .pending)
                taskMeta = TaskMetadata(state: state)
            }

            blocks.append(Block(
                documentId: docId,
                kind: .text,
                content: content,
                textStyle: textStyle,
                listStyle: listStyle,
                indentLevel: indent,
                decoration: dec,
                task: taskMeta
            ))
        }

        if blocks.isEmpty {
            blocks.append(Block(documentId: docId, content: ""))
        }
        return RoweDocument(id: docId, spaceId: spaceId, folderId: folderId, title: title, blocks: blocks)
    }
}
