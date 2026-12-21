# Document handoff: device checks

- On an iPhone, open a multiline-title/covered document from Home, All Docs list, grid, Waterfall, and Crazy Stack. Confirm a single card-to-page zoom with no interstitial pulse, stretched type, or unrelated row flying. Start an interactive back gesture, cancel halfway, then complete it.
- Repeat from a class card. A new document, keyboard/search result, locked page, and restored navigation path must not borrow a thumbnail. With either system Reduce Motion or Rowe Reduce Animations enabled, no card flight should run.
- On Mac, open a clipped card in a scrolled folder/tag library. Return via back, keyboard back, or Escape with no active editor control. Confirm the library's search, scroll and selection survive; repeat with a resized window, hidden sidebar, two windows, and rapid open/back/open. Editing or modal dismissal takes precedence over Escape.
- Delete, trash, lock, or move the document on another client before going back. No snapshot of a locked or unrelated document should fly; an offscreen return falls back.
- In a long library switch among list, grid and gallery/Waterfall on both devices. The recent/selected visible document, otherwise the front visible document, stays in view by ID. Only its thumbnail crosses layouts; the rest of the library does not fly.
- Build verification does not establish visual smoothness. Inspect the gestures on hardware, including interrupted returns and large accessibility text sizes.
