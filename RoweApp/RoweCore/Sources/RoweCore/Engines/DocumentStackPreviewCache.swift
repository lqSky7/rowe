#if canImport(ImageIO)
import Foundation
import ImageIO

/// Rasterize only small, display-scale bitmaps, on this actor rather than
/// during the main actor's scroll/gesture/layout pass.
public actor DocumentStackPreviewCache {
    public enum Style: Hashable, Sendable { case hero, medium, sectionTile }

    public struct Key: Hashable, Sendable {
        let owner: [String?]
        let space: String
        let document: String
        let modified: Date
        let blockCount: Int
        let locked: Bool
        let pixels: Int
        let style: Style

        public init(document: RoweDocument, owner: [String?], style: Style, displayScale: CGFloat) {
            self.owner = owner
            self.space = document.spaceId
            self.document = document.id
            modified = document.updatedAt
            blockCount = document.blocks.count
            locked = document.isLocked
            self.style = style
            // The previous 240pt renderer used the screen's native scale.
            pixels = 240 * Int(max(1, min(3, displayScale.rounded())))
        }
    }

    public struct Preview: Sendable {
        public let images: [CGImage]
        public let texts: [String]
        public let snippet: String
        public let activeCount: Int
        public static let empty = Preview(images: [], texts: [], snippet: "", activeCount: 0)
    }

    private final class Lookup: NSObject {
        let value: Key
        init(_ value: Key) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Lookup)?.value == value }
    }

    private final class Box {
        let preview: Preview
        init(_ preview: Preview) { self.preview = preview }
    }

    // NSCache's individual lookups/inserts are thread-safe; only the actor
    // decodes misses. A warm return flight can synchronously paint its tile.
    private final class Storage: @unchecked Sendable {
        let entries = NSCache<Lookup, Box>()
        init() {
            entries.countLimit = 48
            entries.totalCostLimit = 32 * 1024 * 1024
        }
    }
    private nonisolated let storage = Storage()
    public init() {}

    public func invalidateForDocumentPrivacy() { storage.entries.removeAllObjects() }

    public nonisolated func cached(_ key: Key) -> Preview? {
        guard !key.locked else { return nil }
        return storage.entries.object(forKey: Lookup(key))?.preview
    }

    public func preview(_ doc: RoweDocument, key: Key) -> Preview? {
        guard !Task.isCancelled, !doc.isLocked, !key.locked,
              key.document == doc.id, key.space == doc.spaceId,
              key.modified == doc.updatedAt, key.blockCount == doc.blocks.count else { return nil }
        let lookup = Lookup(key)
        if let hit = storage.entries.object(forKey: lookup) { return hit.preview }
        var images: [CGImage] = [], texts: [String] = []
        var activeCount = 0, triedPhoto = false
        let imageLimit = key.style == .hero ? 2 : 1
        for block in doc.blocks where block.deletedAt == nil {
            guard !Task.isCancelled else { return nil }
            activeCount += 1
            if key.style != .sectionTile, texts.count < 4 {
                let text = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { texts.append(text) }
            }
            if images.count < imageLimit && (key.style != .sectionTile || !triedPhoto),
               block.kind == .image, let raw = block.imageBase64, !raw.isEmpty {
                triedPhoto = true
                if let image = Self.thumbnail(raw, maxPixel: key.pixels) { images.append(image) }
            }
            if key.style == .sectionTile && triedPhoto { break }
            if key.style == .medium && images.count == 1 { break }
        }
        guard !Task.isCancelled else { return nil }
        let needsSnippet = key.style == .hero ? texts.count <= 1 : (key.style == .sectionTile && images.isEmpty)
        let value = Preview(images: images, texts: texts, snippet: needsSnippet ? doc.previewSnippet : "", activeCount: activeCount)
        let cost = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
            + texts.reduce(0) { $0 + $1.utf8.count } + value.snippet.utf8.count
        storage.entries.setObject(Box(value), forKey: lookup, cost: max(1, cost))
        return value
    }

    private static func thumbnail(_ base64: String, maxPixel: Int) -> CGImage? {
        guard let bytes = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
#endif
