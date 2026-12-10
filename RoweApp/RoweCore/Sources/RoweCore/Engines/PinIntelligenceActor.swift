import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct PinEnrichmentResult: Sendable, Hashable {
    public var autoTags: [String]
    public var extractedOCRText: String?
    public var linkMetadata: PinLinkMetadata?

    public init(autoTags: [String], extractedOCRText: String? = nil, linkMetadata: PinLinkMetadata? = nil) {
        self.autoTags = autoTags
        self.extractedOCRText = extractedOCRText
        self.linkMetadata = linkMetadata
    }
}

/// 100% On-Device Pinboard Intelligence Engine:
/// - Runs Vision OCR (`VNRecognizeTextRequest`) and scene classification (`VNClassifyImageRequest`) on attached photos.
/// - Unfurls lightweight link metadata (`<title>`, `og:title`, `og:description`) for URL pins.
/// - Generates 0 to AT MOST 2 high-signal semantic tags via Apple Intelligence (`FoundationModels` on iOS/macOS 26+)
///   with a strict deterministic `NaturalLanguage` + Vision + domain fallback that never emits filler or echo tags.
public actor PinIntelligenceActor {
    public static let maxAutoTagsPerPin = 2

    private static let bannedFillerTags: Set<String> = [
        "note", "notes", "text", "texts", "thought", "thoughts", "memo", "snippet",
        "photo", "photos", "image", "images", "picture", "pictures", "pic", "screenshot", "screenshots", "media",
        "link", "links", "url", "urls", "website", "webpage", "bookmark", "bookmarks", "page",
        "misc", "miscellaneous", "general", "other", "none", "null", "nil", "n-a", "na",
        "unknown", "untitled", "pin", "pins", "pinboard", "item", "items", "entry",
        "this", "that", "these", "those", "here", "there", "some", "thing", "things", "stuff",
        "test", "testing", "asdf", "asdfa", "qwerty", "sample", "example", "temp", "draft",
        "word", "words", "post", "posts", "content", "info", "information", "data", "file"
    ]

    private static let curatedTopicVocab: Set<String> = [
        "design", "ui", "ux", "typography", "branding", "illustration", "art", "architecture", "interiors",
        "code", "swift", "ios", "macos", "shaders", "metal", "web", "devops", "engineering",
        "ai", "prompts", "ml", "agents", "research", "science", "math", "physics",
        "finance", "receipts", "taxes", "investing", "shopping", "wishlist",
        "recipes", "food", "coffee", "cooking", "fitness", "health", "workout",
        "books", "reading", "quotes", "writing", "journal", "ideas", "product", "startup",
        "travel", "places", "maps", "music", "film", "video", "gaming", "photography",
        "study", "lecture", "notes-review", "exam", "career", "fashion", "cars", "hardware"
    ]

    public init() {}

    public func enrich(
        pin: PinMetadata,
        existingBoardTags: [String]
    ) async -> PinEnrichmentResult {
        var ocrParts: [String] = []
        var visionLabels: [String] = []

        #if canImport(Vision) && canImport(ImageIO)
        for attachment in pin.attachments.prefix(4) {
            guard let data = Data(base64Encoded: attachment.imageBase64),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                continue
            }
            let (ocr, labels) = analyzeImageOnDevice(cgImage)
            if !ocr.isEmpty { ocrParts.append(ocr) }
            visionLabels.append(contentsOf: labels)
        }
        #endif

        let combinedOCR: String? = {
            let joined = ocrParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { return pin.extractedOCRText }
            return String(joined.prefix(4000))
        }()

        var enrichedLink = pin.link
        if let link = pin.link, (link.title?.isEmpty != false || link.summary?.isEmpty != false) {
            if let unfurled = await fetchLinkMetadata(urlString: link.urlString) {
                enrichedLink = unfurled
            }
        }

        let dismissed = Set(pin.dismissedAutoTags.map(PinMetadata.normalizeTag))
        let manual = Set(pin.manualTags.map(PinMetadata.normalizeTag))

        // Only pass clean, meaningful existing board tags (>= 3 chars, non-filler) so old junk tags never pollute new pins!
        let cleanExisting = Array(
            PinMetadata.normalizeTagList(existingBoardTags)
                .filter { Self.isHighSignalTag($0) }
                .prefix(20)
        )

        // Short / gibberish guard: if there is no image, no OCR, and no link, and the text is a tiny fragment
        // (e.g. "ty", "tre", "ccd", "tyt", "thu", "asdfa"), return zero auto-tags unless it explicitly names a real topic!
        let hasSubstantiveSignal = Self.hasMeaningfulTaggingSignal(
            text: pin.text,
            ocr: combinedOCR,
            visionLabels: visionLabels,
            link: enrichedLink
        )

        var rawCandidates: [String] = []
        if hasSubstantiveSignal {
            #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                rawCandidates = await generateTagsWithFoundationModels(
                    text: pin.text,
                    ocr: combinedOCR,
                    visionLabels: visionLabels,
                    link: enrichedLink,
                    existingTags: cleanExisting
                )
            }
            #endif

            if rawCandidates.isEmpty {
                rawCandidates = generateDeterministicFallbackTags(
                    kind: pin.kind,
                    text: pin.text,
                    ocr: combinedOCR,
                    visionLabels: visionLabels,
                    link: enrichedLink,
                    existingTags: cleanExisting
                )
            }
        } else {
            // Even on very short notes (e.g., "swift", "ui", "recipes"), allow ONLY exact curated semantic topics
            rawCandidates = Self.extractDirectCuratedTopics(from: pin.text)
        }

        let inputWords = Self.tokenizedWords(from: pin.text)
        let isTinyNote = pin.attachments.isEmpty && enrichedLink == nil && (combinedOCR?.isEmpty ?? true) && inputWords.count <= 2

        let finalTags = PinMetadata.normalizeTagList(rawCandidates)
            .filter { tag in
                guard Self.isHighSignalTag(tag),
                      !dismissed.contains(tag),
                      !manual.contains(tag) else { return false }
                // Prevent useless verbatim echoing on 1-2 word notes (e.g. "ccd" -> "#ccd") unless it's a real semantic topic!
                if isTinyNote && inputWords.contains(tag) && !Self.curatedTopicVocab.contains(tag) {
                    return false
                }
                return true
            }

        let remainingBudget = max(0, Self.maxAutoTagsPerPin - manual.count)
        return PinEnrichmentResult(
            autoTags: Array(finalTags.prefix(remainingBudget)),
            extractedOCRText: combinedOCR,
            linkMetadata: enrichedLink
        )
    }

    // MARK: - Signal & Quality Filters

    private nonisolated static func isHighSignalTag(_ raw: String) -> Bool {
        let tag = PinMetadata.normalizeTag(raw)
        guard tag.count >= 2 && tag.count <= 22 else { return false }
        if bannedFillerTags.contains(tag) { return false }
        if tag.count == 2 && !["ui", "ux", "ai", "ml"].contains(tag) {
            return false
        }
        let letters = tag.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 2 else { return false }
        // Reject consonant-only gibberish like "ccd", "tyt", "sdf", "bcdf" unless in curated vocab
        if !curatedTopicVocab.contains(tag) {
            let vowels = Set<Character>(["a", "e", "i", "o", "u", "y"])
            let vowelCount = tag.filter { vowels.contains($0) }.count
            if vowelCount == 0 { return false }
            if tag.count <= 3 && vowelCount == 1 && tag.last == "y" { return false }
        }
        return true
    }

    private nonisolated static func tokenizedWords(from text: String) -> Set<String> {
        let parts = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Set(parts.filter { !$0.isEmpty })
    }

    private nonisolated static func hasMeaningfulTaggingSignal(
        text: String,
        ocr: String?,
        visionLabels: [String],
        link: PinLinkMetadata?
    ) -> Bool {
        if link != nil { return true }
        if let ocr, ocr.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12 { return true }
        if !visionLabels.isEmpty { return true }
        let words = text
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count >= 2 }
        let alphaCount = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return words.count >= 3 && alphaCount >= 12
    }

    private nonisolated static func extractDirectCuratedTopics(from text: String) -> [String] {
        let lower = text.lowercased()
        let words = tokenizedWords(from: lower)
        var hits: [String] = []
        for topic in curatedTopicVocab.sorted() where words.contains(topic) {
            hits.append(topic)
        }
        return Array(hits.prefix(maxAutoTagsPerPin))
    }

    // MARK: - Deterministic Fallback (Strict, Max 2 Tags, Zero Filler)

    public nonisolated func generateDeterministicFallbackTags(
        kind: PinContentKind,
        text: String,
        ocr: String?,
        visionLabels: [String],
        link: PinLinkMetadata?,
        existingTags: [String]
    ) -> [String] {
        var candidates: [String] = []
        let combined = [text, ocr ?? "", link?.title ?? "", link?.summary ?? "", link?.domain ?? ""]
            .joined(separator: " ")
            .lowercased()
        let wordSet = Self.tokenizedWords(from: combined)

        // 1. Reuse clean existing board tags only on whole-word or phrase boundary match
        for existing in existingTags {
            let norm = PinMetadata.normalizeTag(existing)
            guard Self.isHighSignalTag(norm) else { continue }
            if norm.contains("-") {
                let spaced = norm.replacingOccurrences(of: "-", with: " ")
                if combined.contains(spaced) || combined.contains(norm) {
                    candidates.append(norm)
                }
            } else if wordSet.contains(norm) {
                candidates.append(norm)
            }
        }

        // 2. Domain rules for links
        if let domain = link?.domain.lowercased() {
            if domain.contains("github.com") || domain.contains("gitlab.com") { candidates.append("code") }
            else if domain.contains("figma.com") || domain.contains("dribbble.com") || domain.contains("cosmos.so") || domain.contains("arena.na") { candidates.append("design") }
            else if domain.contains("youtube.com") || domain.contains("youtu.be") || domain.contains("vimeo.com") { candidates.append("video") }
            else if domain.contains("arxiv.org") || domain.contains("scholar.google") { candidates.append("research") }
            else if domain.contains("news.ycombinator.com") { candidates.append("tech") }
            else if domain.contains("notion.so") || domain.contains("linear.app") { candidates.append("product") }
        }

        // 3. High-precision semantic keyword mapping
        let keywordMap: [(needle: String, tag: String)] = [
            ("prompt", "prompts"), ("prompts", "prompts"), ("llm", "ai"), ("gpt", "ai"), ("claude", "ai"), ("gemini", "ai"),
            ("receipt", "receipts"), ("invoice", "receipts"), ("total $", "receipts"),
            ("swiftui", "swift"), ("swift", "swift"), ("shader", "shaders"), ("metal", "shaders"),
            ("design", "design"), ("typography", "typography"), ("font", "typography"), ("figma", "design"),
            ("recipe", "recipes"), ("ingredients", "recipes"), ("bake", "recipes"),
            ("workout", "fitness"), ("protein", "fitness"), ("calories", "fitness"),
            ("book", "reading"), ("chapter", "reading"), ("quote", "quotes"),
            ("architecture", "architecture"), ("lecture", "study"), ("exam", "study"), ("syllabus", "study"),
            ("flight", "travel"), ("hotel", "travel"), ("itinerary", "travel")
        ]
        for pair in keywordMap {
            if pair.needle.contains(" ") {
                if combined.contains(pair.needle) { candidates.append(pair.tag) }
            } else if wordSet.contains(pair.needle) {
                candidates.append(pair.tag)
            }
        }

        // 4. High-confidence Vision scene labels (mapped cleanly, never raw internal identifiers)
        let ignoredVision: Set<String> = [
            "other", "structure", "text", "document", "screenshot", "display", "screen",
            "rectangle", "font", "material", "indoor", "outdoor", "adult", "person", "people"
        ]
        for label in visionLabels.prefix(2) {
            let clean = PinMetadata.normalizeTag(label)
            if Self.isHighSignalTag(clean) && !ignoredVision.contains(clean) {
                candidates.append(clean)
            }
        }

        // 5. NaturalLanguage noun extraction ONLY when substantive text exists (>= 5 words) and word >= 4 chars
        #if canImport(NaturalLanguage)
        if wordSet.count >= 5 && candidates.count < Self.maxAutoTagsPerPin {
            let stopWords: Set<String> = [
                "the", "and", "for", "with", "this", "that", "from", "have", "your", "about",
                "into", "just", "some", "more", "very", "here", "there", "what", "when", "http", "https", "www", "com",
                "kind", "cheat", "little", "half", "every", "make", "today", "tomorrow", "week", "time", "year", "people"
            ]
            let tagger = NLTagger(tagSchemes: [.lexicalClass])
            let sample = String(combined.prefix(800))
            tagger.string = sample
            var nounCounts: [String: Int] = [:]
            tagger.enumerateTags(
                in: sample.startIndex..<sample.endIndex,
                unit: .word,
                scheme: .lexicalClass,
                options: [.omitPunctuation, .omitWhitespace, .omitOther]
            ) { tag, range in
                if tag == .noun {
                    let word = PinMetadata.normalizeTag(String(sample[range]))
                    if word.count >= 4 && !stopWords.contains(word) && Self.isHighSignalTag(word) {
                        nounCounts[word, default: 0] += 1
                    }
                }
                return true
            }
            let rankedNouns = nounCounts
                .filter { $0.value >= 2 || Self.curatedTopicVocab.contains($0.key) }
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .map(\.key)
            candidates.append(contentsOf: rankedNouns.prefix(2))
        }
        #endif

        let normalized = PinMetadata.normalizeTagList(candidates)
            .filter { Self.isHighSignalTag($0) }
        return Array(normalized.prefix(Self.maxAutoTagsPerPin))
    }

    // MARK: - Apple Intelligence (FoundationModels)

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private func generateTagsWithFoundationModels(
        text: String,
        ocr: String?,
        visionLabels: [String],
        link: PinLinkMetadata?,
        existingTags: [String]
    ) async -> [String] {
        guard SystemLanguageModel.default.availability == .available else { return [] }
        let existingHint = existingTags.isEmpty
            ? ""
            : "\n4. Reuse one of these existing tags ONLY if it genuinely fits the topic: \(existingTags.joined(separator: ", "))."
        let instructions = """
        You categorize personal pinboard items into crisp, high-level semantic topic tags (examples: design, ui, swift, shaders, ai, prompts, research, receipts, finance, recipes, fitness, reading, quotes, architecture, travel, music, study).
        Strict rules:
        1. Output 1 or AT MOST 2 tags separated by a comma, lowercase, single words or hyphenated, NO # symbol, NO explanation.
        2. NEVER output generic format or filler words (strictly forbidden: note, photo, image, screenshot, link, bookmark, text, misc, general, other, this, test, untitled).
        3. NEVER echo random short words or typos. If the item is too short, vague, or gibberish to have a real topic, output EXACTLY: none\(existingHint)
        """
        var promptParts: [String] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            promptParts.append("Text: \(String(text.prefix(600)))")
        }
        if let ocr, !ocr.isEmpty {
            promptParts.append("Image OCR: \(String(ocr.prefix(600)))")
        }
        if !visionLabels.isEmpty {
            promptParts.append("Image Scene: \(visionLabels.prefix(5).joined(separator: ", "))")
        }
        if let link {
            promptParts.append("Link Domain: \(link.domain), Title: \(link.title ?? ""), Summary: \(link.summary ?? "")")
        }
        guard !promptParts.isEmpty else { return [] }

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: promptParts.joined(separator: "\n"))
            let trimmed = response.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "none" || trimmed.isEmpty {
                return []
            }
            let rawTags = trimmed
                .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
                .map { String($0) }
            let clean = PinMetadata.normalizeTagList(rawTags).filter { Self.isHighSignalTag($0) }
            return Array(clean.prefix(Self.maxAutoTagsPerPin))
        } catch {
            return []
        }
    }
    #endif

    // MARK: - Vision OCR & Scene Classification

    #if canImport(Vision) && canImport(CoreGraphics)
    private func analyzeImageOnDevice(_ cgImage: CGImage) -> (ocr: String, labels: [String]) {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true

        let classifyRequest = VNClassifyImageRequest()
        try? handler.perform([textRequest, classifyRequest])

        let ocrLines = (textRequest.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let topLabels = (classifyRequest.results ?? [])
            .filter { $0.confidence >= 0.55 }
            .prefix(2)
            .map { $0.identifier.replacingOccurrences(of: "_", with: "-") }

        return (ocrLines.joined(separator: "\n"), Array(topLabels))
    }
    #endif

    // MARK: - Lightweight Link Unfurl

    private func fetchLinkMetadata(urlString: String) async -> PinLinkMetadata? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.5
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<400).contains(http.statusCode),
              let html = String(data: data.prefix(65_536), encoding: .utf8) else {
            return nil
        }

        let ogTitle = extractMetaContent(in: html, property: "og:title")
        let htmlTitle = extractHTMLTag(in: html, tag: "title")
        let ogDesc = extractMetaContent(in: html, property: "og:description")
            ?? extractMetaContent(in: html, name: "description")

        let resolvedTitle = decodeHTMLEntities(ogTitle ?? htmlTitle ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSummary = decodeHTMLEntities(ogDesc ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PinLinkMetadata(
            urlString: urlString,
            title: resolvedTitle.isEmpty ? nil : String(resolvedTitle.prefix(140)),
            summary: resolvedSummary.isEmpty ? nil : String(resolvedSummary.prefix(240))
        )
    }

    private var regexCache: [String: NSRegularExpression] = [:]

    private func cachedRegex(_ pattern: String) -> NSRegularExpression? {
        if let hit = regexCache[pattern] { return hit }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        regexCache[pattern] = compiled
        return compiled
    }

    private func extractMetaContent(in html: String, property: String? = nil, name: String? = nil) -> String? {
        let keyAttr = property != nil ? "property" : "name"
        let keyVal = property ?? name ?? ""
        let pattern = #"<meta[^>]+?"# + keyAttr + #"\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: keyVal) + #"["'][^>]+?content\s*=\s*["']([^"']+)["']"#
        if let regex = cachedRegex(pattern),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
           let r = Range(match.range(at: 1), in: html) {
            return String(html[r])
        }
        return nil
    }

    private func extractHTMLTag(in html: String, tag: String) -> String? {
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        if let regex = cachedRegex(pattern),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
           let r = Range(match.range(at: 1), in: html) {
            return String(html[r])
        }
        return nil
    }

    private func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
