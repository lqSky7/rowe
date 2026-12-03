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
/// - Generates 2–4 normalized lowercase tags via Apple Intelligence (`FoundationModels` on iOS/macOS 26+)
///   with a fast deterministic `NaturalLanguage` + Vision + domain fallback.
public actor PinIntelligenceActor {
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

        let topExisting = Array(PinMetadata.normalizeTagList(existingBoardTags).prefix(30))
        let dismissed = Set(pin.dismissedAutoTags.map(PinMetadata.normalizeTag))
        let manual = Set(pin.manualTags.map(PinMetadata.normalizeTag))

        var generatedTags: [String] = []
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            generatedTags = await generateTagsWithFoundationModels(
                text: pin.text,
                ocr: combinedOCR,
                visionLabels: visionLabels,
                link: enrichedLink,
                existingTags: topExisting
            )
        }
        #endif

        if generatedTags.isEmpty {
            generatedTags = generateDeterministicFallbackTags(
                kind: pin.kind,
                text: pin.text,
                ocr: combinedOCR,
                visionLabels: visionLabels,
                link: enrichedLink,
                existingTags: topExisting
            )
        }

        let bannedFillerTags: Set<String> = [
            "misc", "miscellaneous", "general", "other", "none", "unknown", "untitled", "pin", "item"
        ]
        let filtered = PinMetadata.normalizeTagList(generatedTags)
            .filter { !dismissed.contains($0) && !manual.contains($0) && !bannedFillerTags.contains($0) }
        let finalTags: [String]
        if filtered.isEmpty {
            finalTags = generateDeterministicFallbackTags(
                kind: pin.kind,
                text: pin.text,
                ocr: combinedOCR,
                visionLabels: visionLabels,
                link: enrichedLink,
                existingTags: topExisting
            )
            .filter { !dismissed.contains($0) && !manual.contains($0) }
        } else {
            finalTags = filtered
        }
        return PinEnrichmentResult(
            autoTags: Array(finalTags.prefix(4)),
            extractedOCRText: combinedOCR,
            linkMetadata: enrichedLink
        )
    }

    // MARK: - Deterministic Fallback (Testable & Always Available)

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

        // 1. Reuse matching existing board tags first
        for existing in existingTags {
            let norm = PinMetadata.normalizeTag(existing)
            let spaced = norm.replacingOccurrences(of: "-", with: " ")
            if !norm.isEmpty && (combined.contains(norm) || combined.contains(spaced)) {
                candidates.append(norm)
            }
        }

        // 2. Domain rules for links
        if let domain = link?.domain.lowercased() {
            if domain.contains("github.com") { candidates.append("code") }
            else if domain.contains("figma.com") || domain.contains("dribbble.com") || domain.contains("cosmos.so") { candidates.append("design") }
            else if domain.contains("youtube.com") || domain.contains("youtu.be") { candidates.append("video") }
            else if domain.contains("arxiv.org") || domain.contains("scholar.google") { candidates.append("research") }
            else if domain.contains("twitter.com") || domain.contains("x.com") { candidates.append("social") }
            else if domain.contains("notion.so") || domain.contains("linear.app") { candidates.append("productivity") }
            else if let hostRoot = domain.split(separator: ".").first, hostRoot.count >= 3 {
                candidates.append(String(hostRoot))
            }
        }

        // 3. Lightweight keyword heuristics
        let keywordMap: [(needle: String, tag: String)] = [
            ("receipt", "receipts"), ("invoice", "receipts"), ("total $", "receipts"),
            ("swift", "swift"), ("shader", "shaders"), ("metal", "shaders"),
            ("design", "design"), ("typography", "typography"), ("font", "typography"),
            ("recipe", "recipes"), ("book", "reading"), ("quote", "quotes"),
            ("architecture", "architecture"), ("lecture", "study"), ("exam", "study"),
            ("todo", "ideas"), ("idea", "ideas"), ("ui", "ui")
        ]
        for pair in keywordMap where combined.contains(pair.needle) {
            candidates.append(pair.tag)
        }

        // 4. Vision scene labels
        for label in visionLabels.prefix(3) {
            let clean = PinMetadata.normalizeTag(label)
            if !clean.isEmpty && clean != "other" && clean != "structure" {
                candidates.append(clean)
            }
        }

        // 5. NaturalLanguage noun extraction
        #if canImport(NaturalLanguage)
        let stopWords: Set<String> = [
            "the", "and", "for", "with", "this", "that", "from", "have", "your", "about",
            "into", "just", "some", "more", "very", "here", "there", "what", "when", "http", "https", "www", "com"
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
                if word.count >= 3 && !stopWords.contains(word) {
                    nounCounts[word, default: 0] += 1
                }
            }
            return true
        }
        let rankedNouns = nounCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.map(\.key)
        candidates.append(contentsOf: rankedNouns.prefix(3))
        #endif

        // 6. Kind fallback so every pin gets at least 1 clean tag
        let normalized = PinMetadata.normalizeTagList(candidates)
        if !normalized.isEmpty {
            return Array(normalized.prefix(4))
        }
        switch kind {
        case .media: return ["photo"]
        case .link: return ["bookmark"]
        case .text: return ["note"]
        }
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
        let instructions = """
        You tag personal pinboard items for fast retrieval.
        Respond with ONLY 2 to 4 concise lowercase single-or-hyphenated tags separated by commas, with no # symbol and no extra words.
        Prefer reusing one of these existing board tags when accurate: \(existingTags.joined(separator: ", ")).
        """
        var promptParts: [String] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            promptParts.append("Note: \(String(text.prefix(600)))")
        }
        if let ocr, !ocr.isEmpty {
            promptParts.append("Image OCR: \(String(ocr.prefix(600)))")
        }
        if !visionLabels.isEmpty {
            promptParts.append("Image Labels: \(visionLabels.prefix(6).joined(separator: ", "))")
        }
        if let link {
            promptParts.append("Link Domain: \(link.domain), Title: \(link.title ?? ""), Summary: \(link.summary ?? "")")
        }
        guard !promptParts.isEmpty else { return [] }

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: promptParts.joined(separator: "\n"))
            let rawTags = response.content
                .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
                .map { String($0) }
            return PinMetadata.normalizeTagList(rawTags)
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
            .filter { $0.confidence >= 0.35 }
            .prefix(4)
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

    private func extractMetaContent(in html: String, property: String? = nil, name: String? = nil) -> String? {
        let keyAttr = property != nil ? "property" : "name"
        let keyVal = property ?? name ?? ""
        let pattern = #"<meta[^>]+?"# + keyAttr + #"\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: keyVal) + #"["'][^>]+?content\s*=\s*["']([^"']+)["']"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
           let r = Range(match.range(at: 1), in: html) {
            return String(html[r])
        }
        return nil
    }

    private func extractHTMLTag(in html: String, tag: String) -> String? {
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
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
