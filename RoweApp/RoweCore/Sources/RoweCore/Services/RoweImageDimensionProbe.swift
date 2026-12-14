import Foundation
import CoreGraphics

/// Zero-decode O(1) image dimension probe for base64-encoded JPEG, PNG, GIF, and WebP images.
/// Decodes only the first ~4KB of base64 (or full header if needed for JPEG EXIF/SOF) without
/// allocating or decompressing pixel buffers.
public enum RoweImageDimensionProbe {
    private final class SizeBox: NSObject, @unchecked Sendable {
        let size: CGSize
        init(_ size: CGSize) { self.size = size }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, SizeBox> = {
        let c = NSCache<NSString, SizeBox>()
        c.countLimit = 1024
        return c
    }()

    /// Returns cached or freshly probed `(width, height)` in pixels, or `nil` if unparseable.
    public static func probeBase64(_ base64: String) -> CGSize? {
        guard !base64.isEmpty else { return nil }
        let key = "\(base64.count)-\(base64.prefix(24))-\(base64.suffix(16))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.size
        }
        // Decode up to 8KB prefix first (covers PNG, GIF, WebP, and almost all JPEGs).
        let prefixCharCount = min(base64.count, 10_924) // ~8192 bytes, multiple of 4
        let alignedPrefixCount = (prefixCharCount / 4) * 4
        var probed: CGSize? = nil
        if alignedPrefixCount >= 16,
           let prefixData = Data(base64Encoded: String(base64.prefix(alignedPrefixCount)), options: .ignoreUnknownCharacters) {
            probed = probeBytes(prefixData)
        }
        if probed == nil, alignedPrefixCount < base64.count,
           let fullData = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) {
            probed = probeBytes(fullData)
        }
        if let probed, probed.width > 0, probed.height > 0 {
            cache.setObject(SizeBox(probed), forKey: key)
            return probed
        }
        return nil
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
