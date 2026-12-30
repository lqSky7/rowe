# Native iconSe in Rowe

This is an offline port of **selected icons from the published gallery**, not a lookalike symbol font, a website, or an embedded JavaScript runtime. The generator pins the gallery's `dist/iconse.js`, `catalog.json`, and complete third-party notices by Git blob ID. The deployed gh-pages tree `fd524a73b504240978382ebd218ea727467dd03c` and source tree `a4ed29200b2475d72eaded2e5bde13d5c01b26ad` share the identical distribution. Shipped geometry uses verified artwork and explicitly reviewed, owner-authorized exact **published** glyphs. The upstream README provides for redistributing still artwork of unverified underlying origin with full distribution notices: this integration does exactly that. Such entries retain `artwork.status = "unverified"` with no author claimed, and the reviewed exceptions are explicit, not an implicit permission for every new glyph. See `sources.json` for the actual artwork provenance (including Lucide/Tabler), authored motion, explicit semantic mappings, directional transforms, and gaps. Both apps include iconSe’s byte-identical distribution notices plus the separate MingCute notice and complete, byte-verified official Apache‑2.0 license.

## What ships

Each mapped glyph has its genuine 24-unit resting vector, plus any distinct 16/24/40 optical masters present upstream. Interacting controls use 85 samples of their actual iconSe timeline (60 frames/sec over 1.4 s). Noninteractive controls ship only the resting artwork. A directional control may rotate an explicitly named, verified directional glyph. There is no global "closest icon": unsupported or future user-picked names go to that exact Apple system symbol. In particular Home uses the released home, Pin uses the released pin, Settings uses the released settings, generic Search uses the released search, and Sync never becomes Repeat. The combined cloud-lock icon remains the exact native fallback because no equivalent was found. The extracted math token `lim` is not an icon.

Quartz draws native vector PDF pages. Each page contains independent black/black, white/black, black/white ink and surface probes, using the upstream compositor, stroke weights, transformations, masks and cuts. The renderer recovers foreground coverage and real pigment. Fixed highlights remain colored and negative space stays transparent on glass, photos and color backgrounds. Imperative UIKit/AppKit items receive adaptive template silhouettes; native controls own selected/disabled tint. Rendering is cached by optical master, orientation, physical size and sample. Rests are small separately-addressable PDFs; compressed (RFC1951) timeline pages are inflated only after an explicit interaction. No network, WebView, continuous scan, launch animation or per-row idle timer is used. Reduce Motion (system or Rowe), hidden scenes and suspended/offscreen tabs reset to rest without allocating playback work. New installs get iconSe; explicit SF Symbols and MingCute Fill preferences survive. Retired style IDs are migration inputs only.

## Interaction playback

All five iOS tab items have genuine authored timelines. Tap or reselect a tab to run only its selected image, in the same fixed, tinted 29.7pt viewport as rest. The extra clearance preserves the books' lift and pin's overshoot. Persistent SwiftUI controls use their real Button action or an explicit selection signal, not a separate tap gesture; the pack picker previews just one example at a time. Native system menus, unsupported symbols and static-only sources stay still. Disabling motion in Rowe or in the OS, removing the view or backgrounding restores rest; returning does not replay an old tap.

## Reproduce

1. Obtain `dist/` from the exact iconSe commit above. `prepare.py` rejects a different bundle, catalog or copyright notice. Do **not** substitute an unreviewed working copy/comparison library.
2. Install build-only dependencies separately from the app: Node 24, playwright-core 1.62.1, an offline Chromium executable (export validated with Chromium 140.0.7339.0), Python 3, PyMuPDF 1.26.6. NumPy/Pillow support the optional independent visual oracle. No downloaded tooling or JS is included in the app.
3. Run from repository root:

```sh
set -eu
B=RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle
python3 tools/iconse/prepare.py "$ICONSE_DIST"
CHROME_PATH="$CHROME_PATH" node tools/iconse/export.cjs "$ICONSE_DIST" "$B"
python3 tools/iconse/pack.py "$B"
python3 tools/iconse/verify.py
python3 tools/iconse/verify-tab-viewport.py
CHROME_PATH="$CHROME_PATH" node tools/iconse/reference.cjs "$ICONSE_DIST" /tmp/rowe-browser-oracle
python3 tools/iconse/compare-reference.py /tmp/rowe-browser-oracle
```

`frames/` (unpacked PDF intermediates) does not belong in the bundle. The retained filled MingCute catalog contains exactly the existing 197 vectors and even-odd flags, unchanged. Outside the icon system there is deliberately no change to mascot, theme colors, wallpaper, documents, badges or app icons.

## Native gate

`bash bench/iconse-native/run.sh` compiles the actual Swift 6 renderer, creates an Apple bundle and checks native Quartz/Compression decode for every alias and optical size including nonzero and final timeline frames. `bash bench/iconse-native/run-ios.sh` exercises the actual UIKit/tab-image bridges and SwiftUI ImageRenderer on an iPhone Simulator and attaches distinct 3× resting/moving screenshots to the XCTest result (set `IOS_ICONSE_RESULT_BUNDLE` to retain them). Run the full iOS XcodeGen + simulator/Release build, macOS install build, and inspect both **built** bundles for `RoweIconSe.bundle/{catalog.json,rest,motion,THIRD-PARTY.txt}`. Confirm a sidebar action/toggle, selection, dark/light tint, navigation and app/system Reduce Motion in each app. Browser/vector evidence does not substitute for Apple native QA.
