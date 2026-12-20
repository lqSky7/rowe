import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// High-power cross-platform URL preview & unfurl engine for Rowe Pinboard.
/// Supports rich native API extraction for:
/// - Twitter / X posts, threads, X Articles, video/photo posts, quote tweets, and profiles
///   (VxTwitter + FxTwitter concurrent race → X Syndication CDN → publish.x.com oEmbed → Twitterbot OG)
/// - YouTube (oEmbed + maxres/hq thumbnail fallback)
/// - Bluesky (public AppView getPostThread API with quotes, media, avatars, metrics)
/// - Mastodon (public statuses API for `/@user/<id>` URLs)
/// - Reddit (public `.json?raw_json=1` with galleries, video badges, scores, comments)
/// - GitHub (public REST API for repositories with stars, language, owner avatar, OG social card)
/// - Wikipedia (REST page summary API)
/// - Known oEmbed providers (Vimeo, TikTok, Spotify, SoundCloud, Flickr, Loom)
/// - Direct image URLs (by extension or `Content-Type: image/*`)
/// - Universal HTML fallback (OpenGraph + Twitter Card + JSON-LD + citation/arXiv + oEmbed auto-discovery
///   + favicon + crawler UA retry for JS-gated sites like Instagram, Threads, LinkedIn, Medium, Substack)
public actor PinLinkPreviewFetcher {
    public static let shared = PinLinkPreviewFetcher()

    private static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"
    private static let crawlerUA = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"
    private static let twitterBotUA = "Twitterbot/1.0"
    private static let apiUA = "RoweApp/1.0 (+https://rowe.app)"
    private static let redditUA = "macos:app.rowe.pinboard:v1.0 (by /u/roweapp)"

    private static let maxHTMLBytes = 512 * 1024
    private static let maxHeroRawBytes = 150 * 1024
    private static let maxAvatarRawBytes = 12 * 1024
    private static let maxFaviconRawBytes = 8 * 1024
    private static let maxImageDownloadBytes = 6 * 1024 * 1024

    private static let shortenerHosts: Set<String> = [
        "t.co", "bit.ly", "tinyurl.com", "ow.ly", "buff.ly", "is.gd", "x.gd",
        "rb.gy", "lnkd.in", "vm.tiktok.com", "vt.tiktok.com", "redd.it", "goo.gl", "t.ly"
    ]

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "avif"
    ]

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8.0
            config.timeoutIntervalForResource = 16.0
            config.httpMaximumConnectionsPerHost = 4
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: - Public Entry Point

    public func fetchPreview(for rawURLString: String, existing: PinLinkMetadata? = nil) async -> PinLinkMetadata? {
        guard let initialURL = Self.validatedHTTPURL(from: rawURLString) else {
            return existing
        }

        // Expand shortlinks (t.co, bit.ly, vm.tiktok.com, Reddit /s/ share links, etc.)
        let resolvedURL = await resolveShortlinkIfNeeded(initialURL)
        let canonicalString = resolvedURL.absoluteString
        let displayDomain = PinLinkMetadata.normalizedHost(from: canonicalString)

        var result: PinLinkMetadata?

        // 1. Direct image URL by extension
        if Self.isDirectImageURL(resolvedURL) {
            result = await fetchDirectImagePreview(url: resolvedURL, originalURLString: rawURLString)
        }

        // 2. Twitter / X (Status OR Profile)
        if result == nil, let statusID = Self.extractTwitterStatusID(from: resolvedURL) {
            result = await fetchTwitterStatusPreview(
                statusID: statusID,
                canonicalURL: canonicalString,
                originalURLString: rawURLString
            )
        } else if result == nil, let handle = Self.extractTwitterProfileHandle(from: resolvedURL) {
            result = await fetchTwitterProfilePreview(
                handle: handle,
                originalURLString: rawURLString
            )
        }

        // 3. YouTube
        if result == nil, let videoID = Self.extractYouTubeVideoID(from: resolvedURL) {
            result = await fetchYouTubePreview(
                videoID: videoID,
                canonicalURL: resolvedURL,
                originalURLString: rawURLString
            )
        }

        // 4. Bluesky
        if result == nil, let bsky = Self.extractBlueskyPost(from: resolvedURL) {
            result = await fetchBlueskyPreview(
                actor: bsky.actor,
                rkey: bsky.rkey,
                originalURLString: rawURLString
            )
        }

        // 5. Reddit
        if result == nil, let postID = Self.extractRedditPostID(from: resolvedURL) {
            result = await fetchRedditPreview(
                postID: postID,
                canonicalURL: resolvedURL,
                originalURLString: rawURLString
            )
        }

        // 6. GitHub repo
        if result == nil, let repo = Self.extractGitHubRepo(from: resolvedURL) {
            result = await fetchGitHubRepoPreview(
                owner: repo.owner,
                repo: repo.repo,
                originalURLString: rawURLString
            )
        }

        // 7. Mastodon status
        if result == nil, let masto = Self.extractMastodonStatus(from: resolvedURL) {
            result = await fetchMastodonPreview(
                host: masto.host,
                statusID: masto.statusID,
                originalURLString: rawURLString
            )
        }

        // 8. Wikipedia summary
        if result == nil, let wiki = Self.extractWikipediaPage(from: resolvedURL) {
            result = await fetchWikipediaPreview(
                lang: wiki.lang,
                title: wiki.title,
                originalURLString: rawURLString
            )
        }

        // 9. Known oEmbed providers (Vimeo, TikTok, Spotify, SoundCloud, Flickr, Loom)
        if result == nil, let endpoint = Self.knownOEmbedEndpoint(for: resolvedURL) {
            result = await fetchOEmbedPreview(
                endpoint: endpoint,
                targetURL: resolvedURL,
                originalURLString: rawURLString
            )
        }

        // 10. Universal HTML / OpenGraph / Twitter Card / JSON-LD / oEmbed auto-discovery fallback
        if result == nil {
            result = await fetchGenericHTMLPreview(
                url: resolvedURL,
                originalURLString: rawURLString
            )
        }

        // Always keep original URL string and stamp version/timestamp on successful pass
        if var meta = result {
            meta.urlString = rawURLString
            if meta.domain.isEmpty { meta.domain = displayDomain }
            meta.previewVersion = PinLinkMetadata.currentPreviewVersion
            meta.fetchedAt = Date()
            if let existing {
                return PinLinkMetadata.merged(local: existing, remote: meta, preferRemote: true)
            }
            return meta
        }

        // Even if remote blocked everything, return a version-stamped fallback preserving existing metadata
        if var fallback = existing {
            fallback.fetchedAt = Date()
            return fallback
        }
        return PinLinkMetadata(
            urlString: rawURLString,
            domain: displayDomain,
            fetchedAt: Date()
        )
    }

    // MARK: - Shortlink Resolution

    private func resolveShortlinkIfNeeded(_ url: URL) async -> URL {
        guard let host = url.host?.lowercased() else { return url }
        let cleanedHost = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let isRedditShare = (cleanedHost.contains("reddit.com") && url.path.contains("/s/"))
        guard Self.shortenerHosts.contains(cleanedHost) || isRedditShare else {
            return url
        }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 4.5
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        if let (_, resp) = try? await session.data(for: req),
           let finalURL = resp.url,
           let scheme = finalURL.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return finalURL
        }
        // Some shorteners reject HEAD (e.g. t.co occasionally); try a tiny GET
        req.httpMethod = "GET"
        req.setValue("bytes=0-1024", forHTTPHeaderField: "Range")
        if let (_, resp) = try? await session.data(for: req),
           let finalURL = resp.url,
           let scheme = finalURL.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return finalURL
        }
        return url
    }

    // MARK: - Direct Image Preview

    private func fetchDirectImagePreview(url: URL, originalURLString: String) async -> PinLinkMetadata? {
        guard let encoded = await fetchAndEncodeImage(url: url, maxPixel: 960, maxBytes: Self.maxHeroRawBytes) else {
            return nil
        }
        let domain = PinLinkMetadata.normalizedHost(from: originalURLString)
        let fileName = url.lastPathComponent
        let cleanTitle = fileName.isEmpty || fileName == "/" ? nil : fileName
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: domain,
            title: cleanTitle,
            previewImageBase64: encoded.base64,
            cardType: .image,
            siteName: domain,
            previewAspectRatio: encoded.aspectRatio,
            previewDominantHex: encoded.dominantHex,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - Twitter / X (Multi-Source Bulletproof Cascade)

    private struct RawTweetResult: Sendable {
        var meta: PinLinkMetadata
        var heroImageURL: String?
        var avatarURL: String?
        var videoThumbURL: String?
        var isRich: Bool
    }

    private func fetchTwitterStatusPreview(
        statusID: String,
        canonicalURL: String,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        // Race VxTwitter & FxTwitter concurrently — whichever returns a valid rich payload first wins!
        let raced: RawTweetResult? = await withTaskGroup(of: RawTweetResult?.self) { group in
            group.addTask { [weak self] in
                await self?.fetchFromVxTwitter(statusID: statusID, originalURLString: originalURLString)
            }
            group.addTask { [weak self] in
                await self?.fetchFromFxTwitter(statusID: statusID, originalURLString: originalURLString)
            }
            var firstHit: RawTweetResult?
            for await candidate in group {
                if let hit = candidate, hit.isRich {
                    firstHit = hit
                    group.cancelAll()
                    break
                }
            }
            return firstHit
        }

        var chosen = raced

        // Fallback 3: X Official Syndication CDN JSON
        if chosen == nil {
            chosen = await fetchFromSyndication(statusID: statusID, originalURLString: originalURLString)
        }

        // Fallback 4: Official X oEmbed (publish.x.com)
        if chosen == nil {
            chosen = await fetchFromTwitterOEmbed(statusID: statusID, originalURLString: originalURLString)
        }

        // Fallback 5: Twitterbot / crawler OG HTML on fxtwitter/vxtwitter/x.com
        if chosen == nil {
            for host in ["https://vxtwitter.com/i/status/\(statusID)", "https://fxtwitter.com/i/status/\(statusID)", canonicalURL] {
                if let u = URL(string: host),
                   let og = await fetchGenericHTMLPreview(url: u, originalURLString: originalURLString, forceCrawlerFirst: true),
                   og.hasRichPreview {
                    var patched = og
                    patched.domain = "x.com"
                    patched.siteName = "X"
                    patched.cardType = .post
                    return patched
                }
            }
            return nil
        }

        guard var result = chosen else { return nil }
        // Download hero media + author avatar in parallel
        let heroCandidate = result.heroImageURL ?? result.videoThumbURL
        let avatarCandidate = result.avatarURL
        async let heroTask = fetchAndEncodeOptionalImage(urlString: heroCandidate, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        async let avatarTask = fetchAndEncodeOptionalImage(urlString: avatarCandidate, maxPixel: 96, maxBytes: Self.maxAvatarRawBytes)

        if let hero = await heroTask {
            result.meta.previewImageBase64 = hero.base64
            result.meta.previewAspectRatio = result.meta.previewAspectRatio ?? hero.aspectRatio
            result.meta.previewDominantHex = hero.dominantHex
        }
        if let avatar = await avatarTask {
            result.meta.authorAvatarBase64 = avatar.base64
        }
        result.meta.domain = "x.com"
        result.meta.siteName = "X"
        result.meta.cardType = result.meta.cardType ?? .post
        return result.meta
    }

    private func fetchFromVxTwitter(statusID: String, originalURLString: String) async -> RawTweetResult? {
        guard let apiURL = URL(string: "https://api.vxtwitter.com/Twitter/status/\(statusID)") else { return nil }
        guard let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.5) else {
            return nil
        }
        guard let parsed = Self.parseVxTwitterJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        return RawTweetResult(
            meta: parsed.meta,
            heroImageURL: parsed.heroImageURL,
            avatarURL: parsed.avatarURL,
            videoThumbURL: nil,
            isRich: true
        )
    }

    private func fetchFromFxTwitter(statusID: String, originalURLString: String) async -> RawTweetResult? {
        guard let apiURL = URL(string: "https://api.fxtwitter.com/status/\(statusID)") else { return nil }
        guard let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.0) else {
            return nil
        }
        guard let parsed = Self.parseFxTwitterJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        return RawTweetResult(
            meta: parsed.meta,
            heroImageURL: parsed.heroImageURL,
            avatarURL: parsed.avatarURL,
            videoThumbURL: nil,
            isRich: true
        )
    }

    private func fetchFromSyndication(statusID: String, originalURLString: String) async -> RawTweetResult? {
        let token = Self.twitterSyndicationToken(for: statusID)
        guard let apiURL = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(statusID)&lang=en&token=\(token)") else {
            return nil
        }
        guard let data = await fetchData(url: apiURL, userAgent: Self.browserUA, accept: "application/json", timeout: 5.5) else {
            return nil
        }
        guard let parsed = Self.parseSyndicationJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        return RawTweetResult(
            meta: parsed.meta,
            heroImageURL: parsed.heroImageURL,
            avatarURL: parsed.avatarURL,
            videoThumbURL: nil,
            isRich: true
        )
    }

    private func fetchFromTwitterOEmbed(statusID: String, originalURLString: String) async -> RawTweetResult? {
        let tweetURL = "https://x.com/i/status/\(statusID)"
        guard var comps = URLComponents(string: "https://publish.x.com/oembed") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "url", value: tweetURL),
            URLQueryItem(name: "omit_script", value: "true"),
            URLQueryItem(name: "dnt", value: "true")
        ]
        guard let apiURL = comps.url,
              let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 5.5),
              let meta = Self.parseTwitterOEmbedJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        return RawTweetResult(meta: meta, heroImageURL: nil, avatarURL: nil, videoThumbURL: nil, isRich: true)
    }

    private func fetchTwitterProfilePreview(handle: String, originalURLString: String) async -> PinLinkMetadata? {
        guard let apiURL = URL(string: "https://api.fxtwitter.com/\(handle)") else { return nil }
        guard let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.0),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let user = json["user"] as? [String: Any] else {
            return nil
        }
        let name = (user["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let screenName = (user["screen_name"] as? String) ?? handle
        let bio = (user["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let followers = user["followers"] as? Int
        let tweets = user["tweets"] as? Int
        var metricParts: [String] = []
        if let followers, followers > 0 { metricParts.append("\(PinLinkMetadata.formatCompactCount(followers)) followers") }
        if let tweets, tweets > 0 { metricParts.append("\(PinLinkMetadata.formatCompactCount(tweets)) posts") }
        let avatarURL = (user["avatar_url"] as? String).flatMap(URL.init(string:))
        let bannerURL = (user["banner_url"] as? String).flatMap(URL.init(string:))
        async let avatarTask = fetchAndEncodeOptionalImage(url: avatarURL, maxPixel: 96, maxBytes: Self.maxAvatarRawBytes)
        async let heroTask = fetchAndEncodeOptionalImage(url: bannerURL, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        let avatar = await avatarTask
        let hero = await heroTask
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: "x.com",
            title: name ?? "@\(screenName)",
            summary: bio?.isEmpty == false ? String(bio!.prefix(400)) : nil,
            previewImageBase64: hero?.base64,
            cardType: .post,
            siteName: "X",
            authorName: name,
            authorHandle: screenName,
            authorVerified: (user["verification"] as? [String: Any])?["verified"] as? Bool,
            authorAvatarBase64: avatar?.base64,
            previewAspectRatio: hero?.aspectRatio,
            previewDominantHex: hero?.dominantHex,
            metricsLabel: metricParts.isEmpty ? nil : metricParts.joined(separator: " · "),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - YouTube

    private func fetchYouTubePreview(
        videoID: String,
        canonicalURL: URL,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        let watchURL = "https://www.youtube.com/watch?v=\(videoID)"
        var comps = URLComponents(string: "https://www.youtube.com/oembed")
        comps?.queryItems = [
            URLQueryItem(name: "url", value: watchURL),
            URLQueryItem(name: "format", value: "json")
        ]
        var title: String?
        var authorName: String?
        var thumbURL: String?
        var aspectRatio: Double = 16.0 / 9.0

        if let oembedURL = comps?.url,
           let data = await fetchData(url: oembedURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.0),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            authorName = (json["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            thumbURL = json["thumbnail_url"] as? String
        }

        let isShort = canonicalURL.path.lowercased().contains("/shorts/")
        if isShort { aspectRatio = 9.0 / 16.0 }

        // Try crisp maxresdefault first, fall back to oEmbed thumbnail / hqdefault
        let candidateThumbs = [
            "https://i.ytimg.com/vi/\(videoID)/maxresdefault.jpg",
            thumbURL,
            "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
        ].compactMap { $0 }.compactMap(URL.init(string:))

        var hero: EncodedImage?
        for url in candidateThumbs {
            if let img = await fetchAndEncodeImage(url: url, maxPixel: 960, maxBytes: Self.maxHeroRawBytes) {
                // Skip YouTube's tiny grey 120×90 placeholder
                if img.width > 160 && img.height > 90 {
                    hero = img
                    break
                }
            }
        }

        guard title != nil || hero != nil else { return nil }
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: "youtube.com",
            title: title.map { String($0.prefix(180)) },
            previewImageBase64: hero?.base64,
            cardType: .video,
            siteName: "YouTube",
            authorName: authorName,
            previewAspectRatio: hero?.aspectRatio ?? aspectRatio,
            previewDominantHex: hero?.dominantHex,
            isVideo: true,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - Bluesky

    private func fetchBlueskyPreview(
        actor: String,
        rkey: String,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        guard var comps = URLComponents(string: "https://public.api.bsky.app/xrpc/app.bsky.feed.getPostThread") else {
            return nil
        }
        comps.queryItems = [
            URLQueryItem(name: "uri", value: "at://\(actor)/app.bsky.feed.post/\(rkey)"),
            URLQueryItem(name: "depth", value: "0")
        ]
        guard let apiURL = comps.url,
              let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.5),
              let parsed = Self.parseBlueskyThreadJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        var meta = parsed.meta
        async let heroTask = fetchAndEncodeOptionalImage(urlString: parsed.heroImageURL, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        async let avatarTask = fetchAndEncodeOptionalImage(urlString: parsed.avatarURL, maxPixel: 96, maxBytes: Self.maxAvatarRawBytes)

        if let hero = await heroTask {
            meta.previewImageBase64 = hero.base64
            meta.previewAspectRatio = meta.previewAspectRatio ?? hero.aspectRatio
            meta.previewDominantHex = hero.dominantHex
        }
        if let avatar = await avatarTask {
            meta.authorAvatarBase64 = avatar.base64
        }
        return meta
    }

    // MARK: - Reddit

    private func fetchRedditPreview(
        postID: String,
        canonicalURL: URL,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        let jsonURLs = [
            "https://www.reddit.com/comments/\(postID).json?raw_json=1",
            "https://old.reddit.com/comments/\(postID).json?raw_json=1"
        ].compactMap(URL.init(string:))

        for apiURL in jsonURLs {
            guard let data = await fetchData(url: apiURL, userAgent: Self.redditUA, accept: "application/json", timeout: 6.0),
                  let parsed = Self.parseRedditJSON(data: data, originalURLString: originalURLString) else {
                continue
            }
            var meta = parsed.meta
            if let imgStr = parsed.heroImageURL, let imgURL = URL(string: imgStr) {
                if let hero = await fetchAndEncodeImage(url: imgURL, maxPixel: 960, maxBytes: Self.maxHeroRawBytes) {
                    meta.previewImageBase64 = hero.base64
                    meta.previewAspectRatio = meta.previewAspectRatio ?? hero.aspectRatio
                    meta.previewDominantHex = hero.dominantHex
                }
            }
            return meta
        }

        // Fall back to OG HTML scraping with crawler UA
        return await fetchGenericHTMLPreview(url: canonicalURL, originalURLString: originalURLString, forceCrawlerFirst: true)
    }

    // MARK: - GitHub Repository

    private func fetchGitHubRepoPreview(
        owner: String,
        repo: String,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        guard let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)") else { return nil }
        guard let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/vnd.github+json", timeout: 6.0),
              let parsed = Self.parseGitHubRepoJSON(data: data, originalURLString: originalURLString) else {
            return nil
        }
        var meta = parsed.meta
        let ogURL = URL(string: "https://opengraph.githubassets.com/1/\(owner)/\(repo)")
        async let heroTask = fetchAndEncodeOptionalImage(url: ogURL, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        async let avatarTask = fetchAndEncodeOptionalImage(urlString: parsed.avatarURL, maxPixel: 96, maxBytes: Self.maxAvatarRawBytes)
        if let hero = await heroTask {
            meta.previewImageBase64 = hero.base64
            meta.previewAspectRatio = hero.aspectRatio
            meta.previewDominantHex = hero.dominantHex
        }
        if let avatar = await avatarTask {
            meta.authorAvatarBase64 = avatar.base64
        }
        return meta
    }

    // MARK: - Mastodon Status

    private func fetchMastodonPreview(
        host: String,
        statusID: String,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        guard let apiURL = URL(string: "https://\(host)/api/v1/statuses/\(statusID)"),
              let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 5.5),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contentHTML = json["content"] as? String else {
            return nil
        }
        let body = Self.stripHTMLTags(contentHTML).trimmingCharacters(in: .whitespacesAndNewlines)
        let account = json["account"] as? [String: Any]
        let name = (account?["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let acct = account?["acct"] as? String
        let avatarURL = (account?["avatar"] as? String).flatMap(URL.init(string:))
        let favs = json["favourites_count"] as? Int ?? 0
        let boosts = json["reblogs_count"] as? Int ?? 0
        let replies = json["replies_count"] as? Int ?? 0
        let media = (json["media_attachments"] as? [[String: Any]]) ?? []
        let firstMedia = media.first
        let isVideo = (firstMedia?["type"] as? String) == "video" || (firstMedia?["type"] as? String) == "gifv"
        let heroURLStr = (firstMedia?["preview_url"] as? String) ?? (firstMedia?["url"] as? String)

        async let heroTask = fetchAndEncodeOptionalImage(urlString: heroURLStr, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        async let avatarTask = fetchAndEncodeOptionalImage(url: avatarURL, maxPixel: 96, maxBytes: Self.maxAvatarRawBytes)
        let hero = await heroTask
        let avatar = await avatarTask

        let published = (json["created_at"] as? String).flatMap(Self.parseISO8601Date)
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: host,
            summary: body.isEmpty ? nil : String(body.prefix(500)),
            previewImageBase64: hero?.base64,
            cardType: .post,
            siteName: host,
            authorName: name?.isEmpty == false ? name : acct,
            authorHandle: acct,
            authorAvatarBase64: avatar?.base64,
            previewAspectRatio: hero?.aspectRatio,
            previewDominantHex: hero?.dominantHex,
            mediaCount: media.isEmpty ? nil : media.count,
            isVideo: isVideo ? true : nil,
            publishedAt: published,
            metricsLabel: Self.formatEngagement(likes: favs, reposts: boosts, replies: replies),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - Wikipedia

    private func fetchWikipediaPreview(
        lang: String,
        title: String,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        guard let encodedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let apiURL = URL(string: "https://\(lang).wikipedia.org/api/rest_v1/page/summary/\(encodedTitle)"),
              let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 5.5),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let pageTitle = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let extract = (json["extract"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = (json["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let thumbURL = ((json["originalimage"] as? [String: Any])?["source"] as? String)
            ?? ((json["thumbnail"] as? [String: Any])?["source"] as? String)
        let hero: EncodedImage? = await {
            guard let thumbURL, let u = URL(string: thumbURL) else { return nil }
            return await fetchAndEncodeImage(url: u, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        }()
        guard pageTitle != nil || extract != nil else { return nil }
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: "\(lang).wikipedia.org",
            title: pageTitle,
            summary: (extract?.isEmpty == false ? extract : desc).map { String($0.prefix(360)) },
            previewImageBase64: hero?.base64,
            cardType: .article,
            siteName: "Wikipedia",
            authorName: desc,
            previewAspectRatio: hero?.aspectRatio,
            previewDominantHex: hero?.dominantHex,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - oEmbed Helper

    private func fetchOEmbedPreview(
        endpoint: String,
        targetURL: URL,
        originalURLString: String
    ) async -> PinLinkMetadata? {
        guard var comps = URLComponents(string: endpoint) else { return nil }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "url" }) {
            items.append(URLQueryItem(name: "url", value: targetURL.absoluteString))
        }
        if !items.contains(where: { $0.name == "format" }) && endpoint.contains("soundcloud") {
            items.append(URLQueryItem(name: "format", value: "json"))
        }
        comps.queryItems = items
        guard let apiURL = comps.url,
              let data = await fetchData(url: apiURL, userAgent: Self.apiUA, accept: "application/json", timeout: 6.0),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (json["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = (json["provider_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = (json["type"] as? String)?.lowercased() ?? "link"
        let thumbStr = json["thumbnail_url"] as? String
        let tw = (json["thumbnail_width"] as? Double) ?? (json["width"] as? Double)
        let th = (json["thumbnail_height"] as? Double) ?? (json["height"] as? Double)
        let aspect: Double? = (tw != nil && th != nil && th! > 0) ? (tw! / th!) : nil

        let hero: EncodedImage? = await {
            guard let thumbStr, let u = URL(string: thumbStr) else { return nil }
            return await fetchAndEncodeImage(url: u, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        }()

        let cardType: PinLinkCardType
        if type == "video" || provider?.lowercased() == "tiktok" || provider?.lowercased() == "vimeo" || provider?.lowercased() == "loom" {
            cardType = .video
        } else if provider?.lowercased() == "spotify" || provider?.lowercased() == "soundcloud" {
            cardType = .audio
        } else if type == "photo" {
            cardType = .image
        } else {
            cardType = .link
        }

        let summaryFromHTML: String? = (json["html"] as? String).flatMap { html in
            let stripped = Self.stripHTMLTags(html).trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.count > 12 ? String(stripped.prefix(320)) : nil
        }

        guard title != nil || hero != nil || summaryFromHTML != nil else { return nil }
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: PinLinkMetadata.normalizedHost(from: originalURLString),
            title: title?.isEmpty == false ? String(title!.prefix(180)) : nil,
            summary: summaryFromHTML,
            previewImageBase64: hero?.base64,
            cardType: cardType,
            siteName: provider,
            authorName: author,
            previewAspectRatio: hero?.aspectRatio ?? aspect,
            previewDominantHex: hero?.dominantHex,
            isVideo: cardType == .video ? true : nil,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - Universal HTML / OpenGraph / Twitter Card / JSON-LD / Favicon Scraper

    private func fetchGenericHTMLPreview(
        url: URL,
        originalURLString: String,
        forceCrawlerFirst: Bool = false
    ) async -> PinLinkMetadata? {
        let agents = forceCrawlerFirst
            ? [Self.twitterBotUA, Self.crawlerUA, Self.browserUA]
            : [Self.browserUA, Self.crawlerUA, Self.twitterBotUA]

        var bestParsed: ParsedHTMLMetadata?
        var finalURL = url

        for ua in agents {
            var req = URLRequest(url: url)
            req.timeoutInterval = 7.5
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
            req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse else {
                continue
            }

            if let respURL = resp.url { finalURL = respURL }

            // Handle direct image response even when URL had no image extension!
            if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
               contentType.hasPrefix("image/"),
               (200..<300).contains(http.statusCode),
               let encoded = Self.compressAndEncodeImage(data: data, maxPixel: 960, maxBytes: Self.maxHeroRawBytes) {
                let domain = PinLinkMetadata.normalizedHost(from: originalURLString)
                return PinLinkMetadata(
                    urlString: originalURLString,
                    domain: domain,
                    previewImageBase64: encoded.base64,
                    cardType: .image,
                    siteName: domain,
                    previewAspectRatio: encoded.aspectRatio,
                    previewDominantHex: encoded.dominantHex,
                    previewVersion: PinLinkMetadata.currentPreviewVersion,
                    fetchedAt: Date()
                )
            }

            guard (200..<400).contains(http.statusCode) else {
                continue
            }

            let slice = data.prefix(Self.maxHTMLBytes)
            let html = String(data: slice, encoding: .utf8)
                ?? String(data: slice, encoding: .isoLatin1)
                ?? ""
            guard !html.isEmpty else { continue }

            let parsed = Self.parseHTMLMetadata(html, baseURL: finalURL)
            if bestParsed == nil || parsed.richnessScore > bestParsed!.richnessScore {
                bestParsed = parsed
            }
            // If we got both title and image/summary, no need to retry with crawler UA
            if parsed.title != nil && (parsed.imageURL != nil || parsed.summary != nil) && parsed.oEmbedURL == nil {
                break
            }
        }

        // If the page advertised an oEmbed endpoint, try enriching from it!
        if let oEmbedStr = bestParsed?.oEmbedURL, let oEmbedURL = URL(string: oEmbedStr) {
            if let oEmbedMeta = await fetchOEmbedPreview(
                endpoint: oEmbedURL.absoluteString,
                targetURL: finalURL,
                originalURLString: originalURLString
            ), oEmbedMeta.hasRichPreview {
                // Merge any extra HTML metadata (summary, favicon, publishedAt) into oEmbed result
                var merged = oEmbedMeta
                if merged.summary == nil { merged.summary = bestParsed?.summary }
                if merged.authorName == nil { merged.authorName = bestParsed?.authorName }
                if merged.publishedAt == nil { merged.publishedAt = bestParsed?.publishedAt }
                if let favStr = bestParsed?.faviconURL, let favURL = URL(string: favStr),
                   let fav = await fetchAndEncodeImage(url: favURL, maxPixel: 64, maxBytes: Self.maxFaviconRawBytes) {
                    merged.faviconBase64 = fav.base64
                }
                return merged
            }
        }

        guard let parsed = bestParsed,
              parsed.title != nil || parsed.summary != nil || parsed.imageURL != nil else {
            return nil
        }

        let domain = PinLinkMetadata.normalizedHost(from: originalURLString)
        async let heroTask: EncodedImage? = {
            guard let raw = parsed.imageURL, !Self.isJunkPreviewImageURL(raw), let imgURL = URL(string: raw) else {
                return nil
            }
            return await fetchAndEncodeImage(url: imgURL, maxPixel: 960, maxBytes: Self.maxHeroRawBytes)
        }()

        let faviconCandidate: URL? = {
            if let explicit = parsed.faviconURL, let u = URL(string: explicit) { return u }
            guard let host = finalURL.host, let scheme = finalURL.scheme else { return nil }
            return URL(string: "\(scheme)://\(host)/favicon.ico")
        }()
        async let faviconTask = fetchAndEncodeOptionalImage(url: faviconCandidate, maxPixel: 64, maxBytes: Self.maxFaviconRawBytes)

        let hero = await heroTask
        let favicon = await faviconTask

        let cardType: PinLinkCardType = {
            if let ogType = parsed.ogType?.lowercased() {
                if ogType.hasPrefix("video") { return .video }
                if ogType.hasPrefix("music") { return .audio }
                if ogType.hasPrefix("article") { return .article }
            }
            if domain.contains("medium.com") || domain.contains("substack.com") || domain.contains("arxiv.org") {
                return .article
            }
            return .link
        }()

        return PinLinkMetadata(
            urlString: originalURLString,
            domain: domain,
            title: parsed.title.map { String($0.prefix(180)) },
            summary: parsed.summary.map { String($0.prefix(340)) },
            previewImageBase64: hero?.base64,
            cardType: cardType,
            siteName: parsed.siteName.map { String($0.prefix(48)) },
            authorName: parsed.authorName.map { String($0.prefix(64)) },
            faviconBase64: favicon?.base64,
            previewAspectRatio: hero?.aspectRatio,
            previewDominantHex: hero?.dominantHex,
            isVideo: cardType == .video ? true : nil,
            publishedAt: parsed.publishedAt,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    // MARK: - Networking & Image Compression Helpers

    private func fetchData(url: URL, userAgent: String, accept: String, timeout: TimeInterval) async -> Data? {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else {
            return nil
        }
        return data
    }

    public struct EncodedImage: Sendable {
        public let base64: String
        public let width: Int
        public let height: Int
        public let aspectRatio: Double
        public let dominantHex: String?
    }

    private func fetchAndEncodeOptionalImage(urlString: String?, maxPixel: Int, maxBytes: Int) async -> EncodedImage? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        return await fetchAndEncodeImage(url: url, maxPixel: maxPixel, maxBytes: maxBytes)
    }

    private func fetchAndEncodeOptionalImage(url: URL?, maxPixel: Int, maxBytes: Int) async -> EncodedImage? {
        guard let url else { return nil }
        return await fetchAndEncodeImage(url: url, maxPixel: maxPixel, maxBytes: maxBytes)
    }

    private func fetchAndEncodeImage(url: URL, maxPixel: Int, maxBytes: Int) async -> EncodedImage? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 7.0
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("image/webp,image/jpeg,image/png,image/*;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count >= 120,
              data.count <= Self.maxImageDownloadBytes else {
            return nil
        }
        return Self.compressAndEncodeImage(data: data, maxPixel: maxPixel, maxBytes: maxBytes)
    }

    public nonisolated static func compressAndEncodeImage(
        data: Data,
        maxPixel: Int,
        maxBytes: Int
    ) -> EncodedImage? {
        #if canImport(ImageIO) && canImport(CoreGraphics) && canImport(UniformTypeIdentifiers)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 16 && h >= 16 else { return nil }
        let aspect = min(max(Double(w) / Double(h), 0.45), 2.4)
        let dominantHex = sampleDominantHex(cgImage)

        // Try progressively smaller JPEG quality until under maxBytes budget
        let qualities: [CGFloat] = maxPixel <= 96 ? [0.76, 0.56] : [0.74, 0.58, 0.44]
        for q in qualities {
            let outData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                outData,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else { continue }
            CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            if CGImageDestinationFinalize(dest), outData.length <= maxBytes {
                return EncodedImage(
                    base64: (outData as Data).base64EncodedString(),
                    width: w,
                    height: h,
                    aspectRatio: aspect,
                    dominantHex: dominantHex
                )
            }
        }

        // Last resort: downscale once more for huge high-entropy photos
        if maxPixel > 480 {
            return compressAndEncodeImage(data: data, maxPixel: 560, maxBytes: maxBytes)
        }
        return nil
        #else
        return nil
        #endif
    }

    #if canImport(CoreGraphics)
    private nonisolated static func sampleDominantHex(_ cgImage: CGImage) -> String? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }
    #endif

    // MARK: - Pure Static URL Extractors (Unit-Testable)

    public nonisolated static func validatedHTTPURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"))
            ? trimmed
            : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, host.contains(".") else {
            return nil
        }
        return url
    }

    public nonisolated static func isDirectImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return imageExtensions.contains(ext)
    }

    public nonisolated static func extractTwitterStatusID(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let isTwitterHost = host == "x.com" || host == "twitter.com"
            || host.hasSuffix(".x.com") || host.hasSuffix(".twitter.com")
            || host.contains("vxtwitter.com") || host.contains("fxtwitter.com")
            || host.contains("fixupx.com") || host.contains("fixvx.com")
            || host.contains("nitter.")
        guard isTwitterHost else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        for (idx, part) in parts.enumerated() {
            let lower = part.lowercased()
            if (lower == "status" || lower == "statuses"), idx + 1 < parts.count {
                let candidate = parts[idx + 1]
                if candidate.allSatisfy(\.isNumber) && !candidate.isEmpty {
                    return candidate
                }
            }
        }
        return nil
    }

    public nonisolated static func extractTwitterProfileHandle(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        guard host == "x.com" || host == "twitter.com" || host == "www.x.com" || host == "www.twitter.com" || host == "mobile.twitter.com" || host == "mobile.x.com" else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1 else { return nil }
        let handle = parts[0].replacingOccurrences(of: "@", with: "")
        let reserved: Set<String> = ["home", "explore", "notifications", "messages", "search", "settings", "compose", "i", "intent", "share", "hashtag", "login", "signup", "tos", "privacy"]
        guard !reserved.contains(handle.lowercased()),
              handle.count >= 1 && handle.count <= 20,
              handle.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            return nil
        }
        return handle
    }

    public nonisolated static func twitterSyndicationToken(for id: String) -> String {
        guard let num = Double(id) else { return "0" }
        let raw = (num / 1e15) * Double.pi
        // Matches X's syndication base-36 token derivation: ((id / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, '')
        let intPart = UInt64(raw)
        var frac = raw - Double(intPart)
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var str = intPart == 0 ? "0" : String(intPart, radix: 36)
        for _ in 0..<10 {
            frac *= 36
            let digit = Int(frac)
            if digit >= 0 && digit < 36 {
                str.append(alphabet[digit])
                frac -= Double(digit)
            }
        }
        return str.filter { $0 != "0" && $0 != "." }
    }

    public nonisolated static func extractYouTubeVideoID(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let cleanHost = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        if cleanHost == "youtu.be" {
            let id = url.pathComponents.first(where: { $0 != "/" }) ?? ""
            return id.count >= 6 ? id : nil
        }
        guard cleanHost == "youtube.com" || cleanHost == "m.youtube.com" || cleanHost == "music.youtube.com" else {
            return nil
        }
        if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value,
           v.count >= 6 {
            return v
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 2 && ["shorts", "embed", "live", "v"].contains(parts[0].lowercased()) {
            return parts[1].count >= 6 ? parts[1] : nil
        }
        return nil
    }

    public nonisolated static func extractBlueskyPost(from url: URL) -> (actor: String, rkey: String)? {
        guard let host = url.host?.lowercased(), host == "bsky.app" || host.hasSuffix(".bsky.app") else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        // /profile/<actor>/post/<rkey>
        guard parts.count >= 4, parts[0] == "profile", parts[2] == "post" else { return nil }
        return (parts[1], parts[3])
    }

    public nonisolated static func extractRedditPostID(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let cleanHost = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        if cleanHost == "redd.it" {
            let id = url.pathComponents.first(where: { $0 != "/" }) ?? ""
            return id.count >= 4 ? id : nil
        }
        guard cleanHost.contains("reddit.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let idx = parts.firstIndex(of: "comments"), idx + 1 < parts.count {
            let candidate = parts[idx + 1]
            if candidate.count >= 4 && candidate.allSatisfy({ $0.isLetter || $0.isNumber }) {
                return candidate
            }
        }
        return nil
    }

    public nonisolated static func extractGitHubRepo(from url: URL) -> (owner: String, repo: String)? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2 else { return nil }
        let reserved: Set<String> = ["features", "pricing", "enterprise", "explore", "topics", "collections", "events", "sponsors", "settings", "notifications", "marketplace", "login", "signup", "about", "orgs", "users"]
        guard !reserved.contains(parts[0].lowercased()) else { return nil }
        let repo = parts[1].replacingOccurrences(of: ".git", with: "")
        return (parts[0], repo)
    }

    public nonisolated static func extractMastodonStatus(from url: URL) -> (host: String, statusID: String)? {
        guard let host = url.host?.lowercased(), !host.contains("tiktok.com"), !host.contains("youtube.com"), !host.contains("threads.net"), !host.contains("medium.com") else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        // /@username/1234567890
        guard parts.count == 2, parts[0].hasPrefix("@"), parts[1].count >= 12, parts[1].allSatisfy(\.isNumber) else {
            return nil
        }
        return (host, parts[1])
    }

    public nonisolated static func extractWikipediaPage(from url: URL) -> (lang: String, title: String)? {
        guard let host = url.host?.lowercased(), host.hasSuffix(".wikipedia.org") else { return nil }
        let lang = host.replacingOccurrences(of: ".m.wikipedia.org", with: "")
            .replacingOccurrences(of: ".wikipedia.org", with: "")
        guard !lang.isEmpty, lang.count <= 8 else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, parts[0] == "wiki" else { return nil }
        return (lang, parts.dropFirst().joined(separator: "/"))
    }

    public nonisolated static func knownOEmbedEndpoint(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        if host.contains("vimeo.com") { return "https://vimeo.com/api/oembed.json" }
        if host.contains("tiktok.com") { return "https://www.tiktok.com/oembed" }
        if host.contains("open.spotify.com") { return "https://open.spotify.com/oembed" }
        if host.contains("soundcloud.com") { return "https://soundcloud.com/oembed" }
        if host.contains("flickr.com") || host == "flic.kr" { return "https://www.flickr.com/services/oembed/?format=json" }
        if host.contains("loom.com") { return "https://www.loom.com/v1/oembed" }
        return nil
    }

    // MARK: - Pure Static JSON Parsers (Unit-Testable)

    public struct ParsedProviderResult: Sendable {
        public var meta: PinLinkMetadata
        public var heroImageURL: String?
        public var avatarURL: String?
    }

    public nonisolated static func parseVxTwitterJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rawText = (json["text"] as? String) ?? ""
        let userName = (json["user_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let screenName = (json["user_screen_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let avatarURL = (json["user_profile_image_url"] as? String).map {
            $0.replacingOccurrences(of: "_normal.", with: "_bigger.")
        }
        let likes = json["likes"] as? Int ?? 0
        let retweets = json["retweets"] as? Int ?? 0
        let replies = json["replies"] as? Int ?? 0
        let dateEpoch = json["date_epoch"] as? Double
        let published = dateEpoch.map { Date(timeIntervalSince1970: $0) }

        let mediaExtended = (json["media_extended"] as? [[String: Any]]) ?? []
        let hasMedia = !mediaExtended.isEmpty
        let firstMedia = mediaExtended.first
        let mediaType = (firstMedia?["type"] as? String)?.lowercased() ?? ""
        let isVideo = mediaType == "video" || mediaType == "gif"
        let heroURL = (firstMedia?["thumbnail_url"] as? String)
            ?? (isVideo ? nil : (firstMedia?["url"] as? String))
            ?? (json["mediaURLs"] as? [String])?.first
        let sizeDict = firstMedia?["size"] as? [String: Any]
        let mw = sizeDict?["width"] as? Double
        let mh = sizeDict?["height"] as? Double
        let aspect: Double? = (mw != nil && mh != nil && mh! > 0) ? (mw! / mh!) : nil
        let durationMs = firstMedia?["duration_millis"] as? Int
        let durationSec = durationMs.map { max(1, $0 / 1000) }

        // Article title / cover if X Article!
        var articleTitle: String?
        var articleHero: String?
        if let article = json["article"] as? [String: Any] {
            articleTitle = (article["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            articleHero = ((article["cover_media"] as? [String: Any])?["media_info"] as? [String: Any])?["original_img_url"] as? String
        }

        // Quote tweet
        var qrtAuthor: String?
        var qrtText: String?
        if let qrt = json["qrt"] as? [String: Any] {
            let qName = (qrt["user_name"] as? String) ?? ""
            let qHandle = (qrt["user_screen_name"] as? String) ?? ""
            qrtAuthor = !qName.isEmpty && !qHandle.isEmpty ? "\(qName) (@\(qHandle))" : (!qHandle.isEmpty ? "@\(qHandle)" : qName)
            let qt = (qrt["text"] as? String) ?? ""
            qrtText = cleanTweetText(qt, stripTrailingTCo: true)
        }

        let cleanBody = cleanTweetText(rawText, stripTrailingTCo: hasMedia || qrtText != nil)
        guard !cleanBody.isEmpty || articleTitle != nil || heroURL != nil || articleHero != nil else { return nil }

        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "x.com",
            title: articleTitle,
            summary: cleanBody.isEmpty ? nil : String(cleanBody.prefix(600)),
            cardType: articleTitle != nil ? .article : .post,
            siteName: "X",
            authorName: userName,
            authorHandle: screenName,
            previewAspectRatio: aspect,
            mediaCount: mediaExtended.isEmpty ? nil : mediaExtended.count,
            isVideo: isVideo ? true : nil,
            videoDurationSeconds: durationSec,
            publishedAt: published,
            quotedAuthor: qrtAuthor?.isEmpty == false ? qrtAuthor : nil,
            quotedText: qrtText?.isEmpty == false ? String(qrtText!.prefix(260)) : nil,
            metricsLabel: formatEngagement(likes: likes, reposts: retweets, replies: replies),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: articleHero ?? heroURL, avatarURL: avatarURL)
    }

    public nonisolated static func parseFxTwitterJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tweet = json["tweet"] as? [String: Any] else { return nil }
        let rawText = (tweet["text"] as? String) ?? ""
        let author = tweet["author"] as? [String: Any]
        let authorName = (author?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let screenName = (author?["screen_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let avatarURL = (author?["avatar_url"] as? String)?.replacingOccurrences(of: "_normal.", with: "_bigger.")
        let verified = (author?["verification"] as? [String: Any])?["verified"] as? Bool
        let likes = tweet["likes"] as? Int ?? 0
        let retweets = tweet["retweets"] as? Int ?? 0
        let replies = tweet["replies"] as? Int ?? 0
        let published = (tweet["created_timestamp"] as? Double).map { Date(timeIntervalSince1970: $0) }

        var heroURL: String?
        var aspect: Double?
        var mediaCount = 0
        var isVideo = false
        var durationSec: Int?

        if let media = tweet["media"] as? [String: Any] {
            let photos = (media["photos"] as? [[String: Any]]) ?? []
            let videos = (media["videos"] as? [[String: Any]]) ?? []
            mediaCount = photos.count + videos.count
            if let firstPhoto = photos.first {
                heroURL = firstPhoto["url"] as? String
                if let w = firstPhoto["width"] as? Double, let h = firstPhoto["height"] as? Double, h > 0 {
                    aspect = w / h
                }
            } else if let firstVideo = videos.first {
                isVideo = true
                heroURL = firstVideo["thumbnail_url"] as? String
                if let w = firstVideo["width"] as? Double, let h = firstVideo["height"] as? Double, h > 0 {
                    aspect = w / h
                }
                if let dur = firstVideo["duration"] as? Double, dur > 0 {
                    durationSec = Int(dur.rounded())
                }
            }
        }

        // X Article support
        var articleTitle: String?
        if let article = tweet["article"] as? [String: Any] {
            articleTitle = (article["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if heroURL == nil {
                heroURL = ((article["cover_media"] as? [String: Any])?["media_info"] as? [String: Any])?["original_img_url"] as? String
            }
        }

        // Quote tweet
        var qrtAuthor: String?
        var qrtText: String?
        if let quote = tweet["quote"] as? [String: Any] {
            let qa = quote["author"] as? [String: Any]
            let qName = (qa?["name"] as? String) ?? ""
            let qHandle = (qa?["screen_name"] as? String) ?? ""
            qrtAuthor = !qName.isEmpty && !qHandle.isEmpty ? "\(qName) (@\(qHandle))" : (!qHandle.isEmpty ? "@\(qHandle)" : qName)
            qrtText = cleanTweetText((quote["text"] as? String) ?? "", stripTrailingTCo: true)
        }

        let cleanBody = cleanTweetText(rawText, stripTrailingTCo: mediaCount > 0 || qrtText != nil)
        guard !cleanBody.isEmpty || articleTitle != nil || heroURL != nil else { return nil }

        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "x.com",
            title: articleTitle,
            summary: cleanBody.isEmpty ? nil : String(cleanBody.prefix(600)),
            cardType: articleTitle != nil ? .article : .post,
            siteName: "X",
            authorName: authorName,
            authorHandle: screenName,
            authorVerified: verified,
            previewAspectRatio: aspect,
            mediaCount: mediaCount > 0 ? mediaCount : nil,
            isVideo: isVideo ? true : nil,
            videoDurationSeconds: durationSec,
            publishedAt: published,
            quotedAuthor: qrtAuthor?.isEmpty == false ? qrtAuthor : nil,
            quotedText: qrtText?.isEmpty == false ? String(qrtText!.prefix(260)) : nil,
            metricsLabel: formatEngagement(likes: likes, reposts: retweets, replies: replies),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: heroURL, avatarURL: avatarURL)
    }

    public nonisolated static func parseSyndicationJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawText = json["text"] as? String else { return nil }
        let user = json["user"] as? [String: Any]
        let authorName = user?["name"] as? String
        let screenName = user?["screen_name"] as? String
        let avatarURL = (user?["profile_image_url_https"] as? String)?.replacingOccurrences(of: "_normal.", with: "_bigger.")
        let verified = (user?["is_blue_verified"] as? Bool) ?? (user?["verified"] as? Bool)
        let likes = json["favorite_count"] as? Int ?? 0
        let replies = json["conversation_count"] as? Int ?? 0
        let published = (json["created_at"] as? String).flatMap(parseISO8601Date)

        var heroURL: String?
        var aspect: Double?
        var isVideo = false
        var mediaCount = 0
        if let mediaDetails = json["mediaDetails"] as? [[String: Any]] {
            mediaCount = mediaDetails.count
            if let first = mediaDetails.first {
                isVideo = (first["type"] as? String) == "video" || (first["type"] as? String) == "animated_gif"
                heroURL = first["media_url_https"] as? String
                if let info = first["original_info"] as? [String: Any],
                   let w = info["width"] as? Double, let h = info["height"] as? Double, h > 0 {
                    aspect = w / h
                }
            }
        } else if let photos = json["photos"] as? [[String: Any]] {
            mediaCount = photos.count
            heroURL = photos.first?["url"] as? String
        }

        var qrtAuthor: String?
        var qrtText: String?
        if let qt = json["quoted_tweet"] as? [String: Any] {
            let qu = qt["user"] as? [String: Any]
            let qn = (qu?["name"] as? String) ?? ""
            let qh = (qu?["screen_name"] as? String) ?? ""
            qrtAuthor = !qn.isEmpty && !qh.isEmpty ? "\(qn) (@\(qh))" : qh
            qrtText = cleanTweetText((qt["text"] as? String) ?? "", stripTrailingTCo: true)
        }

        let cleanBody = cleanTweetText(rawText, stripTrailingTCo: mediaCount > 0 || qrtText != nil)
        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "x.com",
            summary: cleanBody.isEmpty ? nil : String(cleanBody.prefix(600)),
            cardType: .post,
            siteName: "X",
            authorName: authorName,
            authorHandle: screenName,
            authorVerified: verified,
            previewAspectRatio: aspect,
            mediaCount: mediaCount > 0 ? mediaCount : nil,
            isVideo: isVideo ? true : nil,
            publishedAt: published,
            quotedAuthor: qrtAuthor?.isEmpty == false ? qrtAuthor : nil,
            quotedText: qrtText?.isEmpty == false ? String(qrtText!.prefix(260)) : nil,
            metricsLabel: formatEngagement(likes: likes, reposts: 0, replies: replies),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: heroURL, avatarURL: avatarURL)
    }

    public nonisolated static func parseTwitterOEmbedJSON(data: Data, originalURLString: String) -> PinLinkMetadata? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let html = json["html"] as? String else { return nil }
        let authorName = (json["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var handle: String?
        if let authorURL = json["author_url"] as? String,
           let u = URL(string: authorURL),
           let last = u.pathComponents.last(where: { $0 != "/" }) {
            handle = last
        }
        // Extract inner <p>...</p> text from the Twitter blockquote HTML
        let paragraph: String = {
            if let regex = try? NSRegularExpression(pattern: #"<p[^>]*>([\s\S]*?)</p>"#, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
               let r = Range(match.range(at: 1), in: html) {
                let withNewlines = String(html[r]).replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
                    .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
                    .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
                return cleanTweetText(stripHTMLTags(withNewlines), stripTrailingTCo: true)
            }
            return cleanTweetText(stripHTMLTags(html), stripTrailingTCo: true)
        }()
        guard !paragraph.isEmpty || authorName != nil else { return nil }
        return PinLinkMetadata(
            urlString: originalURLString,
            domain: "x.com",
            summary: paragraph.isEmpty ? nil : String(paragraph.prefix(500)),
            cardType: .post,
            siteName: "X",
            authorName: authorName,
            authorHandle: handle,
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
    }

    public nonisolated static func parseBlueskyThreadJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let thread = json["thread"] as? [String: Any],
              let post = thread["post"] as? [String: Any] else { return nil }
        let author = post["author"] as? [String: Any]
        let displayName = (author?["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = author?["handle"] as? String
        let avatarURL = author?["avatar"] as? String
        let record = post["record"] as? [String: Any]
        let body = (record?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let likes = post["likeCount"] as? Int ?? 0
        let reposts = post["repostCount"] as? Int ?? 0
        let replies = post["replyCount"] as? Int ?? 0
        let published = (record?["createdAt"] as? String).flatMap(parseISO8601Date)

        var heroURL: String?
        var aspect: Double?
        var mediaCount = 0
        var isVideo = false
        var qrtAuthor: String?
        var qrtText: String?

        if let embed = post["embed"] as? [String: Any] {
            if let images = embed["images"] as? [[String: Any]], let first = images.first {
                mediaCount = images.count
                heroURL = (first["fullsize"] as? String) ?? (first["thumb"] as? String)
                if let ar = first["aspectRatio"] as? [String: Any],
                   let w = ar["width"] as? Double, let h = ar["height"] as? Double, h > 0 {
                    aspect = w / h
                }
            } else if let ext = embed["external"] as? [String: Any] {
                heroURL = ext["thumb"] as? String
            } else if let thumb = embed["thumbnail"] as? String {
                heroURL = thumb
                isVideo = (embed["$type"] as? String)?.contains("video") == true
            }
            if let quoted = embed["record"] as? [String: Any] {
                let inner = (quoted["record"] as? [String: Any]) ?? quoted
                let qa = inner["author"] as? [String: Any]
                if let qh = qa?["handle"] as? String {
                    let qn = qa?["displayName"] as? String
                    qrtAuthor = (qn?.isEmpty == false) ? "\(qn!) (@\(qh))" : "@\(qh)"
                }
                qrtText = (inner["value"] as? [String: Any])?["text"] as? String
            }
        }

        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "bsky.app",
            summary: body.isEmpty ? nil : String(body.prefix(500)),
            cardType: .post,
            siteName: "Bluesky",
            authorName: displayName?.isEmpty == false ? displayName : handle,
            authorHandle: handle,
            previewAspectRatio: aspect,
            mediaCount: mediaCount > 0 ? mediaCount : nil,
            isVideo: isVideo ? true : nil,
            publishedAt: published,
            quotedAuthor: qrtAuthor,
            quotedText: qrtText.map { String($0.prefix(240)) },
            metricsLabel: formatEngagement(likes: likes, reposts: reposts, replies: replies),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: heroURL, avatarURL: avatarURL)
    }

    public nonisolated static func parseRedditJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let listing = arr.first?["data"] as? [String: Any],
              let children = listing["children"] as? [[String: Any]],
              let postData = children.first?["data"] as? [String: Any] else { return nil }
        let title = (postData["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selftext = (postData["selftext"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subreddit = postData["subreddit_name_prefixed"] as? String
        let author = postData["author"] as? String
        let score = postData["score"] as? Int ?? 0
        let comments = postData["num_comments"] as? Int ?? 0
        let isVideo = (postData["is_video"] as? Bool) == true
        let createdUTC = postData["created_utc"] as? Double

        var heroURL: String?
        var aspect: Double?
        var mediaCount: Int?

        if let galleryData = postData["gallery_data"] as? [String: Any],
           let items = galleryData["items"] as? [[String: Any]], !items.isEmpty {
            mediaCount = items.count
        }
        if let preview = postData["preview"] as? [String: Any],
           let images = preview["images"] as? [[String: Any]],
           let first = images.first,
           let source = first["source"] as? [String: Any],
           let srcURL = source["url"] as? String {
            heroURL = decodeHTMLEntities(srcURL)
            if let w = source["width"] as? Double, let h = source["height"] as? Double, h > 0 {
                aspect = w / h
            }
        } else if let direct = postData["url_overridden_by_dest"] as? String,
                  let u = URL(string: direct), isDirectImageURL(u) {
            heroURL = direct
        } else if let thumb = postData["thumbnail"] as? String, thumb.hasPrefix("http") {
            heroURL = thumb
        }

        var metrics: [String] = []
        if score > 0 { metrics.append("\(PinLinkMetadata.formatCompactCount(score)) ↑") }
        if comments > 0 { metrics.append("\(PinLinkMetadata.formatCompactCount(comments)) comments") }

        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "reddit.com",
            title: title.map { String($0.prefix(200)) },
            summary: (selftext?.isEmpty == false) ? String(selftext!.prefix(340)) : nil,
            cardType: .discussion,
            siteName: subreddit ?? "Reddit",
            authorName: author.map { "u/\($0)" },
            authorHandle: subreddit,
            previewAspectRatio: aspect,
            mediaCount: mediaCount,
            isVideo: isVideo ? true : nil,
            publishedAt: createdUTC.map { Date(timeIntervalSince1970: $0) },
            metricsLabel: metrics.isEmpty ? nil : metrics.joined(separator: " · "),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: heroURL, avatarURL: nil)
    }

    public nonisolated static func parseGitHubRepoJSON(data: Data, originalURLString: String) -> ParsedProviderResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fullName = json["full_name"] as? String else { return nil }
        let description = (json["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stars = json["stargazers_count"] as? Int ?? 0
        let forks = json["forks_count"] as? Int ?? 0
        let lang = json["language"] as? String
        let owner = json["owner"] as? [String: Any]
        let avatarURL = owner?["avatar_url"] as? String
        let pushedAt = (json["pushed_at"] as? String).flatMap(parseISO8601Date)

        var metrics: [String] = []
        if stars > 0 { metrics.append("\(PinLinkMetadata.formatCompactCount(stars)) ★") }
        if forks > 0 { metrics.append("\(PinLinkMetadata.formatCompactCount(forks)) forks") }
        if let lang, !lang.isEmpty { metrics.append(lang) }

        let meta = PinLinkMetadata(
            urlString: originalURLString,
            domain: "github.com",
            title: fullName,
            summary: description?.isEmpty == false ? String(description!.prefix(320)) : nil,
            cardType: .repo,
            siteName: "GitHub",
            authorName: owner?["login"] as? String,
            authorHandle: fullName,
            publishedAt: pushedAt,
            metricsLabel: metrics.isEmpty ? nil : metrics.joined(separator: " · "),
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        return ParsedProviderResult(meta: meta, heroImageURL: nil, avatarURL: avatarURL)
    }

    // MARK: - Universal HTML Metadata Parser (Unit-Testable)

    public struct ParsedHTMLMetadata: Sendable {
        public var title: String?
        public var summary: String?
        public var imageURL: String?
        public var siteName: String?
        public var authorName: String?
        public var ogType: String?
        public var faviconURL: String?
        public var oEmbedURL: String?
        public var publishedAt: Date?

        public var richnessScore: Int {
            var s = 0
            if title != nil { s += 2 }
            if summary != nil { s += 2 }
            if imageURL != nil { s += 3 }
            if siteName != nil { s += 1 }
            if authorName != nil { s += 1 }
            if oEmbedURL != nil { s += 2 }
            return s
        }
    }

    public nonisolated static func parseHTMLMetadata(_ html: String, baseURL: URL) -> ParsedHTMLMetadata {
        let metaDict = extractAllMetaTags(from: html)
        let ldJSON = extractJSONLD(from: html)

        func firstNonEmpty(_ candidates: [String?]) -> String? {
            for c in candidates {
                guard let raw = c else { continue }
                let clean = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
            return nil
        }

        let title = firstNonEmpty([
            metaDict["og:title"],
            metaDict["twitter:title"],
            metaDict["citation_title"],
            metaDict["dc.title"],
            ldJSON.title,
            extractHTMLTag(in: html, tag: "title")
        ])

        let summary = firstNonEmpty([
            metaDict["og:description"],
            metaDict["twitter:description"],
            metaDict["description"],
            metaDict["citation_abstract"],
            metaDict["dc.description"],
            ldJSON.description
        ])

        let rawImage = firstNonEmpty([
            metaDict["og:image:secure_url"],
            metaDict["og:image"],
            metaDict["og:image:url"],
            metaDict["twitter:image:src"],
            metaDict["twitter:image"],
            extractLinkHref(in: html, relContains: "image_src"),
            ldJSON.imageURL
        ])

        let siteName = firstNonEmpty([
            metaDict["og:site_name"],
            metaDict["application-name"],
            metaDict["twitter:site"].map { $0.replacingOccurrences(of: "@", with: "") }
        ])

        let authorName = firstNonEmpty([
            metaDict["author"],
            metaDict["article:author"],
            metaDict["citation_author"],
            metaDict["twitter:creator"],
            ldJSON.authorName
        ])

        let publishedAt: Date? = [
            metaDict["article:published_time"],
            metaDict["og:updated_time"],
            metaDict["date"],
            ldJSON.publishedDate
        ].compactMap { $0 }.compactMap(parseISO8601Date).first

        let oEmbedRaw = extractOEmbedURL(from: html)
        let faviconRaw = extractLinkHref(in: html, relContains: "apple-touch-icon")
            ?? extractLinkHref(in: html, relContains: "icon")

        return ParsedHTMLMetadata(
            title: title,
            summary: summary,
            imageURL: rawImage.flatMap { resolveURL($0, relativeTo: baseURL)?.absoluteString },
            siteName: siteName,
            authorName: authorName,
            ogType: metaDict["og:type"],
            faviconURL: faviconRaw.flatMap { resolveURL($0, relativeTo: baseURL)?.absoluteString },
            oEmbedURL: oEmbedRaw.flatMap { resolveURL($0, relativeTo: baseURL)?.absoluteString },
            publishedAt: publishedAt
        )
    }

    private nonisolated static func extractAllMetaTags(from html: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let tagRegex = try? NSRegularExpression(pattern: #"<meta\s+([^>]+?)\s*/?>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let attrRegex = try? NSRegularExpression(pattern: #"([a-zA-Z_:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#, options: []) else {
            return result
        }
        let nsHTML = html as NSString
        let matches = tagRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let attrsStr = nsHTML.substring(with: match.range(at: 1))
            let nsAttrs = attrsStr as NSString
            let attrMatches = attrRegex.matches(in: attrsStr, range: NSRange(location: 0, length: nsAttrs.length))
            var key: String?
            var content: String?
            for am in attrMatches {
                let name = nsAttrs.substring(with: am.range(at: 1)).lowercased()
                let value: String = {
                    for g in 2...4 where am.range(at: g).location != NSNotFound {
                        return nsAttrs.substring(with: am.range(at: g))
                    }
                    return ""
                }()
                if name == "property" || name == "name" || name == "itemprop" {
                    if key == nil { key = value.lowercased() }
                } else if name == "content" {
                    content = value
                }
            }
            if let k = key, let v = content, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if result[k] == nil {
                    result[k] = v
                }
            }
        }
        return result
    }

    private nonisolated static func extractJSONLD(from html: String) -> (title: String?, description: String?, imageURL: String?, authorName: String?, publishedDate: String?) {
        guard let regex = try? NSRegularExpression(
            pattern: #"<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#,
            options: [.caseInsensitive]
        ) else {
            return (nil, nil, nil, nil, nil)
        }
        var bestTitle: String?
        var bestDesc: String?
        var bestImg: String?
        var bestAuthor: String?
        var bestPub: String?

        let nsHTML = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)).prefix(6) {
            let raw = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
            var dicts: [[String: Any]] = []
            if let d = obj as? [String: Any] {
                dicts.append(d)
                if let graph = d["@graph"] as? [[String: Any]] { dicts.append(contentsOf: graph) }
            } else if let arr = obj as? [[String: Any]] {
                dicts.append(contentsOf: arr)
            }
            for dict in dicts {
                if bestTitle == nil {
                    bestTitle = (dict["headline"] as? String) ?? (dict["name"] as? String)
                }
                if bestDesc == nil {
                    bestDesc = dict["description"] as? String
                }
                if bestImg == nil {
                    if let s = dict["image"] as? String { bestImg = s }
                    else if let d = dict["image"] as? [String: Any] { bestImg = d["url"] as? String }
                    else if let a = dict["image"] as? [String] { bestImg = a.first }
                    else if let a = dict["image"] as? [[String: Any]] { bestImg = a.first?["url"] as? String }
                }
                if bestAuthor == nil {
                    if let s = dict["author"] as? String { bestAuthor = s }
                    else if let d = dict["author"] as? [String: Any] { bestAuthor = d["name"] as? String }
                    else if let a = dict["author"] as? [[String: Any]] { bestAuthor = a.first?["name"] as? String }
                }
                if bestPub == nil {
                    bestPub = dict["datePublished"] as? String
                }
            }
        }
        return (bestTitle, bestDesc, bestImg, bestAuthor, bestPub)
    }

    private nonisolated static func extractLinkHref(in html: String, relContains: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<link\s+([^>]+?)\s*/?>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let nsHTML = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
            let attrs = nsHTML.substring(with: match.range(at: 1))
            let lower = attrs.lowercased()
            guard lower.contains(relContains.lowercased()), lower.contains("href=") else { continue }
            if let hrefRegex = try? NSRegularExpression(pattern: #"href\s*=\s*(?:"([^"]+)"|'([^']+)')"#, options: [.caseInsensitive]),
               let hm = hrefRegex.firstMatch(in: attrs, range: NSRange(attrs.startIndex..<attrs.endIndex, in: attrs)) {
                let nsAttrs = attrs as NSString
                for g in 1...2 where hm.range(at: g).location != NSNotFound {
                    let href = nsAttrs.substring(with: hm.range(at: g))
                    if !href.hasPrefix("data:") {
                        return decodeHTMLEntities(href)
                    }
                }
            }
        }
        return nil
    }

    private nonisolated static func extractOEmbedURL(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<link\s+([^>]+?)\s*/?>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let nsHTML = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
            let attrs = nsHTML.substring(with: match.range(at: 1))
            let lower = attrs.lowercased()
            guard lower.contains("application/json+oembed") || lower.contains("text/json+oembed") else { continue }
            if let hrefRegex = try? NSRegularExpression(pattern: #"href\s*=\s*(?:"([^"]+)"|'([^']+)')"#, options: [.caseInsensitive]),
               let hm = hrefRegex.firstMatch(in: attrs, range: NSRange(attrs.startIndex..<attrs.endIndex, in: attrs)) {
                let nsAttrs = attrs as NSString
                for g in 1...2 where hm.range(at: g).location != NSNotFound {
                    return decodeHTMLEntities(nsAttrs.substring(with: hm.range(at: g)))
                }
            }
        }
        return nil
    }

    private nonisolated static func extractHTMLTag(in html: String, tag: String) -> String? {
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
              let r = Range(match.range(at: 1), in: html) else {
            return nil
        }
        return stripHTMLTags(String(html[r]))
    }

    // MARK: - Text, Entity & Date Helpers

    public nonisolated static func cleanTweetText(_ raw: String, stripTrailingTCo: Bool) -> String {
        var text = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if stripTrailingTCo {
            while let range = text.range(of: #"\s*https?://t\.co/[A-Za-z0-9]+$"#, options: .regularExpression) {
                text.removeSubrange(range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }

    public nonisolated static func stripHTMLTags(_ s: String) -> String {
        let noTags = s.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return decodeHTMLEntities(noTags)
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public nonisolated static func decodeHTMLEntities(_ s: String) -> String {
        var out = s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&rsquo;", with: "’")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&middot;", with: "·")
            .replacingOccurrences(of: "&bull;", with: "•")

        // Decode hex numeric entities: &#x2019;
        if let hexRegex = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#) {
            let matches = hexRegex.matches(in: out, range: NSRange(out.startIndex..<out.endIndex, in: out)).reversed()
            for m in matches {
                if let fullR = Range(m.range, in: out),
                   let codeR = Range(m.range(at: 1), in: out),
                   let val = UInt32(out[codeR], radix: 16),
                   let scalar = UnicodeScalar(val) {
                    out.replaceSubrange(fullR, with: String(Character(scalar)))
                }
            }
        }
        // Decode decimal numeric entities: &#8217;
        if let decRegex = try? NSRegularExpression(pattern: #"&#([0-9]+);"#) {
            let matches = decRegex.matches(in: out, range: NSRange(out.startIndex..<out.endIndex, in: out)).reversed()
            for m in matches {
                if let fullR = Range(m.range, in: out),
                   let codeR = Range(m.range(at: 1), in: out),
                   let val = UInt32(out[codeR]),
                   let scalar = UnicodeScalar(val) {
                    out.replaceSubrange(fullR, with: String(Character(scalar)))
                }
            }
        }
        return out
    }

    private nonisolated static func resolveURL(_ raw: String, relativeTo base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("data:") else { return nil }
        if trimmed.hasPrefix("//"), let scheme = base.scheme {
            return URL(string: "\(scheme):\(trimmed)")
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    private nonisolated static func isJunkPreviewImageURL(_ urlStr: String) -> Bool {
        let lower = urlStr.lowercased()
        if lower.hasSuffix(".svg") { return true }
        if lower.contains("abs.twimg.com/rweb/ssr/default") { return true }
        if lower.contains("1x1") || lower.contains("spacer.gif") || lower.contains("pixel.") { return true }
        return false
    }

    private nonisolated static func formatEngagement(likes: Int, reposts: Int, replies: Int) -> String? {
        var parts: [String] = []
        if likes > 0 { parts.append("\(PinLinkMetadata.formatCompactCount(likes)) likes") }
        if reposts > 0 { parts.append("\(PinLinkMetadata.formatCompactCount(reposts)) reposts") }
        if replies > 0 && parts.count < 2 { parts.append("\(PinLinkMetadata.formatCompactCount(replies)) replies") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private nonisolated static func parseISO8601Date(_ raw: String) -> Date? {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: raw) { return d }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        return df.date(from: raw)
    }
}
