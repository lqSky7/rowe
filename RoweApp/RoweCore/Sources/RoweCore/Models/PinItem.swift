import Foundation

public enum PinContentKind: String, Codable, CaseIterable, Sendable {
    case text       // Pure thought, quote, or snippet
    case media      // 1..N photos (with optional caption)
    case link       // URL card (with optional fetched OG title/image + note)
}

public struct PinMediaAttachment: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var imageBase64: String      // Compressed JPEG (maxDimension: 1280, quality: 0.74)
    public var width: Int               // Stored upfront so Masonry layout never jumps while decoding
    public var height: Int
    public var dominantHex: String?     // Sampled average hex for instant placeholder & subtle card rim

    public init(
        id: String = UUID().uuidString,
        imageBase64: String,
        width: Int,
        height: Int,
        dominantHex: String? = nil
    ) {
        self.id = id
        self.imageBase64 = imageBase64
        self.width = max(1, width)
        self.height = max(1, height)
        self.dominantHex = dominantHex
    }

    public var aspectRatio: Double {
        guard width > 0, height > 0 else { return 1.0 }
        return min(max(Double(width) / Double(height), 0.42), 2.4)
    }
}

public struct PinLinkMetadata: Codable, Hashable, Sendable {
    public var urlString: String
    public var domain: String
    public var title: String?
    public var summary: String?
    public var previewImageBase64: String?

    public init(
        urlString: String,
        domain: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        previewImageBase64: String? = nil
    ) {
        self.urlString = urlString
        if let domain, !domain.isEmpty {
            self.domain = domain
        } else if let host = URL(string: urlString)?.host {
            self.domain = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        } else {
            self.domain = urlString
        }
        self.title = title
        self.summary = summary
        self.previewImageBase64 = previewImageBase64
    }
}

public struct PinMetadata: Codable, Hashable, Sendable {
    public var kind: PinContentKind
    public var text: String
    public var attachments: [PinMediaAttachment]
    public var link: PinLinkMetadata?
    public var autoTags: [String]
    public var manualTags: [String]
    public var dismissedAutoTags: [String]
    public var extractedOCRText: String?
    public var isTaggingInFlight: Bool
    public var sortOrder: Double
    public var createdAt: Date

    public init(
        kind: PinContentKind = .text,
        text: String = "",
        attachments: [PinMediaAttachment] = [],
        link: PinLinkMetadata? = nil,
        autoTags: [String] = [],
        manualTags: [String] = [],
        dismissedAutoTags: [String] = [],
        extractedOCRText: String? = nil,
        isTaggingInFlight: Bool = false,
        sortOrder: Double = Date().timeIntervalSince1970,
        createdAt: Date = Date()
    ) {
        self.kind = kind
        self.text = text
        self.attachments = attachments
        self.link = link
        self.autoTags = Self.normalizeTagList(autoTags)
        self.manualTags = Self.normalizeTagList(manualTags)
        self.dismissedAutoTags = Self.normalizeTagList(dismissedAutoTags)
        self.extractedOCRText = extractedOCRText
        self.isTaggingInFlight = isTaggingInFlight
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case kind, text, attachments, link
        case autoTags, manualTags, dismissedAutoTags
        case extractedOCRText, sortOrder, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(PinContentKind.self, forKey: .kind) ?? .text
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        attachments = try c.decodeIfPresent([PinMediaAttachment].self, forKey: .attachments) ?? []
        link = try c.decodeIfPresent(PinLinkMetadata.self, forKey: .link)
        autoTags = Self.normalizeTagList(try c.decodeIfPresent([String].self, forKey: .autoTags) ?? [])
        manualTags = Self.normalizeTagList(try c.decodeIfPresent([String].self, forKey: .manualTags) ?? [])
        dismissedAutoTags = Self.normalizeTagList(try c.decodeIfPresent([String].self, forKey: .dismissedAutoTags) ?? [])
        extractedOCRText = try c.decodeIfPresent(String.self, forKey: .extractedOCRText)
        isTaggingInFlight = false
        sortOrder = try c.decodeIfPresent(Double.self, forKey: .sortOrder) ?? Date().timeIntervalSince1970
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(text, forKey: .text)
        try c.encode(attachments, forKey: .attachments)
        try c.encodeIfPresent(link, forKey: .link)
        try c.encode(autoTags, forKey: .autoTags)
        try c.encode(manualTags, forKey: .manualTags)
        try c.encode(dismissedAutoTags, forKey: .dismissedAutoTags)
        try c.encodeIfPresent(extractedOCRText, forKey: .extractedOCRText)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(createdAt, forKey: .createdAt)
    }

    /// Deduplicated union of manualTags + autoTags minus dismissedAutoTags, preserving order.
    public var effectiveTags: [String] {
        let dismissed = Set(dismissedAutoTags.map(Self.normalizeTag))
        var seen = Set<String>()
        var result: [String] = []
        for raw in manualTags {
            let norm = Self.normalizeTag(raw)
            if !norm.isEmpty && seen.insert(norm).inserted {
                result.append(norm)
            }
        }
        for raw in autoTags {
            let norm = Self.normalizeTag(raw)
            if !norm.isEmpty && !dismissed.contains(norm) && seen.insert(norm).inserted {
                result.append(norm)
            }
        }
        return result
    }

    public var displayTitle: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? trimmed
            return firstLine.count > 80 ? String(firstLine.prefix(80)) + "…" : firstLine
        }
        if let linkTitle = link?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !linkTitle.isEmpty {
            return linkTitle
        }
        if let domain = link?.domain, !domain.isEmpty {
            return domain
        }
        if !attachments.isEmpty {
            return attachments.count == 1 ? "Photo Pin" : "Photo Pin (\(attachments.count))"
        }
        return "Untitled Pin"
    }

    public static func normalizeTag(_ raw: String) -> String {
        let stripped = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        let allowed = stripped.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
        let collapsed = String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(collapsed.prefix(28))
    }

    public static func normalizeTagList(_ rawList: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in rawList {
            let norm = normalizeTag(raw)
            if !norm.isEmpty && seen.insert(norm).inserted {
                out.append(norm)
            }
        }
        return out
    }

    /// Detects the first HTTP(S) URL inside freeform text.
    public static func extractFirstURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    return url
                }
            }
        }
        return nil
    }
}
