#if canImport(ImageIO)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import RoweCore

final class DocumentStackPreviewCacheTests: XCTestCase {
    func testRealOversizedPhotoIsOrientedAndBoundedAtNativeScale() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 3000, height: 1500, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let invalid = Block(documentId: "d", kind: .image, imageBase64: "not a JPEG")
        let photo = Block(documentId: "d", kind: .image, imageBase64: (data as Data).base64EncodedString(options: .lineLength64Characters))
        let doc = RoweDocument(id: "d", spaceId: "s", blocks: [
            Block(documentId: "d", content: "  Hello  "), invalid, photo
        ])
        let cache = DocumentStackPreviewCache()
        let key = DocumentStackPreviewCache.Key(document: doc, owner: ["scope"], style: .hero, displayScale: 3)
        let result = await cache.preview(doc, key: key)
        let preview = try XCTUnwrap(result)
        let bitmap = try XCTUnwrap(preview.images.first)
        XCTAssertEqual(preview.images.count, 1)
        XCTAssertEqual(bitmap.width, 360)
        XCTAssertEqual(bitmap.height, 720)
        XCTAssertEqual(preview.activeCount, 3)
        XCTAssertEqual(preview.texts, ["Hello"])
        XCTAssertEqual(preview.snippet, doc.previewSnippet)
        XCTAssertTrue(cache.cached(key)?.images.first === bitmap)
        let overviewKey = DocumentStackPreviewCache.Key(document: doc, owner: ["scope"], style: .sectionTile, displayScale: 2)
        let overview = await cache.preview(doc, key: overviewKey)
        XCTAssertTrue(overview?.images.isEmpty == true, "Overview retains the paper fallback if its first photo is invalid.")
        XCTAssertEqual(overview?.snippet, doc.previewSnippet)
    }

    func testLockAccountAndChangedRevisionNeverBorrowAnotherPreview() async throws {
        let cache = DocumentStackPreviewCache()
        var doc = RoweDocument(spaceId: "same", blocks: [Block(documentId: "d", content: "original")])
        let original = DocumentStackPreviewCache.Key(document: doc, owner: ["a"], style: .hero, displayScale: 2)
        let first = await cache.preview(doc, key: original)
        XCTAssertEqual(first?.texts, ["original"])
        let otherOwner = DocumentStackPreviewCache.Key(document: doc, owner: ["b"], style: .hero, displayScale: 2)
        XCTAssertNil(cache.cached(otherOwner))
        doc.isLocked = true
        let locked = DocumentStackPreviewCache.Key(document: doc, owner: ["a"], style: .hero, displayScale: 2)
        XCTAssertNil(cache.cached(locked))
        let denied = await cache.preview(doc, key: original)
        XCTAssertNil(denied)
        doc.isLocked = false
        doc.blocks[0].content = "changed"
        doc.updatedAt = doc.updatedAt.addingTimeInterval(1)
        let fresh = DocumentStackPreviewCache.Key(document: doc, owner: ["a"], style: .hero, displayScale: 2)
        XCTAssertNil(cache.cached(fresh))
        let replacement = await cache.preview(doc, key: fresh)
        XCTAssertEqual(replacement?.texts, ["changed"])
    }
}
#endif
