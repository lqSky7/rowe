import SwiftUI
import RoweCore

// MARK: - Shared Cross-Platform Rich Link Preview Views (iOS + macOS)

public enum PinLinkCacheKey {
    public static func key(prefix: String, docId: String, base64: String) -> String {
        "\(prefix)-\(docId)-\(base64.count)-\(base64.prefix(10))"
    }
}

/// Minimal crisp geometric X mark for Twitter/X pin previews.
public struct PinXBrandMark: View {
    public var size: CGFloat = 11
    public var color: Color = .secondary

    public init(size: CGFloat = 11, color: Color = .secondary) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        Path { path in
            let s = size
            path.move(to: CGPoint(x: s * 0.08, y: s * 0.06))
            path.addLine(to: CGPoint(x: s * 0.36, y: s * 0.06))
            path.addLine(to: CGPoint(x: s * 0.92, y: s * 0.94))
            path.addLine(to: CGPoint(x: s * 0.64, y: s * 0.94))
            path.closeSubpath()

            path.move(to: CGPoint(x: s * 0.86, y: s * 0.06))
            path.addLine(to: CGPoint(x: s * 0.14, y: s * 0.94))
        }
        .fill(color)
        .overlay {
            Path { path in
                let s = size
                path.move(to: CGPoint(x: s * 0.85, y: s * 0.08))
                path.addLine(to: CGPoint(x: s * 0.15, y: s * 0.92))
            }
            .stroke(color, style: StrokeStyle(lineWidth: max(1.1, size * 0.12), lineCap: .square))
        }
        .frame(width: size, height: size)
    }
}

/// Compact circular avatar or crisp monogram fallback for social posts & GitHub repos.
private struct PinLinkAvatarView: View {
    let docId: String
    let base64: String?
    let fallbackText: String
    let size: CGFloat

    var body: some View {
        Group {
            if let base64, !base64.isEmpty {
                PinCachedCGImageView(
                    attachmentId: PinLinkCacheKey.key(prefix: "link-av", docId: docId, base64: base64),
                    base64: base64,
                    maxPixel: 96,
                    contentMode: .fill
                )
            } else {
                ZStack {
                    Color.primary.opacity(0.10)
                    Text(String(fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased())
                        .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Small source favicon or provider icon pill.
private struct PinLinkSourceIcon: View {
    let docId: String
    let link: PinLinkMetadata
    let accent: Color
    var size: CGFloat = 14

    var body: some View {
        if link.isTwitterOrX {
            PinXBrandMark(size: size - 2, color: .secondary)
        } else if let fav = link.faviconBase64, !fav.isEmpty {
            PinCachedCGImageView(
                attachmentId: PinLinkCacheKey.key(prefix: "link-fav", docId: docId, base64: fav),
                base64: fav,
                maxPixel: 64,
                contentMode: .fill
            )
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        } else {
            let symbol: String = {
                switch link.cardType {
                case .video: return "play.rectangle.fill"
                case .audio: return "waveform"
                case .repo: return "chevron.left.forwardslash.chevron.right"
                case .discussion: return "bubble.left.and.bubble.right.fill"
                case .image: return "photo"
                case .post: return "at"
                case .article: return "doc.richtext"
                default: return link.isYouTube ? "play.rectangle.fill" : "link"
                }
            }()
            let color: Color = {
                if link.isYouTube { return Color(hex: "#FF2D55") }
                if link.isReddit { return Color(hex: "#FF5722") }
                if link.isBluesky { return Color(hex: "#0A84FF") }
                return accent
            }()
            RoweIcon(symbol, size: size - 2.5, weight: .semibold)
                .foregroundStyle(color)
                .frame(width: size, height: size)
        }
    }
}

/// Shared hero image preview used on both iOS and macOS masonry cards.
public struct PinRichLinkCardHero: View {
    @Environment(\.colorScheme) private var colorScheme
    public let docId: String
    public let link: PinLinkMetadata
    public var maxHeight: CGFloat = 185

    public init(docId: String, link: PinLinkMetadata, maxHeight: CGFloat = 185) {
        self.docId = docId
        self.link = link
        self.maxHeight = maxHeight
    }

    public var body: some View {
        if let b64 = link.previewImageBase64, !b64.isEmpty {
            let rawAspect = link.previewAspectRatio ?? (link.isYouTube ? (16.0 / 9.0) : 1.5)
            let clampedAspect = CGFloat(min(max(rawAspect, 0.72), 2.15))

            ZStack {
                Color(hex: link.previewDominantHex ?? (colorScheme == .dark ? "#202226" : "#EAEAE6"))
                    .aspectRatio(clampedAspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: maxHeight)
                    .overlay {
                        PinCachedCGImageView(
                            attachmentId: PinLinkCacheKey.key(prefix: "link-hero", docId: docId, base64: b64),
                            base64: b64,
                            dominantHex: link.previewDominantHex,
                            maxPixel: 720,
                            contentMode: .fill
                        )
                    }
                    .clipped()

                // Video Play Overlay
                if link.isVideo == true || link.cardType == .video {
                    Circle()
                        .fill(.black.opacity(0.56))
                        .frame(width: 38, height: 38)
                        .overlay {
                            Circle()
                                .strokeBorder(.white.opacity(0.32), lineWidth: 1)
                        }
                        .overlay {
                            RoweIcon("play.fill", size: 13.5, weight: .bold)
                                .foregroundStyle(.white)
                                .offset(x: 1)
                        }
                        .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
                }

                // Multi-media count badge (top-right)
                if let count = link.mediaCount, count > 1 {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 3) {
                                RoweIcon("square.stack.fill", size: 9, weight: .bold)
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(.black.opacity(0.62)))
                        }
                        Spacer()
                    }
                    .padding(7)
                }

                // Duration pill (bottom-right) for videos
                if let duration = link.formattedDuration {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(duration)
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(.black.opacity(0.72)))
                        }
                    }
                    .padding(7)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: maxHeight)
            .clipped()
        }
    }
}

/// Shared rich metadata body used on both iOS and macOS masonry cards.
public struct PinRichLinkCardBody: View {
    @Environment(\.colorScheme) private var colorScheme
    public let docId: String
    public let link: PinLinkMetadata
    public let resolvedAccent: Color
    public let isFetching: Bool
    public let isCompact: Bool

    public init(
        docId: String,
        link: PinLinkMetadata,
        resolvedAccent: Color,
        isFetching: Bool,
        isCompact: Bool = false
    ) {
        self.docId = docId
        self.link = link
        self.resolvedAccent = resolvedAccent
        self.isFetching = isFetching
        self.isCompact = isCompact
    }

    private var isDark: Bool { colorScheme == .dark }

    public var body: some View {
        if link.isSocialPost || (link.isTwitterOrX && (link.authorName != nil || link.authorHandle != nil || link.summary != nil)) {
            socialPostCardBody
        } else {
            generalLinkCardBody
        }
    }

    private var socialPostCardBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Author Header Row
            HStack(spacing: 7) {
                PinLinkAvatarView(
                    docId: docId,
                    base64: link.authorAvatarBase64,
                    fallbackText: link.authorName ?? link.authorHandle ?? "X",
                    size: isCompact ? 22 : 24
                )
                VStack(alignment: .leading, spacing: 0.5) {
                    HStack(spacing: 3) {
                        Text(link.authorName ?? link.formattedHandle ?? link.displaySiteName)
                            .font(.system(size: isCompact ? 11.5 : 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if link.authorVerified == true {
                            RoweIcon("checkmark.seal.fill", size: 10.5)
                                .foregroundStyle(Color(hex: "#1D9BF0"))
                        }
                    }
                    if let handle = link.formattedHandle {
                        Text(handle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                PinLinkSourceIcon(docId: docId, link: link, accent: resolvedAccent, size: 12)
            }

            // Optional X Article Title
            if let title = link.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: isCompact ? 13 : 13.5, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }

            // Post Text
            if let body = link.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                Text(body)
                    .font(.system(size: isCompact ? 12.2 : 12.8, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineSpacing(1.5)
                    .lineLimit(link.previewImageBase64 != nil ? 4 : 7)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Nested Quote Post Box
            if let qText = link.quotedText?.trimmingCharacters(in: .whitespacesAndNewlines), !qText.isEmpty {
                VStack(alignment: .leading, spacing: 2.5) {
                    if let qAuthor = link.quotedAuthor, !qAuthor.isEmpty {
                        Text(qAuthor)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    }
                    Text(qText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(isDark ? 0.07 : 0.04))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isDark ? 0.12 : 0.08), lineWidth: 0.7)
                }
            }

            // Subtle Metrics Footer
            if let metrics = link.metricsLabel, !metrics.isEmpty {
                Text(metrics)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var generalLinkCardBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Source line: favicon + siteName + optional handle/author
            HStack(spacing: 5) {
                PinLinkSourceIcon(docId: docId, link: link, accent: resolvedAccent, size: 13)
                Text(link.displaySiteName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let author = link.authorName, !author.isEmpty, link.cardType == .video || link.cardType == .discussion {
                    Text("· \(author)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.8))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if let title = link.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: isCompact ? 13 : 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(link.previewImageBase64 != nil ? 2 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isFetching && !link.hasRichPreview {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Loading preview…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            if let summary = link.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty,
               (link.previewImageBase64 == nil || link.cardType == .repo || link.cardType == .article) {
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(link.previewImageBase64 == nil ? 3 : 2)
            }

            if let metrics = link.metricsLabel, !metrics.isEmpty {
                Text(metrics)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.9))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.10 : 0.055)))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shared rich expanded link preview card used inside both iOS Detail Sheet and macOS Detail Modal.
public struct PinRichLinkDetailCard: View {
    @Environment(\.colorScheme) private var colorScheme
    public let docId: String
    public let link: PinLinkMetadata
    public let resolvedAccent: Color
    public let isRefreshing: Bool
    public let onRefresh: () -> Void
    public let onOpen: () -> Void

    public init(
        docId: String,
        link: PinLinkMetadata,
        resolvedAccent: Color,
        isRefreshing: Bool,
        onRefresh: @escaping () -> Void,
        onOpen: @escaping () -> Void
    ) {
        self.docId = docId
        self.link = link
        self.resolvedAccent = resolvedAccent
        self.isRefreshing = isRefreshing
        self.onRefresh = onRefresh
        self.onOpen = onOpen
    }

    private var isDark: Bool { colorScheme == .dark }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let b64 = link.previewImageBase64, !b64.isEmpty {
                let rawAspect = link.previewAspectRatio ?? (link.isYouTube ? (16.0 / 9.0) : 1.6)
                let clampedAspect = CGFloat(min(max(rawAspect, 0.75), 2.2))

                ZStack {
                    Color(hex: link.previewDominantHex ?? (isDark ? "#1C1E22" : "#EAEAE6"))
                        .aspectRatio(clampedAspect, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 240)
                        .overlay {
                            PinCachedCGImageView(
                                attachmentId: PinLinkCacheKey.key(prefix: "link-detail", docId: docId, base64: b64),
                                base64: b64,
                                dominantHex: link.previewDominantHex,
                                maxPixel: 1024,
                                contentMode: .fill
                            )
                        }
                        .clipped()

                    if link.isVideo == true || link.cardType == .video {
                        Circle()
                            .fill(.black.opacity(0.58))
                            .frame(width: 48, height: 48)
                            .overlay { Circle().strokeBorder(.white.opacity(0.36), lineWidth: 1.2) }
                            .overlay {
                                RoweIcon("play.fill", size: 17, weight: .bold)
                                    .foregroundStyle(.white)
                                    .offset(x: 1.5)
                            }
                    }

                    if let count = link.mediaCount, count > 1 {
                        VStack {
                            HStack {
                                Spacer()
                                HStack(spacing: 4) {
                                    RoweIcon("square.stack.fill", size: 10, weight: .bold)
                                    Text("\(count)")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(.black.opacity(0.62)))
                            }
                            Spacer()
                        }
                        .padding(10)
                    }

                    if let duration = link.formattedDuration {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(duration)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(.black.opacity(0.72)))
                            }
                        }
                        .padding(10)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
            }

            VStack(alignment: .leading, spacing: 10) {
                // Header: Social author OR source + domain
                if link.isSocialPost || (link.isTwitterOrX && (link.authorName != nil || link.authorHandle != nil)) {
                    HStack(spacing: 9) {
                        PinLinkAvatarView(
                            docId: docId,
                            base64: link.authorAvatarBase64,
                            fallbackText: link.authorName ?? link.authorHandle ?? "X",
                            size: 32
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(link.authorName ?? link.formattedHandle ?? link.displaySiteName)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if link.authorVerified == true {
                                    RoweIcon("checkmark.seal.fill", size: 12)
                                        .foregroundStyle(Color(hex: "#1D9BF0"))
                                }
                            }
                            HStack(spacing: 5) {
                                if let handle = link.formattedHandle {
                                    Text(handle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if let pub = link.publishedAt {
                                    Text("· \(pub.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary.opacity(0.85))
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 6)
                        PinLinkSourceIcon(docId: docId, link: link, accent: resolvedAccent, size: 14)
                    }
                } else {
                    HStack(spacing: 6) {
                        PinLinkSourceIcon(docId: docId, link: link, accent: resolvedAccent, size: 14)
                        Text(link.displaySiteName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let author = link.authorName, !author.isEmpty {
                            Text("· \(author)")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary.opacity(0.85))
                                .lineLimit(1)
                        }
                        Spacer()
                        if let pub = link.publishedAt {
                            Text(pub.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary.opacity(0.8))
                        }
                    }
                }

                if let title = link.title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let summary = link.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: link.isSocialPost ? 14 : 13))
                        .foregroundStyle(link.isSocialPost ? Color.primary.opacity(0.95) : Color.secondary)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let qText = link.quotedText?.trimmingCharacters(in: .whitespacesAndNewlines), !qText.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        if let qAuthor = link.quotedAuthor, !qAuthor.isEmpty {
                            Text(qAuthor)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary.opacity(0.88))
                        }
                        Text(qText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.08 : 0.04))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.75)
                    }
                }

                // Footer action strip: metrics + URL + Refresh + Open
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let metrics = link.metricsLabel, !metrics.isEmpty {
                            Text(metrics)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(link.domain)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary.opacity(0.78))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    RoweIconActionButton(action: onRefresh) { activation in
                        Group {
                            if isRefreshing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                RoweKineticIcon("arrow.clockwise", size: 12.5, weight: .semibold,
                                                trigger: activation, authoredOnly: true)
                            }
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 32)
                        .background(Circle().fill(Color.primary.opacity(isDark ? 0.12 : 0.065)))
                        #if os(iOS)
                        .frame(width: 44, height: 44)
                        #endif
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .accessibilityLabel("Refresh link preview")
                    .help("Refresh link preview")

                    RoweIconActionButton(action: onOpen) { activation in
                        RoweKineticIcon("arrow.up.right", size: 12.5, weight: .bold,
                                        trigger: activation, authoredOnly: true)
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 32)
                            .background(Circle().fill(Color.primary.opacity(isDark ? 0.14 : 0.08)))
                            #if os(iOS)
                            .frame(width: 44, height: 44)
                            #endif
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open link in browser")
                    .help("Open link in browser")
                }
                .padding(.top, 2)
            }
            .padding(14)
        }
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(isDark ? 0.075 : 0.045))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .center) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(isDark ? 0.13 : 0.08), lineWidth: 0.8)
        }
    }
}
