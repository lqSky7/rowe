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

public enum PinLinkCardType: String, Codable, CaseIterable, Sendable {
    case link
    case article
    case post
    case video
    case image
    case repo
    case discussion
    case audio
}

public struct PinLinkMetadata: Codable, Hashable, Sendable {
    public static let currentPreviewVersion = 2

    public var urlString: String
    public var domain: String
    public var title: String?
    public var summary: String?
    public var previewImageBase64: String?

    // Rich preview metadata (all optional for backward compatibility)
    public var cardType: PinLinkCardType?
    public var siteName: String?
    public var authorName: String?
    public var authorHandle: String?
    public var authorVerified: Bool?
    public var authorAvatarBase64: String?
    public var faviconBase64: String?
    public var previewAspectRatio: Double?
    public var previewDominantHex: String?
    public var mediaCount: Int?
    public var isVideo: Bool?
    public var videoDurationSeconds: Int?
    public var publishedAt: Date?
    public var quotedAuthor: String?
    public var quotedText: String?
    public var metricsLabel: String?
    public var previewVersion: Int?
    public var fetchedAt: Date?

    public init(
        urlString: String,
        domain: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        previewImageBase64: String? = nil,
        cardType: PinLinkCardType? = nil,
        siteName: String? = nil,
        authorName: String? = nil,
        authorHandle: String? = nil,
        authorVerified: Bool? = nil,
        authorAvatarBase64: String? = nil,
        faviconBase64: String? = nil,
        previewAspectRatio: Double? = nil,
        previewDominantHex: String? = nil,
        mediaCount: Int? = nil,
        isVideo: Bool? = nil,
        videoDurationSeconds: Int? = nil,
        publishedAt: Date? = nil,
        quotedAuthor: String? = nil,
        quotedText: String? = nil,
        metricsLabel: String? = nil,
        previewVersion: Int? = nil,
        fetchedAt: Date? = nil
    ) {
        self.urlString = urlString
        if let domain, !domain.isEmpty {
            self.domain = domain
        } else {
            self.domain = Self.normalizedHost(from: urlString)
        }
        self.title = title
        self.summary = summary
        self.previewImageBase64 = previewImageBase64
        self.cardType = cardType
        self.siteName = siteName
        self.authorName = authorName
        self.authorHandle = authorHandle
        self.authorVerified = authorVerified
        self.authorAvatarBase64 = authorAvatarBase64
        self.faviconBase64 = faviconBase64
        self.previewAspectRatio = previewAspectRatio.map { min(max($0, 0.45), 2.4) }
        self.previewDominantHex = previewDominantHex
        self.mediaCount = mediaCount
        self.isVideo = isVideo
        self.videoDurationSeconds = videoDurationSeconds
        self.publishedAt = publishedAt
        self.quotedAuthor = quotedAuthor
        self.quotedText = quotedText
        self.metricsLabel = metricsLabel
        self.previewVersion = previewVersion
        self.fetchedAt = fetchedAt
    }

    public var isLegacyOrIncomplete: Bool {
        if (previewVersion ?? 0) < Self.currentPreviewVersion {
            return true
        }
        let hasTitle = !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasSummary = !(summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasImage = !(previewImageBase64?.isEmpty ?? true)
        return !hasTitle && !hasSummary && !hasImage
    }

    public var isTwitterOrX: Bool {
        let host = domain.lowercased()
        return host == "x.com"
            || host == "twitter.com"
            || host.hasSuffix(".x.com")
            || host.hasSuffix(".twitter.com")
            || host.contains("fxtwitter.com")
            || host.contains("vxtwitter.com")
            || host.contains("fixupx.com")
            || host.contains("fixvx.com")
    }

    public var isBluesky: Bool {
        let host = domain.lowercased()
        return host == "bsky.app" || host.hasSuffix(".bsky.app")
    }

    public var isYouTube: Bool {
        let host = domain.lowercased()
        return host.contains("youtube.com") || host == "youtu.be"
    }

    public var isGitHub: Bool {
        domain.lowercased() == "github.com" || domain.lowercased().hasSuffix(".github.com")
    }

    public var isReddit: Bool {
        let host = domain.lowercased()
        return host.contains("reddit.com") || host == "redd.it"
    }

    public var isSocialPost: Bool {
        cardType == .post
    }

    public var displaySiteName: String {
        if let s = siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        if isTwitterOrX { return "X" }
        if isYouTube { return "YouTube" }
        if isBluesky { return "Bluesky" }
        if isGitHub { return "GitHub" }
        if isReddit { return "Reddit" }
        return domain
    }

    public var hasRichPreview: Bool {
        let hasTitle = !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasSummary = !(summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasImage = !(previewImageBase64?.isEmpty ?? true)
        let hasAuthor = !(authorName?.isEmpty ?? true) || !(authorHandle?.isEmpty ?? true)
        let hasQuote = !(quotedText?.isEmpty ?? true)
        return hasTitle || hasSummary || hasImage || hasAuthor || hasQuote
    }

    public var formattedDuration: String? {
        guard let seconds = videoDurationSeconds, seconds > 0 else { return nil }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    public var formattedHandle: String? {
        guard let h = authorHandle?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty else {
            return nil
        }
        if h.hasPrefix("@") || h.hasPrefix("r/") || h.hasPrefix("u/") || h.contains("/") {
            return h
        }
        return "@\(h)"
    }

    public var preferredDisplayTitle: String {
        if cardType == .post {
            let authorLabel: String = {
                if let name = authorName, !name.isEmpty, let handle = formattedHandle {
                    return "\(name) (\(handle))"
                }
                if let name = authorName, !name.isEmpty { return name }
                if let handle = formattedHandle { return handle }
                return displaySiteName
            }()
            if let body = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                let firstLine = body.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? body
                let combined = "\(authorLabel): \(firstLine)"
                return combined.count > 88 ? String(combined.prefix(88)) + "…" : combined
            }
            if let title, !title.isEmpty {
                return title.count > 88 ? String(title.prefix(88)) + "…" : title
            }
            return authorLabel
        }
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t.count > 88 ? String(t.prefix(88)) + "…" : t
        }
        if let s = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let firstLine = s.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? s
            return firstLine.count > 88 ? String(firstLine.prefix(88)) + "…" : firstLine
        }
        return displaySiteName
    }

    public static func normalizedHost(from urlString: String) -> String {
        guard let host = URL(string: urlString)?.host?.lowercased(), !host.isEmpty else {
            return urlString
        }
        var cleaned = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        if cleaned == "mobile.twitter.com" || cleaned == "mobile.x.com"
            || cleaned == "vxtwitter.com" || cleaned == "fxtwitter.com"
            || cleaned == "fixupx.com" || cleaned == "fixvx.com" {
            cleaned = "x.com"
        }
        if cleaned == "m.youtube.com" { cleaned = "youtube.com" }
        if cleaned == "old.reddit.com" || cleaned == "np.reddit.com" || cleaned == "new.reddit.com" {
            cleaned = "reddit.com"
        }
        return cleaned
    }

    public static func textIsOnlyURL(_ text: String, urlString: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed == urlString.trimmingCharacters(in: .whitespacesAndNewlines) {
            return true
        }
        let stripTrailing: (String) -> String = { s in
            var copy = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if copy.hasPrefix("https://") { copy.removeFirst(8) }
            else if copy.hasPrefix("http://") { copy.removeFirst(7) }
            if copy.hasPrefix("www.") { copy.removeFirst(4) }
            while copy.hasSuffix("/") { copy.removeLast() }
            return copy
        }
        return !trimmed.contains(where: { $0.isWhitespace }) && stripTrailing(trimmed) == stripTrailing(urlString)
    }

    public static func formatCompactCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            let v = Double(count) / 1_000_000.0
            return v >= 10 ? String(format: "%.0fM", v) : String(format: "%.1fM", v).replacingOccurrences(of: ".0M", with: "M")
        }
        if count >= 1_000 {
            let v = Double(count) / 1_000.0
            return v >= 10 ? String(format: "%.0fK", v) : String(format: "%.1fK", v).replacingOccurrences(of: ".0K", with: "K")
        }
        return "\(count)"
    }

    /// Merges two link metadata snapshots cleanly so a richer fetched preview is never wiped by a bare URL.
    public static func merged(local: PinLinkMetadata, remote: PinLinkMetadata, preferRemote: Bool) -> PinLinkMetadata {
        let primary = preferRemote ? remote : local
        let fallback = preferRemote ? local : remote
        let primaryVer = primary.previewVersion ?? 0
        let fallbackVer = fallback.previewVersion ?? 0
        // Always favor whichever snapshot has the strictly higher previewVersion if primary is empty.
        let p: PinLinkMetadata
        let f: PinLinkMetadata
        if fallbackVer > primaryVer && !primary.hasRichPreview {
            p = fallback
            f = primary
        } else {
            p = primary
            f = fallback
        }
        func nonEmpty(_ a: String?, _ b: String?) -> String? {
            if let a, !a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return a }
            if let b, !b.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return b }
            return nil
        }
        return PinLinkMetadata(
            urlString: nonEmpty(p.urlString, f.urlString) ?? p.urlString,
            domain: nonEmpty(p.domain, f.domain),
            title: nonEmpty(p.title, f.title),
            summary: nonEmpty(p.summary, f.summary),
            previewImageBase64: nonEmpty(p.previewImageBase64, f.previewImageBase64),
            cardType: p.cardType ?? f.cardType,
            siteName: nonEmpty(p.siteName, f.siteName),
            authorName: nonEmpty(p.authorName, f.authorName),
            authorHandle: nonEmpty(p.authorHandle, f.authorHandle),
            authorVerified: p.authorVerified ?? f.authorVerified,
            authorAvatarBase64: nonEmpty(p.authorAvatarBase64, f.authorAvatarBase64),
            faviconBase64: nonEmpty(p.faviconBase64, f.faviconBase64),
            previewAspectRatio: p.previewAspectRatio ?? f.previewAspectRatio,
            previewDominantHex: nonEmpty(p.previewDominantHex, f.previewDominantHex),
            mediaCount: p.mediaCount ?? f.mediaCount,
            isVideo: p.isVideo ?? f.isVideo,
            videoDurationSeconds: p.videoDurationSeconds ?? f.videoDurationSeconds,
            publishedAt: p.publishedAt ?? f.publishedAt,
            quotedAuthor: nonEmpty(p.quotedAuthor, f.quotedAuthor),
            quotedText: nonEmpty(p.quotedText, f.quotedText),
            metricsLabel: nonEmpty(p.metricsLabel, f.metricsLabel),
            previewVersion: max(primaryVer, fallbackVer) > 0 ? max(primaryVer, fallbackVer) : nil,
            fetchedAt: p.fetchedAt ?? f.fetchedAt
        )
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
        if let link {
            if trimmed.isEmpty || PinLinkMetadata.textIsOnlyURL(trimmed, urlString: link.urlString) {
                return link.preferredDisplayTitle
            }
        }
        if !trimmed.isEmpty {
            let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? trimmed
            return firstLine.count > 80 ? String(firstLine.prefix(80)) + "…" : firstLine
        }
        if let linkTitle = link?.preferredDisplayTitle, !linkTitle.isEmpty {
            return linkTitle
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

    private static let linkDetectorLock = NSLock()
    private static let sharedLinkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )

    /// Detects the first HTTP(S) URL inside freeform text using a shared `NSDataDetector`.
    public static func extractFirstURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let detector = sharedLinkDetector else { return nil }
        // Fast skip: HTTP(S) URLs always contain a dot or "://".
        guard trimmed.contains(".") || trimmed.contains("://") else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        linkDetectorLock.lock()
        let matches = detector.matches(in: trimmed, options: [], range: range)
        linkDetectorLock.unlock()
        for match in matches {
            if let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return url
            }
        }
        return nil
    }
}
