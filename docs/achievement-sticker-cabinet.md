# Achievement sticker cabinet

Both Apple apps use the same SwiftUI cabinet. The supplied video is a private visual reference, not an asset. Rowe ships its own Bloub poses and original vector sticker outlines.

| Reference moment | Rowe interaction |
| --- | --- |
| Collapsed white Badges tray, count and cut-out thumbnails | Native horizontal scrolling; tap any badge or lift the 44-point handle. Each displayed thumbnail and the destination carousel supply their live layout anchors in the same pass, even after scrolling or changing text size. |
| Tray lifts into the rounded white cabinet | One persistent surface follows global finger travel. The white surface, backdrop and sticker paths share a reversible phase. Release commits to a detent; a short pull returns, a deliberate flick commits, and a reversal cancels. On a wide Mac the expanded surface stops at 660 points. |
| Large raised character with the neighbors lower and tilted | The selected square sits above the arc; neighbors shrink to 57%, rotate up to 11 degrees and peek through the clipped edges. The live horizontal drag changes all three continuously with resistance at the first/last badge. Mac arrows and VoiceOver adjustable actions work without dragging. |
| Badge collection scatters stickers around a central collectible | Each alternate five-sticker spread is mirrored. Tapping a sticker transfers its identity into the hero. For accessibility text sizes the same collection becomes a named list. |
| Earned and locked detail | Detail title, condition, date or 108-point progress track crossfade with selection. Unlocked stickers use full color; unearned ones are ghosted. The ledger supplies every status, date, current count and target. |
| Wear / Take it off | The button updates the persisted badge selection; the earned check responds to the change and the header displays the worn badge. No optimistic second source of truth. |
| Show a friend | The platform's share sheet exports only the selected earned sticker and caption. No copy of the reference app's chat or map. |
| Different die-cut characters | The first fifteen badges have distinct profiles: paper/bookmark/scroll, ticket/shield/crown, pin/flag/camera, sprout/flame/sun, and cap/portico/open book. The five 30-event badges add a gold rim and three enamel tabs. The same mascot poses render frozen in the tray, large stickers, avatar, and exported PNG. |

With system Reduce Motion or Rowe's Reduce Animations enabled, there is no interactive flight, spring, tilt, selection pop, or empty-state animation; swipe and taps still work. Scaled text remains readable in the alternate list.

The tray puts earned stickers first, newest first, then groups locked stickers by target. The private “Next up” button opens the closest goal by remaining count. The community podium centers the current member and compares their active days with the nearest strictly higher score on their page. Ties preserve the server rank.

## Native verification checklist

- Run the RoweCore tests including `BadgeCabinetGeometryTests` (detents, fling/reversal, monotonic reversible blend, square flight, raised center/edge resistance, and reduced motion).
- On a compact iPhone and a wide Mac, scroll the tray to a later badge, tap it, and confirm the same drawing arrives at the center without distortion.
- Slowly pull open, reverse mid-drag and release. Repeat when open; check both ends fling, slow close, interrupted settle, click outside, Escape, and drag with reduced motion on. Close while looking at the sticker book, then immediately drag open again. Repeat at an accessibility text size with the detail scrolled; the selected sticker should meet its actual destination without a size jump.
- Scrub through three adjacent stickers. Check side tilt/size and equal square aspect, no stale title/date, and no text clipping at Accessibility sizes.
- Select a sticker in a later spread, wear it, return to the collection, and take it off. Check local persisted state and subsequent sync. Verify locked badges cannot be worn/shared.
- Export one badge through the native share sheet; confirm the PNG and caption contain no account or workspace data.
