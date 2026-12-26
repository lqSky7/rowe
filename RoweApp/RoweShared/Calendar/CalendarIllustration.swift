import ImageIO
import SwiftUI

/// Off-main-thread asynchronous sprite sheet slicer so 7.2 MB calendar PNG sheets
/// never stall `@MainActor` during first render.
@MainActor
@Observable
private final class CalendarIllustrationCache {
    static let shared = CalendarIllustrationCache()

    private(set) var months: [CGImage]?
    private(set) var events: [CGImage]?
    @ObservationIgnored private var loadingMonths = false
    @ObservationIgnored private var loadingEvents = false

    func tiles(for sheet: CalendarIllustration.Sheet) -> [CGImage]? {
        switch sheet {
        case .months: return months
        case .events: return events
        }
    }

    func ensureLoaded(_ sheet: CalendarIllustration.Sheet) {
        switch sheet {
        case .months:
            guard months == nil, !loadingMonths else { return }
            loadingMonths = true
        case .events:
            guard events == nil, !loadingEvents else { return }
            loadingEvents = true
        }
        let rawName = sheet.rawValue
        Task.detached(priority: .userInitiated) {
            let sliced = CalendarIllustration.Sheet.loadTilesOffMain(resourceName: rawName)
            await MainActor.run {
                switch sheet {
                case .months:
                    self.months = sliced
                    self.loadingMonths = false
                case .events:
                    self.events = sliced
                    self.loadingEvents = false
                }
            }
        }
    }
}

/// Both targets bundle the same two 4 × 3 sheets. Slice once off `@MainActor`, leaving the print seam outside the crop.
struct CalendarIllustration: View {
    enum Sheet: String, Sendable {
        case months = "RoweMonths"
        case events = "RoweEvents"

        nonisolated static func loadTilesOffMain(resourceName: String) -> [CGImage] {
            guard let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceShouldCacheImmediately: false,
                      kCGImageSourceThumbnailMaxPixelSize: 1600
                  ] as CFDictionary) ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
            let w = image.width / 4
            let h = image.height / 3
            guard w > 6, h > 6 else { return [] }
            return (0..<12).compactMap { i in
                image.cropping(to: CGRect(x: (i % 4) * w + 3, y: (i / 4) * h + 3, width: w - 6, height: h - 6))
            }
        }
    }

    let sheet: Sheet
    let index: Int
    private let cache = CalendarIllustrationCache.shared

    var body: some View {
        let tiles = cache.tiles(for: sheet)
        Color.clear.overlay {
            if let tiles, tiles.indices.contains(index) {
                Image(decorative: tiles[index], scale: 1)
                    .resizable().scaledToFill()
            } else {
                RoweIsometricArtwork(kind: .documents, size: 72, isPaused: true)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .onAppear {
            cache.ensureLoaded(sheet)
        }
    }
}

extension RoweCalendarEvent {
    nonisolated(unsafe) private static let illustrationCache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 1024
        return c
    }()

    /// Local keyword matching is presentation only. Cached by event title so scrolling never re-tokenizes.
    var illustration: Int {
        let key = title as NSString
        if let hit = Self.illustrationCache.object(forKey: key) {
            return hit.intValue
        }
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        var resolved = 11
        for (index, keywords) in Self.subjects.enumerated() where !keywords.isDisjoint(with: words) {
            resolved = index
            break
        }
        Self.illustrationCache.setObject(NSNumber(value: resolved), forKey: key)
        return resolved
    }

    private static let subjects: [Set<String>] = [
        ["call", "meeting", "meet", "sync", "review", "zoom", "standup", "conference", "interview"],
        ["lunch", "dinner", "brunch", "restaurant", "meal", "ramen", "food"],
        ["gym", "workout", "run", "running", "yoga", "pilates", "training", "tennis", "soccer", "fitness"],
        ["flight", "travel", "airport", "departure", "fly", "boarding"],
        ["birthday", "party", "celebration", "anniversary", "wedding"],
        ["art", "paint", "design", "drawing", "sketch", "creative", "studio"],
        ["study", "class", "school", "exam", "book", "lecture", "reading", "lesson", "library"],
        ["dentist", "doctor", "medical", "health", "therapy", "checkup", "hospital", "clinic"],
        ["concert", "music", "piano", "rehearsal", "guitar", "gig", "band"],
        ["coffee", "cafe", "tea", "breakfast", "café"],
        ["hike", "camping", "walk", "park", "outdoors", "picnic", "trail", "vacation"]
    ]
}
