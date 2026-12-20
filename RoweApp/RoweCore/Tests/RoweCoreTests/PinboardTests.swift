import Foundation
import Testing
@testable import RoweCore

@Suite("Rowe Pinboard Core Tests")
struct PinboardTests {

    @Test("PinMetadata Codable round-trip & effectiveTags deduplication")
    func pinMetadataCodableAndTags() throws {
        let attachment = PinMediaAttachment(
            id: "att-1",
            imageBase64: "iVBORw0KGgo=",
            width: 1200,
            height: 800,
            dominantHex: "#334455"
        )
        let link = PinLinkMetadata(
            urlString: "https://developer.apple.com/documentation/swiftui",
            title: "SwiftUI Documentation",
            summary: "Declare the user interface."
        )
        let meta = PinMetadata(
            kind: .media,
            text: "Reference architecture layout",
            attachments: [attachment],
            link: link,
            autoTags: ["Design", "SwiftUI", "dismissed-tag"],
            manualTags: ["#swiftui", "Pinned Layout"],
            dismissedAutoTags: ["dismissed-tag"],
            extractedOCRText: "Masonry Grid Spec 2026",
            isTaggingInFlight: true
        )

        #expect(abs(attachment.aspectRatio - 1.5) < 0.001)
        #expect(meta.effectiveTags == ["swiftui", "pinned-layout", "design"])

        let encoded = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(PinMetadata.self, from: encoded)
        #expect(decoded.kind == .media)
        #expect(decoded.attachments.count == 1)
        #expect(decoded.attachments[0].width == 1200)
        #expect(decoded.extractedOCRText == "Masonry Grid Spec 2026")
        #expect(decoded.isTaggingInFlight == false) // ephemeral flag resets on decode
        #expect(decoded.effectiveTags == ["swiftui", "pinned-layout", "design"])
    }

    @Test("SyncDocumentPayloadEnvelope preserves PinMetadata and excludes pins from visibleDocuments")
    @MainActor
    func syncEnvelopeAndStoreVisibility() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-pin-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let initialVisibleCount = store.visibleDocuments.count

        let pinDoc = store.createPin(
            text: "Check out https://swift.org for Swift 6 concurrency notes",
            manualTags: ["Swift"]
        )

        #expect(pinDoc.isPinboardItem == true)
        #expect(pinDoc.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix))
        #expect(store.visibleDocuments.count == initialVisibleCount)
        #expect(store.allPins().contains(where: { $0.id == pinDoc.id }))

        // Envelope round-trip
        let env = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [],
            style: nil,
            isClassDocument: nil,
            lastClassPageDateKey: nil,
            classCardStyle: nil,
            isPinboardItem: true,
            pinMetadata: pinDoc.pinMetadata
        )
        let data = try JSONEncoder().encode(env)
        let jsonStr = String(data: data, encoding: .utf8)
        let decoded = store.decodeSyncPayload(from: jsonStr, decoder: JSONDecoder())
        #expect(decoded?.isPinboardItem == true)
        #expect(decoded?.pinMetadata?.link?.domain == "swift.org")
    }

    @Test("SearchIndexActor indexes Pinboard OCR text and #tags with currentView priority")
    func searchIndexPinOCRAndTags() async {
        let index = SearchIndexActor()
        let pinMeta = PinMetadata(
            kind: .media,
            text: "Whiteboard snapshot from seminar",
            autoTags: ["architecture"],
            manualTags: ["research"],
            extractedOCRText: "KV-Cache Dual Process Attention"
        )
        let pinDoc = RoweDocument(
            id: "pin-test-ocr-1",
            spaceId: "space-1",
            title: pinMeta.displayTitle,
            blocks: [],
            isPinboardItem: true,
            pinMetadata: pinMeta
        )

        await index.rebuildFullIndex(
            documents: [pinDoc],
            folders: [],
            tags: [],
            connections: [],
            sharedDocuments: []
        )

        let ocrResp = await index.searchContextual(
            query: "Dual Process",
            context: .pinboard,
            maxDepth: .everything,
            autoDeepen: true
        )
        #expect(ocrResp.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-test-ocr-1" && $0.depthTier == .currentView }
            return false
        }))

        let tagResp = await index.searchContextual(
            query: "architecture",
            context: .allDocs,
            maxDepth: .everything,
            autoDeepen: true
        )
        #expect(tagResp.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-test-ocr-1" }
            return false
        }))
    }

    @Test("ExportServiceActor exports Pinboard as Markdown and HTML masonry gallery")
    func exportPinboardFormats() async {
        let exporter = ExportServiceActor()
        let pinMeta = PinMetadata(
            kind: .link,
            text: "Great typography reference",
            link: PinLinkMetadata(urlString: "https://example.com/type", title: "Type Systems"),
            manualTags: ["design"]
        )
        let pinDoc = RoweDocument(
            id: "pin-export-1",
            spaceId: "space-1",
            title: pinMeta.displayTitle,
            blocks: [],
            isPinboardItem: true,
            pinMetadata: pinMeta
        )

        let md = await exporter.exportPinboardMarkdown(pins: [pinDoc])
        #expect(md.contains("# Rowe Pinboard"))
        #expect(md.contains("https://example.com/type"))
        #expect(md.contains("#design"))

        let html = await exporter.exportPinboardHTML(pins: [pinDoc])
        #expect(html.contains("column-count"))
        #expect(html.contains("Type Systems"))
    }

    @Test("Rich PinLinkMetadata Codable round-trip, legacy decode, merge, and URL-only title detection")
    func richLinkMetadataLifecycle() throws {
        // Legacy payload without new fields decodes cleanly
        let legacyJSON = #"{"urlString":"https://x.com/jack/status/20","domain":"x.com","title":"Old"}"#
        let legacy = try JSONDecoder().decode(PinLinkMetadata.self, from: Data(legacyJSON.utf8))
        #expect(legacy.isLegacyOrIncomplete == true)
        #expect(legacy.isTwitterOrX == true)
        #expect(legacy.displaySiteName == "X")

        // Rich payload round-trips every field
        let rich = PinLinkMetadata(
            urlString: "https://x.com/jack/status/20",
            summary: "just setting up my twttr",
            cardType: .post,
            siteName: "X",
            authorName: "jack",
            authorHandle: "jack",
            authorVerified: true,
            previewAspectRatio: 1.5,
            mediaCount: 2,
            isVideo: false,
            quotedAuthor: "Rowe (@roweapp)",
            quotedText: "Rich previews are awesome",
            metricsLabel: "324K likes · 125K reposts",
            previewVersion: PinLinkMetadata.currentPreviewVersion,
            fetchedAt: Date()
        )
        #expect(rich.isLegacyOrIncomplete == false)
        #expect(rich.formattedHandle == "@jack")
        #expect(rich.preferredDisplayTitle.contains("jack (@jack)"))
        #expect(PinLinkMetadata.textIsOnlyURL("https://x.com/jack/status/20", urlString: "https://x.com/jack/status/20") == true)
        #expect(PinLinkMetadata.textIsOnlyURL("Love this post https://x.com/jack/status/20", urlString: "https://x.com/jack/status/20") == false)

        let data = try JSONEncoder().encode(rich)
        let decoded = try JSONDecoder().decode(PinLinkMetadata.self, from: data)
        #expect(decoded.cardType == .post)
        #expect(decoded.authorVerified == true)
        #expect(decoded.quotedAuthor == "Rowe (@roweapp)")
        #expect(decoded.metricsLabel == "324K likes · 125K reposts")

        // Merge never lets a bare legacy link wipe out a rich preview
        let merged = PinLinkMetadata.merged(local: rich, remote: legacy, preferRemote: true)
        #expect(merged.summary == "just setting up my twttr")
        #expect(merged.authorHandle == "jack")
        #expect(merged.previewVersion == PinLinkMetadata.currentPreviewVersion)

        // PinMetadata.displayTitle uses rich post title instead of raw URL
        let pin = PinMetadata(kind: .link, text: "https://x.com/jack/status/20", link: rich)
        #expect(pin.displayTitle.contains("just setting up my twttr"))
    }

    @Test("PinLinkPreviewFetcher URL extractors cover Twitter/X, YouTube, Bluesky, Reddit, GitHub, Mastodon, Wikipedia")
    func linkPreviewURLExtractors() {
        #expect(PinLinkPreviewFetcher.extractTwitterStatusID(from: URL(string: "https://x.com/paulg/status/1845678901234567890?s=20")!) == "1845678901234567890")
        #expect(PinLinkPreviewFetcher.extractTwitterStatusID(from: URL(string: "https://vxtwitter.com/jack/status/20")!) == "20")
        #expect(PinLinkPreviewFetcher.extractTwitterProfileHandle(from: URL(string: "https://x.com/karpathy")!) == "karpathy")
        #expect(PinLinkPreviewFetcher.extractTwitterProfileHandle(from: URL(string: "https://x.com/home")!) == nil)

        #expect(PinLinkPreviewFetcher.extractYouTubeVideoID(from: URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!) == "dQw4w9WgXcQ")
        #expect(PinLinkPreviewFetcher.extractYouTubeVideoID(from: URL(string: "https://youtu.be/dQw4w9WgXcQ")!) == "dQw4w9WgXcQ")
        #expect(PinLinkPreviewFetcher.extractYouTubeVideoID(from: URL(string: "https://www.youtube.com/shorts/abcDEF12345")!) == "abcDEF12345")

        let bsky = PinLinkPreviewFetcher.extractBlueskyPost(from: URL(string: "https://bsky.app/profile/bsky.app/post/3l6oveex3ii2l")!)
        #expect(bsky?.actor == "bsky.app" && bsky?.rkey == "3l6oveex3ii2l")

        #expect(PinLinkPreviewFetcher.extractRedditPostID(from: URL(string: "https://www.reddit.com/r/swift/comments/1ab2cd/hello/")!) == "1ab2cd")
        #expect(PinLinkPreviewFetcher.extractRedditPostID(from: URL(string: "https://redd.it/1ab2cd")!) == "1ab2cd")

        let gh = PinLinkPreviewFetcher.extractGitHubRepo(from: URL(string: "https://github.com/swiftlang/swift")!)
        #expect(gh?.owner == "swiftlang" && gh?.repo == "swift")

        let masto = PinLinkPreviewFetcher.extractMastodonStatus(from: URL(string: "https://mastodon.social/@Gargron/109302436954726988")!)
        #expect(masto?.host == "mastodon.social" && masto?.statusID == "109302436954726988")

        let wiki = PinLinkPreviewFetcher.extractWikipediaPage(from: URL(string: "https://en.wikipedia.org/wiki/Swift_(programming_language)")!)
        #expect(wiki?.lang == "en" && wiki?.title == "Swift_(programming_language)")
    }

    @Test("PinLinkPreviewFetcher parses VxTwitter, FxTwitter, X oEmbed, Bluesky, Reddit, GitHub, and reversed HTML meta + JSON-LD")
    func linkPreviewParsers() {
        let vxJSON = #"""
        {
            "text": "Shipping rich previews today https://t.co/xyz123",
            "user_name": "Rowe",
            "user_screen_name": "roweapp",
            "user_profile_image_url": "https://pbs.twimg.com/profile_images/1/pic_normal.jpg",
            "likes": 12400,
            "retweets": 1800,
            "replies": 240,
            "date_epoch": 1700000000,
            "media_extended": [{"type":"video","thumbnail_url":"https://pbs.twimg.com/thumb.jpg","duration_millis":42000,"size":{"width":1280,"height":720}}],
            "qrt": {"user_name":"Jack","user_screen_name":"jack","text":"just setting up my twttr"}
        }
        """#
        let vx = PinLinkPreviewFetcher.parseVxTwitterJSON(data: Data(vxJSON.utf8), originalURLString: "https://x.com/roweapp/status/123456")
        #expect(vx != nil)
        #expect(vx?.meta.cardType == .post)
        #expect(vx?.meta.summary == "Shipping rich previews today")
        #expect(vx?.meta.isVideo == true)
        #expect(vx?.meta.formattedDuration == "0:42")
        #expect(vx?.meta.quotedAuthor == "Jack (@jack)")
        #expect(vx?.meta.metricsLabel == "12K likes · 1.8K reposts")
        #expect(vx?.heroImageURL == "https://pbs.twimg.com/thumb.jpg")
        #expect(vx?.avatarURL?.contains("_bigger.") == true)

        let oembedJSON = #"{"author_name":"jack","author_url":"https://x.com/jack","html":"<blockquote class=\"twitter-tweet\"><p>Hello &amp; welcome &#8212; X!</p></blockquote>"}"#
        let oembed = PinLinkPreviewFetcher.parseTwitterOEmbedJSON(data: Data(oembedJSON.utf8), originalURLString: "https://x.com/jack/status/20")
        #expect(oembed?.summary == "Hello & welcome — X!")
        #expect(oembed?.authorHandle == "jack")

        let ghJSON = #"{"full_name":"swiftlang/swift","description":"The Swift Programming Language","stargazers_count":68200,"forks_count":10400,"language":"C++","owner":{"login":"swiftlang","avatar_url":"https://avatars.githubusercontent.com/u/1"}}"#
        let gh = PinLinkPreviewFetcher.parseGitHubRepoJSON(data: Data(ghJSON.utf8), originalURLString: "https://github.com/swiftlang/swift")
        #expect(gh?.meta.cardType == .repo)
        #expect(gh?.meta.metricsLabel == "68K ★ · 10K forks · C++")

        let html = #"""
        <html><head>
        <meta content="Reversed Meta Title &amp; &#x201C;Quotes&#x201D;" property="og:title" />
        <meta content="Great article description." name="description" />
        <meta content="/images/cover.png" property="og:image" />
        <meta content="MyBlog" property="og:site_name" />
        <link rel="icon" href="/favicon.png" />
        <link rel="alternate" type="application/json+oembed" href="/oembed.json" />
        <script type="application/ld+json">{"@type":"Article","author":{"name":"Jane Doe"},"datePublished":"2026-01-15T10:00:00Z"}</script>
        </head></html>
        """#
        let parsed = PinLinkPreviewFetcher.parseHTMLMetadata(html, baseURL: URL(string: "https://example.com/posts/1")!)
        #expect(parsed.title == "Reversed Meta Title & “Quotes”")
        #expect(parsed.summary == "Great article description.")
        #expect(parsed.imageURL == "https://example.com/images/cover.png")
        #expect(parsed.siteName == "MyBlog")
        #expect(parsed.authorName == "Jane Doe")
        #expect(parsed.faviconURL == "https://example.com/favicon.png")
        #expect(parsed.oEmbedURL == "https://example.com/oembed.json")
    }

    @Test("SearchIndexActor indexes rich link author, handle, summary, and quoted text")
    func searchIndexRichLinks() async {
        let index = SearchIndexActor()
        let link = PinLinkMetadata(
            urlString: "https://x.com/paulg/status/999",
            summary: "Write things worth reading about compilers",
            cardType: .post,
            siteName: "X",
            authorName: "Paul Graham",
            authorHandle: "paulg",
            quotedText: "Lisp macros changed everything",
            metricsLabel: "9.2K likes",
            previewVersion: PinLinkMetadata.currentPreviewVersion
        )
        let pinMeta = PinMetadata(kind: .link, text: "https://x.com/paulg/status/999", link: link)
        let pinDoc = RoweDocument(id: "pin-x-search", spaceId: "space-1", title: pinMeta.displayTitle, blocks: [], isPinboardItem: true, pinMetadata: pinMeta)

        await index.rebuildFullIndex(documents: [pinDoc], folders: [], tags: [], connections: [], sharedDocuments: [])

        let byHandle = await index.searchContextual(query: "paulg", context: .pinboard, maxDepth: .everything, autoDeepen: true)
        #expect(byHandle.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-x-search" }
            return false
        }))

        let byQuote = await index.searchContextual(query: "macros", context: .pinboard, maxDepth: .everything, autoDeepen: true)
        #expect(byQuote.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-x-search" }
            return false
        }))
    }
}
