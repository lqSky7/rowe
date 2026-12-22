# Panel spring audit · iOS and macOS

Base: #27 at `4a3e015`. Reviewed the iOS, macOS and shared Swift targets, including the reused design tokens, direct spring calls, UIKit spring animator, the custom desktop sidebar spring, and interactive pin/achievement release paths. Do **not** retune springs by global search-and-replace: a spring moving an entire text column has a different job from one moving a checkmark.

## Use an overdamped settle when a reader is tracking text

The new opt-in `Spring.rowePanel(duration:)` uses **bounce −0.12**. Old pairs below are **response / damping fraction**; new seconds are **perceptual duration**, not a claim about measured render time. Action, hit testing, presentation ownership and identity are unchanged.

| Interaction and owner | Before | Now | Reason |
| --- | --- | --- | --- |
| Shared calendar: lens buttons, Today, day-tile navigation and non-wheel previous/next (`RoweEventsView`) | 0.48 / 0.83 | 0.42 s | The incoming agenda/grid should not travel past the text's reading position. Wheel turns, lift and card expansion keep their original spring. |
| Shared onboarding: forward/back (`RoweOnboardingView.goToStep`) | 0.42 / 0.84 | 0.42 s | Full-width pages slide once to the new baseline. Bloub's own poses/reactions and the completion wave are unchanged. |
| iOS document style hub: page selection, slide/blur/opacity and detent request (`IOSStyleGallerySheet`) | 0.34 / 0.86 | 0.34 s | Keep content inside its clipped panel; the system still owns the native sheet. Either Reduce Motion preference now selects the opacity transition, not a spatial slide. |
| iOS task editor: schedule/deadline inline panel (`IOSTaskEditorSheet`) | interactive 0.50 / 0.80 | 0.40 s | These are taps, not drags. Bringing in a large date grid should not rebound the controls below it. Either Reduce Motion preference bypasses the panel spring. |
| Mac document inspector: Wide Page (`RightInspectorView`) | 0.38 / 0.80 | 0.34 s | When a text column changes width, overshoot can cross a line-wrapping boundary twice. Skip the width spring under Reduce Motion. |
| Mac editor slash menu: enter/back, dynamic submenu height; keyboard scroll-to-item (`SlashMenuView`) | 0.28 / 0.80 explicit and 0.28 / 0.88 implicit; scroll 0.22 / 0.85 | 0.28 s; scroll 0.22 s | Settle the container and scrolling command labels without crossing their destination. The small selection pill and key handling are unchanged. |

## Keep bounce, or let the system drive

- Documents, pin detail, badge flights, cabinet carousel and grid: keep identity, aspect handling, reversible gestures, and the existing subtle landing bounce.
- Task/habit marks, drag-and-drop, touch/press states, Bloub, badges, haptic controls, diorama, wheel and onboarding reactions: bounce is feedback, not wasted movement.
- No replacement for finger-driven interactive springs, sheet presentations, scroll physics, native zoom, keyboard, the desktop sidebar rubber edge or native UIKit/AppKit animators. No new timers/subscriptions or work when idle.

## Verification

The Mac editor regression harness samples the **actual SwiftUI Spring supplied to Animation.spring** at 120 samples/s, against ascending and descending targets from rest, for every selected duration. It checks overdamping, finite values, monotonic travel and final convergence. This is a numerical test, **not** FPS or energy measurement. An interrupted transition can carry velocity; it should not be described as motionless or guaranteed to stay within both endpoints at arbitrary incoming velocities.

For a visual pass, reverse two onboarding steps quickly; change calendar lenses, then turn the wheel; on iOS open Font → back and switch Schedule → Deadline; on Mac switch Wide Page and navigate the slash submenus with arrows and Esc. Repeat with system Reduce Motion and the app preference separately. Finally compare document open/back, a pin flight and a badge pickup: these use their original motion.

[Apple: spring(duration:bounce:blendDuration:)](https://developer.apple.com/documentation/swiftui/animation/spring(duration:bounce:blendduration:)) · [WWDC: Animate with springs](https://developer.apple.com/videos/play/wwdc2023/10158/)
