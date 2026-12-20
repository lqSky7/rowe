---
name: isometric-animations
description: Design, audit, and implement pure monochrome 30-degree isometric vector animations (SwiftUI Canvas and HTML5 Canvas) for empty states, loaders, icons, and confirmations. Use when creating, editing, or auditing isometric artwork, RoweIsometricArtwork scenes, isometric loaders, or 3D monochrome line-art animations.
---

# Isometric Animations

Guidelines and engineering rules for building, auditing, and maintaining pure monochrome 30-degree isometric vector animations (SwiftUI `Canvas` + `TimelineView` or HTML5 2D Canvas) across macOS and iOS.

## When to Use

- Creating new isometric empty-state illustrations, status icons, loaders, or confirmation artwork.
- Auditing existing isometric vector animations for clipping, underflow, seam artifacts, timing drift, or metaphor clarity.
- Fixing macOS/iOS rendering discrepancies, stroke clipping at micro sizes, or non-seamless loops.

## 1. Projection and Framing

- Use 30-degree isometric projection: `cos30 = 0.8660254037844386`, `sin30 = 0.5`, and `pt(u, v, z) = (origin.x + (u - v) * cos30 * scale, origin.y + (u + v) * sin30 * scale - z * scale)`.
- Set vertical origin to `(width * 0.5, height * 0.52)` for 100-unit scenes and `(width * 0.5, height * 0.51)` for compact loaders (`<= 22pt`) so compositions do not sag toward the bottom edge.
- Keep all stroked geometry (including outer stroke half-widths, floating pills, diamonds, and burst ticks) inside `[5%, 95%]` of frame width and height across every animation phase.
- Target `55%-82%` fill on both axes. Avoid vertical or horizontal underflow (`< 45%`). When separating paired objects horizontally (such as Mac + iPhone in a sync scene), spread them along `(u - v)` rather than `(u + v)`.
- Scale all accent radii (hollow diamonds, dots, pill thicknesses) proportionally to `scale` or `unit`. Never hardcode fixed point radii.
- At micro sizes (`<= 22pt`), cap stroke width to `max(0.95, dim * 0.06)` and keep plate half-extents within `22` units so strokes never clip the canvas border.

## 2. Opaque Surface Occlusion (macOS and iOS Parity)

- Never use `.clear` or transparent fills for `surfaceFill` on macOS. Transparent fills cause hidden back walls, pins, and ruled lines to bleed through and turn `solidBase: true` badges into unreadable ink-on-ink shapes.
- Always use an opaque adaptive surface fill on both platforms: `Color.white` in Light Mode and `#1C1C1F` (`Color(red: 0.11, green: 0.112, blue: 0.122)`) in Dark Mode.
- Keep artwork strictly monochrome (`ink` + `surface`), reserving accent color only for explicit destructive confirmations.

## 3. Exact Geometric Primitives

- **Rounded slabs (`drawSlab`)**: Split the leftmost `(u0, v1)` and rightmost `(u1, v0)` rounded corner quadratic Beziers at `t = 0.5` using de Casteljau's midpoint (`quadSplit`). Drop vertical side walls strictly from those X-extrema midpoints so slabs have zero corner overhangs ("ears"). Match `solidLowerLeftBase` stroke width to `lineWidth`.
- **Cylinders (`drawCylinder`)**: Fill the closed wall shape first, then stroke only the open outer contour (left edge + bottom arc + right edge) so the hidden top horizontal chord never bleeds across the top ellipse. For `solidBase`, stroke only the front-half lower lip.
- **Hinged or rotating parts**: Rotate rigidly around the true hinge axis `(uHinge, zHinge)` with fixed length `L` using `uOuter = uHinge - L * cos(theta)` and `zOuter = zHinge + L * sin(theta)`. Anchor handles to the rotated plane. Never linearly interpolate outer corners or detach a lid from its hinge.
- **Painter's order for pockets and handles**: Draw folder inserts between the back slab and front flap so they tuck cleanly inside. Draw magnifying-glass handles before the lens cylinder so the rim cleanly overlaps the handle seam.

## 4. Visual Clarity and Metaphor

- **Screen-space glyphs**: Draw crisp symbolic glyphs (`</>`,`?`, paperclips, speech bubbles) in screen space anchored to a projected `(u, v, z)` point rather than skewing them onto the isometric plane where they deform at `42-54pt`.
- **Magnifying lenses**: Angle handles diagonally down-right (`+u` dominant, e.g., `(+9, +1)` to `(+21, +2.5)`) so they never collapse into a vertical plunger (`deltaU == deltaV`). Match lens glint arcs to the projected isometric ellipse `(rx, ry)`.
- **Depth cues**: Give open bins a recessed inner cavity rim. Place padlock keyholes on the front vertical face (`u = u1`) and reveal a latch socket when the shackle lifts.
- **Radial burst ticks**: Center `drawBurstTicks` on the bursting badge, bubble, or apex and choose strictly outward angles so ticks never pierce the element itself.

## 5. Seamless Harmonic Timing and Loops

- Always wrap cyclic phase with positive modulo `posMod(x, m)` (`let r = x.truncatingRemainder(dividingBy: m); return r < 0 ? r + m : r`) so negative phase offsets never cause jumps.
- Lock every periodic motion inside a scene (waves, sweeps, hover, bursts) to one shared `period` or exact integer harmonics of `period`. Never mix incommensurate periods (such as `2.2s` vs `1.8s` or `3.0s` vs `3.4s`).
- Eliminate threshold pop-ins and Z jumps: fade traveling dots/diamonds smoothly with `sin(progress * .pi)`, ramp opacity and scale smoothly for appearing bubbles or sparkles (`alpha = min(1, pop / 0.28)`), and interpolate badge Z continuously without boolean gates (`if spread > 0.08`).
- Respect `accessibilityReduceMotion` and `isPaused` by freezing on a composed mid-cycle timestamp (`0.85s` for full scenes, `0.35s` for compact loaders).

## 6. Audit and Verification Checklist

Before finalizing any new or updated isometric animation:

1. Check projected bounding boxes across at least 4 phases (`0`, `0.25P`, `0.5P`, `0.75P`) for clipping (`< 5%` or `> 95%`) and underflow (`< 45%` span).
2. Verify opaque occlusion in both Light and Dark modes on macOS and iOS.
3. Verify legibility at target display sizes (`18pt` loaders, `42-54pt` compact cards, `112-124pt` empty states).
4. Confirm all loop periods are harmonic and zero elements pop in/out abruptly.
5. Run syntax and platform build checks (`xcrun swiftc -parse -swift-version 6` and macOS build).
