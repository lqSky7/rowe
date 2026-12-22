import Foundation

/// Background actor for Markdown import/export, HTML, and Plain Text conversion.
public actor ExportServiceActor {
    public init() {}

    public func exportMarkdown(document: RoweDocument) -> String {
        if document.isHabitCard, document.habitMetadata != nil {
            return exportHabitsMarkdown(habits: [document])
        }
        var lines: [String] = []
        if !document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# \(document.title)")
            lines.append("")
        }
        renderBlocksMarkdown(document.blocks, into: &lines)
        return lines.joined(separator: "\n")
    }

    public func exportPlainText(document: RoweDocument) -> String {
        if document.isHabitCard, document.habitMetadata != nil {
            return exportHabitsPlainText(habits: [document])
        }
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
                case .url:
                    let title = b.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    let url = b.urlString ?? ""
                    lines.append(indent + (title.isEmpty ? url : "\(title) (\(url))"))
                case .objectList:
                    if let col = b.collectionData {
                        lines.append(indent + col.title)
                        for row in col.rows {
                            let vals = col.columns.map { row.values[$0.id] ?? "" }
                            lines.append(indent + vals.joined(separator: "\t"))
                        }
                    }
                case .file, .video, .drawing, .object, .whiteboard:
                    let label = b.fileName ?? b.content
                    lines.append(indent + "[\(b.kind.rawValue.capitalized): \(label.isEmpty ? b.kind.rawValue : label)]")
                default:
                    if b.isSubdocumentBlock {
                        let subTitle = b.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        lines.append(indent + "[Page: \(subTitle.isEmpty ? "Untitled Page" : subTitle)]")
                    } else if b.listStyle == .todo, let task = b.task {
                        var tags: [String] = []
                        if task.isEffectivelyPinned() { tags.append("Pinned") }
                        if task.isTeamsTask { tags.append("Teams") }
                        if let due = task.deadlineCountdownLabel() { tags.append(due) }
                        let suffix = tags.isEmpty ? "" : " [\(tags.joined(separator: " · "))]"
                        lines.append(indent + b.content + suffix)
                    } else {
                        lines.append(indent + b.content)
                    }
                }
                walk(b.subblocks)
            }
        }
        walk(document.blocks)
        return lines.joined(separator: "\n")
    }

    public func exportHTML(document: RoweDocument) -> String {
        if document.isHabitCard, document.habitMetadata != nil {
            return exportHabitsHTML(habits: [document])
        }
        let escapedTitle = escapeHTML(document.displayTitle)
        let activeBlocks = document.blocks.filter { $0.deletedAt == nil }
        let cssFont = document.style.fontFamily.cssFontFamily
        let light = document.style.resolved(forDarkAppearance: false)
        let dark = document.style.resolved(forDarkAppearance: true)
        // Document colors may be user-authored or imported. Never interpolate
        // arbitrary style strings into an HTML stylesheet.
        func cssHex(_ value: String?, fallback: String) -> String {
            guard let value, value.utf8.count == 7, value.first == "#",
                  value.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return fallback }
            return value
        }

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
          @media screen {
            :root {
              --paper: \(cssHex(light.documentColorHex, fallback: "#FFFFFF"));
              --ink: \(cssHex(light.safeTextColorHex, fallback: "#1A1C1F"));
            }
            body { background: var(--paper); color: var(--ink); }
            blockquote, figcaption, p.caption, .list-marker, .todo-done { color: var(--ink); }
            th, pre, .card-block { background: color-mix(in srgb, var(--ink) 7%, var(--paper)); }
          }
          @media screen and (prefers-color-scheme: dark) {
            :root {
              --paper: \(cssHex(dark.documentColorHex, fallback: "#202126"));
              --ink: \(cssHex(dark.safeTextColorHex, fallback: "#F2F3F5"));
            }
          }
        </style>
        </head>
        <body>
        \(bodyParts.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    // MARK: - Habit Cards Export

    public func exportHabitsMarkdown(habits: [RoweDocument]) -> String {
        var lines: [String] = ["# Rowe Habits", ""]
        let weekdayNames = Calendar.current.weekdaySymbols
        for doc in habits where doc.isHabitCard && !doc.isTrashed {
            guard let habit = doc.habitMetadata else { continue }
            lines.append("## \(habit.displayTitle)")
            lines.append("- Rotation: \(habit.rotationMode.rawValue)")
            switch habit.rotationMode {
            case .daily:
                let body = habit.dailyContent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty {
                    lines.append("")
                    lines.append(body)
                }
            case .weekdays:
                for day in 1...7 {
                    let content = habit.weekdayContent(for: day).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !content.isEmpty {
                        let name = weekdayNames[day - 1]
                        lines.append("- **\(name)**: \(content.replacingOccurrences(of: "\n", with: " / "))")
                    }
                }
            case .cycle:
                lines.append("- Anchor Date: \(habit.cycleAnchorDateKey)")
                for (idx, entry) in habit.cycleEntries.enumerated() {
                    let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                    lines.append("- **Day \(idx + 1)**: \(trimmed.replacingOccurrences(of: "\n", with: " / "))")
                }
            }
            let sortedLogs = habit.logs.sorted { $0.key > $1.key }
            if !sortedLogs.isEmpty {
                lines.append("")
                lines.append("### Recent Logs")
                for (dateKey, log) in sortedLogs.prefix(30) {
                    let mark = log.isCompleted ? "[x]" : "[ ]"
                    let noteSuffix = log.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " — \(log.note)"
                    lines.append("- \(mark) \(dateKey)\(noteSuffix)")
                }
            }
            lines.append("")
            lines.append("---")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public func exportHabitsPlainText(habits: [RoweDocument]) -> String {
        var lines: [String] = ["ROWE HABITS", ""]
        for doc in habits where doc.isHabitCard && !doc.isTrashed {
            guard let habit = doc.habitMetadata else { continue }
            lines.append("\(habit.displayTitle) (\(habit.rotationMode.rawValue))")
            let today = habit.resolvedContent(for: Date())
            if !today.isEmpty {
                lines.append(today)
            }
            for (dateKey, log) in habit.logs.sorted(by: { $0.key > $1.key }).prefix(30) {
                let status = log.isCompleted ? "Done" : "Pending"
                let notePart = log.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " | \(log.note)"
                lines.append("  \(dateKey): \(status)\(notePart)")
            }
            lines.append("---")
        }
        return lines.joined(separator: "\n")
    }

    public func exportHabitsHTML(habits: [RoweDocument]) -> String {
        var cards: [String] = []
        for doc in habits where doc.isHabitCard && !doc.isTrashed {
            guard let habit = doc.habitMetadata else { continue }
            var parts: [String] = ["<h2>\(escapeHTML(habit.displayTitle))</h2>"]
            let today = habit.resolvedContent(for: Date())
            if !today.isEmpty {
                parts.append("<p>\(escapeHTML(today).replacingOccurrences(of: "\n", with: "<br/>"))</p>")
            }
            let sortedLogs = habit.logs.sorted { $0.key > $1.key }.prefix(30)
            if !sortedLogs.isEmpty {
                let items = sortedLogs.map { key, log in
                    let status = log.isCompleted ? "✓" : "○"
                    let note = log.note.trimmingCharacters(in: .whitespacesAndNewlines)
                    let noteHTML = note.isEmpty ? "" : " — <em>\(escapeHTML(note))</em>"
                    return "<li>\(status) \(escapeHTML(key))\(noteHTML)</li>"
                }.joined()
                parts.append("<ul>\(items)</ul>")
            }
            cards.append("<article class=\"card\">\(parts.joined())</article>")
        }
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <title>Rowe Habits</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; max-width: 760px; margin: 40px auto; padding: 0 24px; color: #1f2225; }
          .card { border: 1px solid #e5e7eb; border-radius: 16px; padding: 16px 20px; margin-bottom: 16px; }
        </style>
        </head>
        <body>
        <h1>Rowe Habits</h1>
        \(cards.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    // MARK: - Pinboard Export

    public func exportPinboardMarkdown(pins: [RoweDocument]) -> String {
        var lines: [String] = ["# Rowe Pinboard", ""]
        for doc in pins where doc.isPinboardItem && !doc.isTrashed {
            guard let pin = doc.pinMetadata else { continue }
            lines.append("## \(pin.displayTitle)")
            if let link = pin.link {
                lines.append("[\(link.title ?? link.displaySiteName)](\(link.urlString))")
                if let author = link.authorName, !author.isEmpty {
                    let handlePart = link.formattedHandle.map { " (\($0))" } ?? ""
                    lines.append("By **\(author)\(handlePart)** · \(link.displaySiteName)")
                }
                if let summary = link.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                    lines.append("")
                    lines.append(summary)
                }
                if let qText = link.quotedText?.trimmingCharacters(in: .whitespacesAndNewlines), !qText.isEmpty {
                    let qAuthor = link.quotedAuthor.map { "**\($0):** " } ?? ""
                    lines.append("")
                    lines.append("> \(qAuthor)\(qText)")
                }
                if let metrics = link.metricsLabel, !metrics.isEmpty {
                    lines.append("")
                    lines.append("_\(metrics)_")
                }
            }
            let body = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty && !(pin.link.map { PinLinkMetadata.textIsOnlyURL(body, urlString: $0.urlString) } ?? false) {
                lines.append("")
                lines.append(body)
            }
            for (idx, att) in pin.attachments.enumerated() {
                lines.append("![Photo \(idx + 1) (\(att.width)x\(att.height))](rowe://pin-image/\(doc.id)/\(att.id))")
            }
            let tags = pin.effectiveTags
            if !tags.isEmpty {
                lines.append("")
                lines.append(tags.map { "#\($0)" }.joined(separator: " "))
            }
            if let ocr = pin.extractedOCRText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                lines.append("")
                lines.append("> OCR: \(ocr.prefix(300))")
            }
            lines.append("")
            lines.append("---")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public func exportPinboardPlainText(pins: [RoweDocument]) -> String {
        var lines: [String] = ["ROWE PINBOARD", ""]
        for doc in pins where doc.isPinboardItem && !doc.isTrashed {
            guard let pin = doc.pinMetadata else { continue }
            lines.append(pin.displayTitle)
            if let link = pin.link {
                lines.append("URL: \(link.urlString)")
                if let author = link.authorName, !author.isEmpty {
                    let handlePart = link.formattedHandle.map { " (\($0))" } ?? ""
                    lines.append("Author: \(author)\(handlePart)")
                }
                if let summary = link.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                    lines.append(summary)
                }
                if let metrics = link.metricsLabel, !metrics.isEmpty {
                    lines.append(metrics)
                }
            }
            let body = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty && body != pin.displayTitle && !(pin.link.map { PinLinkMetadata.textIsOnlyURL(body, urlString: $0.urlString) } ?? false) {
                lines.append(body)
            }
            if !pin.attachments.isEmpty {
                lines.append("[\(pin.attachments.count) photo(s)]")
            }
            let tags = pin.effectiveTags
            if !tags.isEmpty {
                lines.append("Tags: " + tags.map { "#\($0)" }.joined(separator: " "))
            }
            lines.append("---")
        }
        return lines.joined(separator: "\n")
    }

    public func exportPinboardHTML(pins: [RoweDocument]) -> String {
        var cards: [String] = []
        for doc in pins where doc.isPinboardItem && !doc.isTrashed {
            guard let pin = doc.pinMetadata else { continue }
            var parts: [String] = []
            if let first = pin.attachments.first, !first.imageBase64.isEmpty {
                parts.append("<img src=\"data:image/jpeg;base64,\(first.imageBase64)\" alt=\"\(escapeHTML(pin.displayTitle))\" />")
            } else if let previewB64 = pin.link?.previewImageBase64, !previewB64.isEmpty {
                parts.append("<img src=\"data:image/jpeg;base64,\(previewB64)\" alt=\"\(escapeHTML(pin.displayTitle))\" />")
            }
            if let link = pin.link {
                var linkParts: [String] = []
                if let author = link.authorName, !author.isEmpty {
                    let avatarHTML = link.authorAvatarBase64.map { "<img class=\"avatar\" src=\"data:image/jpeg;base64,\($0)\" alt=\"\" />" } ?? ""
                    let handleHTML = link.formattedHandle.map { " <span class=\"handle\">\(escapeHTML($0))</span>" } ?? ""
                    linkParts.append("<div class=\"author\">\(avatarHTML)<strong>\(escapeHTML(author))</strong>\(handleHTML)</div>")
                }
                if let title = link.title, !title.isEmpty {
                    linkParts.append("<a href=\"\(escapeHTML(link.urlString))\">\(escapeHTML(title))</a>")
                } else {
                    linkParts.append("<a href=\"\(escapeHTML(link.urlString))\">\(escapeHTML(link.displaySiteName))</a>")
                }
                if let summary = link.summary, !summary.isEmpty {
                    linkParts.append("<p class=\"summary\">\(escapeHTML(summary).replacingOccurrences(of: "\n", with: "<br/>"))</p>")
                }
                if let qText = link.quotedText, !qText.isEmpty {
                    let qa = link.quotedAuthor.map { "<div class=\"qauthor\">\(escapeHTML($0))</div>" } ?? ""
                    linkParts.append("<blockquote class=\"quote\">\(qa)\(escapeHTML(qText))</blockquote>")
                }
                var metaBits = [escapeHTML(link.displaySiteName)]
                if let m = link.metricsLabel, !m.isEmpty { metaBits.append(escapeHTML(m)) }
                linkParts.append("<div class=\"domain\">\(metaBits.joined(separator: " · "))</div>")
                parts.append("<div class=\"link\">\(linkParts.joined())</div>")
            }
            let body = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty && !(pin.link.map { PinLinkMetadata.textIsOnlyURL(body, urlString: $0.urlString) } ?? false) {
                parts.append("<p>\(escapeHTML(body).replacingOccurrences(of: "\n", with: "<br/>"))</p>")
            }
            let tags = pin.effectiveTags
            if !tags.isEmpty {
                let chips = tags.map { "<span class=\"tag\">#\(escapeHTML($0))</span>" }.joined()
                parts.append("<div class=\"tags\">\(chips)</div>")
            }
            cards.append("<article class=\"card\">\(parts.joined())</article>")
        }
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <title>Rowe Pinboard</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #F5F5F7; color: #161618; margin: 0; padding: 32px; }
          h1 { font-size: 24px; font-weight: 700; margin: 0 0 24px 0; }
          .masonry { column-count: 3; column-gap: 16px; }
          @media (max-width: 900px) { .masonry { column-count: 2; } }
          @media (max-width: 560px) { .masonry { column-count: 1; } }
          .card { break-inside: avoid; background: #FFFFFF; border: 1px solid #E5E7EB; border-radius: 16px; margin-bottom: 16px; overflow: hidden; padding: 14px; }
          .card img { width: 100%; height: auto; border-radius: 10px; display: block; margin-bottom: 10px; }
          .card p { margin: 0 0 10px 0; font-size: 14px; line-height: 1.5; }
          .link a { color: #111827; font-weight: 600; text-decoration: none; display: block; margin-bottom: 4px; }
          .author { display: flex; align-items: center; gap: 6px; font-size: 12.5px; margin-bottom: 6px; }
          .author img.avatar { width: 20px; height: 20px; border-radius: 999px; margin: 0; object-fit: cover; }
          .handle { color: #6B7280; font-weight: 400; }
          .summary { font-size: 13px; color: #374151; margin: 4px 0 8px 0; line-height: 1.45; }
          .quote { border-left: 2px solid #D1D5DB; padding: 6px 10px; margin: 6px 0 8px 0; background: #F9FAFB; border-radius: 6px; font-size: 12px; color: #374151; }
          .qauthor { font-weight: 600; margin-bottom: 2px; }
          .domain { font-size: 11.5px; color: #6B7280; margin-top: 4px; margin-bottom: 8px; }
          .tags { display: flex; flex-wrap: wrap; gap: 6px; }
          .tag { font-size: 11px; color: #4B5563; background: #F3F4F6; padding: 3px 8px; border-radius: 999px; }
        </style>
        </head>
        <body>
        <h1>Rowe Pinboard</h1>
        <section class="masonry">\(cards.joined(separator: "\n"))</section>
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
            case .url:
                let title = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                let url = block.urlString ?? ""
                lines.append(indent + (title.isEmpty ? url : "[\(title)](\(url))"))
            case .objectList:
                if let col = block.collectionData {
                    lines.append(indent + "### \(col.title)")
                    if !col.columns.isEmpty {
                        lines.append(indent + "| " + col.columns.map(\.title).joined(separator: " | ") + " |")
                        lines.append(indent + "| " + col.columns.map { _ in "---" }.joined(separator: " | ") + " |")
                        for row in col.rows {
                            let vals = col.columns.map { row.values[$0.id] ?? "" }
                            lines.append(indent + "| " + vals.joined(separator: " | ") + " |")
                        }
                    }
                }
            case .file, .video, .drawing, .object, .whiteboard:
                let label = block.fileName ?? block.content
                lines.append(indent + "[\(block.kind.rawValue.capitalized): \(label.isEmpty ? block.kind.rawValue : label)]")
            default:
                if block.isSubdocumentBlock {
                    let subTitle = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    let titleText = subTitle.isEmpty ? "Untitled Page" : subTitle
                    if let subId = block.subdocumentId {
                        lines.append(indent + "- [\(titleText)](rowe://doc/\(subId))")
                    } else {
                        lines.append(indent + "## \(titleText)")
                    }
                    continue
                }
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
                var suffix = ""
                if block.listStyle == .todo, let task = block.task {
                    var tags: [String] = []
                    if task.isEffectivelyPinned() { tags.append("Pinned") }
                    if task.isTeamsTask { tags.append("Teams") }
                    if let course = task.courseName, !course.isEmpty { tags.append(course) }
                    if let due = task.deadlineCountdownLabel() { tags.append(due) }
                    if !tags.isEmpty {
                        suffix = " _(\(tags.joined(separator: " · ")))_"
                    }
                }
                lines.append(indent + prefix + block.content + suffix)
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
                    var metaHTML = ""
                    if let task = block.task {
                        var badges: [String] = []
                        if task.isEffectivelyPinned() { badges.append("Pinned") }
                        if task.isTeamsTask { badges.append("Teams") }
                        if let due = task.deadlineCountdownLabel() { badges.append(escapeHTML(due)) }
                        if !badges.isEmpty {
                            metaHTML = " <span style=\"font-size:9pt;color:#6264A7;\">(\(badges.joined(separator: " &middot; ")))</span>"
                        }
                    }
                    return "<p class=\"\(cls)\"\(indentStyle)><span class=\"list-marker\">\(box)</span>\(inner)\(metaHTML)</p>"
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
