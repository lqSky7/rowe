import ImageIO
import SwiftUI

/// Both targets bundle the same two 4 × 3 sheets. Slice once, leaving the print seam outside the crop.
struct CalendarIllustration: View {
    enum Sheet: String {
        case months = "RoweMonths"
        case events = "RoweEvents"

        func tiles() -> [CGImage] {
            guard let url = Bundle.main.url(forResource: rawValue, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
            let w = image.width / 4
            let h = image.height / 3
            return (0..<12).compactMap { i in
                image.cropping(to: CGRect(x: (i % 4) * w + 3, y: (i / 4) * h + 3, width: w - 6, height: h - 6))
            }
        }
    }

    private static let months = Sheet.months.tiles()
    private static let events = Sheet.events.tiles()
    let sheet: Sheet
    let index: Int

    var body: some View {
        let tiles = sheet == .months ? Self.months : Self.events
        Color.clear.overlay {
            if tiles.indices.contains(index) {
                Image(decorative: tiles[index], scale: 1)
                    .resizable().scaledToFill()
            } else {
                RoweIsometricArtwork(kind: .documents, size: 72, isPaused: true)
            }
        }.clipped().accessibilityHidden(true)
    }
}

extension RoweCalendarEvent {
    /// Local keyword matching is presentation only. No event content leaves EventKit for classification.
    var illustration: Int {
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        for (index, keywords) in Self.subjects.enumerated() where !keywords.isDisjoint(with: words) {
            return index
        }
        return 11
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
