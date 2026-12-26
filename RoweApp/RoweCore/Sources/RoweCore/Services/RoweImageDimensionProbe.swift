import Foundation
import CoreGraphics

/// Zero-decode O(1) image dimension probe for base64-encoded JPEG, PNG, GIF, and WebP images.
/// Decodes only the first ~4KB of base64 (or full header if needed for JPEG EXIF/SOF) without
/// allocating or decompressing pixel buffers.
public enum RoweImageDimensionProbe {
    private final class SizeBox: NSObject, @unchecked Sendable {
        let size: CGSize?
        init(_ size: CGSize?) { self.size = size }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, SizeBox> = {
        let c = NSCache<NSString, SizeBox>()
        c.countLimit = 1024
        return c
    }()

    /// Returns cached or freshly probed `(width, height)` in pixels, or `nil` if unparseable.
    /// Strictly uses O(1) UTF-8 byte lengths/slices and bounded prefix decoding so `@MainActor`
    /// never walks multi-MB Unicode strings or base64-decodes entire images synchronously.
    public static func probeBase64(_ base64: String) -> CGSize? {
        let utf8 = base64.utf8
        let byteLen = utf8.count
        guard byteLen >= 16 else { return nil }
        let key = Self.makeCacheKey(utf8: utf8, byteLen: byteLen)
        if let hit = cache.object(forKey: key) {
            return hit.size
        }

        // Fast path: 12 KB decoded prefix (~16 KB base64) covers PNG, GIF, WebP, and most JPEGs.
        var probed: CGSize? = probeBase64Prefix(utf8: utf8, byteLen: byteLen, maxBase64Bytes: 16_384)
        // Extended path: 128 KB decoded prefix (~175 KB base64) covers iPhone/camera JPEGs with Display P3 ICC + EXIF.
        if probed == nil, byteLen > 16_384 {
            probed = probeBase64Prefix(utf8: utf8, byteLen: byteLen, maxBase64Bytes: 174_764)
        }
        // Only fall back to full decode for small images (<= 256 KB base64); never full-decode multi-MB blobs on @MainActor.
        if probed == nil, byteLen > 174_764, byteLen <= 262_144,
           let fullData = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) {
            probed = probeBytes(fullData)
        }

        let valid = (probed != nil && probed!.width > 0 && probed!.height > 0) ? probed : nil
        cache.setObject(SizeBox(valid), forKey: key)
        return valid
    }

    /// O(1) fast cache identity key for base64 image payloads without walking `String.count`.
    public static func fastBase64CacheId(_ base64: String) -> String {
        let utf8 = base64.utf8
        let byteLen = utf8.count
        guard byteLen > 0 else { return "0" }
        return makeCacheKey(utf8: utf8, byteLen: byteLen) as String
    }

    private static func makeCacheKey(utf8: String.UTF8View, byteLen: Int) -> NSString {
        let prefixEnd = utf8.index(utf8.startIndex, offsetBy: min(24, byteLen))
        let suffixStart = utf8.index(utf8.endIndex, offsetBy: -min(16, byteLen))
        let head = String(decoding: utf8[utf8.startIndex..<prefixEnd], as: UTF8.self)
        let tail = String(decoding: utf8[suffixStart..<utf8.endIndex], as: UTF8.self)
        return "\(byteLen)-\(head)-\(tail)" as NSString
    }

    private static func probeBase64Prefix(utf8: String.UTF8View, byteLen: Int, maxBase64Bytes: Int) -> CGSize? {
        let prefixLen = (min(byteLen, maxBase64Bytes) / 4) * 4
        guard prefixLen >= 16 else { return nil }
        let endIdx = utf8.index(utf8.startIndex, offsetBy: prefixLen)
        let sliceData = Data(utf8[utf8.startIndex..<endIdx])
        guard let decoded = Data(base64Encoded: sliceData, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return probeBytes(decoded)
    }

    public static func probeBytes(_ data: Data) -> CGSize? {
        let count = data.count
        guard count >= 12 else { return nil }
        return data.withUnsafeBytes { rawBuf -> CGSize? in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }

            // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR at offset 16..24
            if count >= 24,
               ptr[0] == 0x89, ptr[1] == 0x50, ptr[2] == 0x4E, ptr[3] == 0x47 {
                let w = (Int(ptr[16]) << 24) | (Int(ptr[17]) << 16) | (Int(ptr[18]) << 8) | Int(ptr[19])
                let h = (Int(ptr[20]) << 24) | (Int(ptr[21]) << 16) | (Int(ptr[22]) << 8) | Int(ptr[23])
                if w > 0, h > 0 { return CGSize(width: w, height: h) }
            }

            // GIF: "GIF87a" or "GIF89a"
            if count >= 10,
               ptr[0] == 0x47, ptr[1] == 0x49, ptr[2] == 0x46 {
                let w = Int(ptr[6]) | (Int(ptr[7]) << 8)
                let h = Int(ptr[8]) | (Int(ptr[9]) << 8)
                if w > 0, h > 0 { return CGSize(width: w, height: h) }
            }

            // WebP: "RIFF"...."WEBP"
            if count >= 30,
               ptr[0] == 0x52, ptr[1] == 0x49, ptr[2] == 0x46, ptr[3] == 0x46,
               ptr[8] == 0x57, ptr[9] == 0x45, ptr[10] == 0x42, ptr[11] == 0x50 {
                // VP8X
                if ptr[12] == 0x56, ptr[13] == 0x50, ptr[14] == 0x38, ptr[15] == 0x58 {
                    let w = 1 + (Int(ptr[24]) | (Int(ptr[25]) << 8) | (Int(ptr[26]) << 16))
                    let h = 1 + (Int(ptr[27]) | (Int(ptr[28]) << 8) | (Int(ptr[29]) << 16))
                    if w > 0, h > 0 { return CGSize(width: w, height: h) }
                }
                // VP8 (lossy)
                if ptr[12] == 0x56, ptr[13] == 0x50, ptr[14] == 0x38, ptr[15] == 0x20, count >= 30 {
                    let w = (Int(ptr[26]) | (Int(ptr[27]) << 8)) & 0x3FFF
                    let h = (Int(ptr[28]) | (Int(ptr[29]) << 8)) & 0x3FFF
                    if w > 0, h > 0 { return CGSize(width: w, height: h) }
                }
                // VP8L (lossless)
                if ptr[12] == 0x56, ptr[13] == 0x50, ptr[14] == 0x38, ptr[15] == 0x4C, count >= 25 {
                    let b0 = Int(ptr[21]), b1 = Int(ptr[22]), b2 = Int(ptr[23]), b3 = Int(ptr[24])
                    let w = 1 + (b0 | ((b1 & 0x3F) << 8))
                    let h = 1 + (((b1 >> 6) | (b2 << 2) | ((b3 & 0x0F) << 10)))
                    if w > 0, h > 0 { return CGSize(width: w, height: h) }
                }
            }

            // JPEG: FF D8
            if ptr[0] == 0xFF, ptr[1] == 0xD8 {
                var i = 2
                while i + 3 < count {
                    if ptr[i] != 0xFF {
                        i += 1
                        continue
                    }
                    while i < count && ptr[i] == 0xFF { i += 1 }
                    guard i < count else { break }
                    let marker = ptr[i]
                    i += 1
                    if marker == 0xD8 || marker == 0xD9 || marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7) {
                        continue
                    }
                    guard i + 1 < count else { break }
                    let segLen = (Int(ptr[i]) << 8) | Int(ptr[i + 1])
                    if segLen < 2 || i + segLen > count { break }

                    // SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15
                    if (marker >= 0xC0 && marker <= 0xC3) ||
                       (marker >= 0xC5 && marker <= 0xC7) ||
                       (marker >= 0xC9 && marker <= 0xCB) ||
                       (marker >= 0xCD && marker <= 0xCF) {
                        if i + 6 < count {
                            let h = (Int(ptr[i + 3]) << 8) | Int(ptr[i + 4])
                            let w = (Int(ptr[i + 5]) << 8) | Int(ptr[i + 6])
                            if w > 0, h > 0 { return CGSize(width: w, height: h) }
                        }
                    }
                    i += segLen
                }
            }

            return nil
        }
    }
}
