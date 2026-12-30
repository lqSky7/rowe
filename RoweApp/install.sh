#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_NAME="Rowe"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_DIR="/Applications"
BUILD_ONLY=false
APP_VERSION="${ROWE_VERSION:-}"
APP_BUILD="${ROWE_BUILD:-}"

for arg in "$@"; do
    case "$arg" in
        --build-only) BUILD_ONLY=true ;;
        --install-dir=*) INSTALL_DIR="${arg#*=}" ;;
        --version=*) APP_VERSION="${arg#*=}" ;;
        --build=*) APP_BUILD="${arg#*=}" ;;
        -h|--help)
            echo "Usage: ./install.sh [--build-only] [--install-dir=/Applications] [--version=X.Y.Z] [--build=N]"
            exit 0
            ;;
    esac
done

if [[ -z "$APP_VERSION" ]]; then
    if [[ -f "$SCRIPT_DIR/RoweIOS/Info.plist" ]]; then
        APP_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$SCRIPT_DIR/RoweIOS/Info.plist" 2>/dev/null || echo "1.0.0")"
    elif [[ -f "$SCRIPT_DIR/RoweMacOS/App/Info.plist" ]]; then
        APP_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$SCRIPT_DIR/RoweMacOS/App/Info.plist" 2>/dev/null || echo "1.0.0")"
    else
        APP_VERSION="1.0.0"
    fi
fi

if [[ -z "$APP_BUILD" ]]; then
    if [[ -f "$SCRIPT_DIR/RoweIOS/Info.plist" ]]; then
        APP_BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$SCRIPT_DIR/RoweIOS/Info.plist" 2>/dev/null || echo "1")"
    elif [[ -f "$SCRIPT_DIR/RoweMacOS/App/Info.plist" ]]; then
        APP_BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$SCRIPT_DIR/RoweMacOS/App/Info.plist" 2>/dev/null || echo "1")"
    else
        APP_BUILD="1"
    fi
fi

# Select an SDK that works cleanly with the active Swift toolchain.
# CommandLineTools on macOS 27 ships MacOSX26.x SDK alongside MacOSX27.x without Xcode's SwiftUIMacros plugin.
select_sdk() {
    if [[ -n "${ROWE_SDK:-}" && -d "$ROWE_SDK" ]]; then
        echo "$ROWE_SDK"
        return
    fi

    local default_sdk
    default_sdk="$(xcrun --sdk macosx --show-sdk-path)"
    local dev_dir
    dev_dir="$(xcode-select -p)"

    if [[ "$dev_dir" == *"/CommandLineTools"* ]]; then
        local sdk26
        sdk26="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -n 1 || true)"
        if [[ -n "$sdk26" && -d "$sdk26" ]]; then
            echo "$sdk26"
            return
        fi
    fi

    echo "$default_sdk"
}

/bin/bash "$SCRIPT_DIR/performance-gate.sh"
SDK="$(select_sdk)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

echo "==> Building $APP_NAME ($TARGET)"
echo "    SDK: $SDK"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/core" \
         "$APP_BUNDLE/Contents/MacOS" \
         "$APP_BUNDLE/Contents/Frameworks" \
         "$APP_BUNDLE/Contents/Resources"

CORE_SOURCES=()
while IFS= read -r file; do
    CORE_SOURCES+=("$file")
done < <(find "$SCRIPT_DIR/RoweCore/Sources" -name '*.swift' | sort)

APP_SOURCES=()
while IFS= read -r file; do
    APP_SOURCES+=("$file")
done < <(find "$SCRIPT_DIR/RoweMacOS" "$SCRIPT_DIR/RoweShared" -name '*.swift' | sort)

echo "==> Compiling RoweCore (${#CORE_SOURCES[@]} files)..."
swiftc \
    -parse-as-library \
    -O \
    -whole-module-optimization \
    -swift-version 6 \
    -target "$TARGET" \
    -sdk "$SDK" \
    -module-name RoweCore \
    -emit-module \
    -emit-module-path "$BUILD_DIR/core/RoweCore.swiftmodule" \
    -emit-library \
    -lsqlite3 \
    -Xlinker -dead_strip \
    -Xlinker -install_name -Xlinker "@rpath/libRoweCore.dylib" \
    -o "$BUILD_DIR/core/libRoweCore.dylib" \
    "${CORE_SOURCES[@]}"

echo "==> Testing document transitions in an offscreen macOS window..."
ROWE_SDK="$SDK" /bin/bash "$SCRIPT_DIR/Tests/run_document_transitions.sh"

echo "==> Compiling RoweMacOS (${#APP_SOURCES[@]} files)..."
swiftc \
    -parse-as-library \
    -O \
    -whole-module-optimization \
    -swift-version 6 \
    -target "$TARGET" \
    -sdk "$SDK" \
    -module-name Rowe \
    -I "$BUILD_DIR/core" \
    -L "$BUILD_DIR/core" \
    -lRoweCore \
    -framework SwiftUI \
    -framework AppKit \
    -framework Metal \
    -framework MetalKit \
    -framework QuartzCore \
    -framework UniformTypeIdentifiers \
    -framework AVFoundation \
    -framework CoreImage \
    -framework Photos \
    -Xlinker -dead_strip \
    -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    "${APP_SOURCES[@]}"

cp "$BUILD_DIR/core/libRoweCore.dylib" "$APP_BUNDLE/Contents/Frameworks/libRoweCore.dylib"

# Compile Icon Composer .icon bundle via actool into Assets.car when Xcode is available,
# and generate AppIcon.icns fallback from the new Obsidian architectural colonnade mark.
echo "==> Generating AppIcon.icns & bundling Icon Composer .icon assets..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

cat > "$BUILD_DIR/gen_icon.swift" <<'SWIFT'
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]

func renderIcon(px: Int, to path: String) {
    let size = CGFloat(px)
    guard let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return }

    // Flip to top-left origin so normalized SVG coordinates map directly
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: 1, y: -1)

    let inset = size * 0.08
    let box = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = box.width * 0.225
    let squircle = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Classic Obsidian gradient background
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let colors = [
        CGColor(red: 0.145, green: 0.153, blue: 0.173, alpha: 1),
        CGColor(red: 0.047, green: 0.051, blue: 0.063, alpha: 1)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY), options: [])
    }
    ctx.restoreGState()

    // Specular glass edge rim
    let innerBox = box.insetBy(dx: box.width * 0.025, dy: box.width * 0.025)
    let innerSquircle = CGPath(roundedRect: innerBox, cornerWidth: radius * 0.92, cornerHeight: radius * 0.92, transform: nil)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.addPath(innerSquircle)
    ctx.strokePath()

    // Draw exact geometric Rowe architectural colonnade mark
    let pad = box.width * 0.205
    let inner = box.insetBy(dx: pad, dy: pad)
    let s = min(inner.width, inner.height)
    let ox = inner.midX - s / 2.0
    let oy = inner.midY - s / 2.0
    func pt(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: ox + u * s, y: oy + v * s) }

    let c1T: CGFloat = 0.172, c1B: CGFloat = 0.258, c1XL: CGFloat = 0.135, c1R: CGFloat = 0.082
    let c2T: CGFloat = 0.294, c2B: CGFloat = 0.379, c2XL: CGFloat = 0.213, c2R: CGFloat = 0.082
    let chYTop: CGFloat = 0.4255, chYBeak: CGFloat = 0.5000
    let chWCap: CGFloat = 0.1348, chWShaft: CGFloat = 0.0426, chR: CGFloat = 0.0426
    let chXRs: [CGFloat] = [0.9716, 0.8014, 0.6312, 0.4610]

    let glyph = CGMutablePath()
    glyph.move(to: pt(0, 0))
    glyph.addLine(to: pt(1, 0))
    glyph.addLine(to: pt(1, c1T))
    glyph.addLine(to: pt(c1XL, c1T))
    glyph.addLine(to: pt(c1XL, c1B - c1R))
    glyph.addArc(center: pt(c1XL + c1R, c1B - c1R), radius: c1R * s, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
    glyph.addLine(to: pt(1, c1B))
    glyph.addLine(to: pt(1, c2T))
    glyph.addLine(to: pt(c2XL, c2T))
    glyph.addLine(to: pt(c2XL, c2B - c2R))
    glyph.addArc(center: pt(c2XL + c2R, c2B - c2R), radius: c2R * s, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
    glyph.addLine(to: pt(1, c2B))
    glyph.addLine(to: pt(1, 1))
    for xR in chXRs {
        let xL = xR - chWCap
        let xSL = xR - chWShaft
        glyph.addLine(to: pt(xR, 1))
        glyph.addLine(to: pt(xR, chYTop + chR))
        glyph.addArc(center: pt(xR - chR, chYTop + chR), radius: chR * s, startAngle: 0, endAngle: -.pi / 2, clockwise: true)
        glyph.addLine(to: pt(xL, chYTop))
        glyph.addLine(to: pt(xL, chYBeak))
        glyph.addLine(to: pt(xSL - chR, chYBeak))
        glyph.addArc(center: pt(xSL - chR, chYBeak + chR), radius: chR * s, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        glyph.addLine(to: pt(xSL, 1))
    }
    glyph.addLine(to: pt(0, 1))
    glyph.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.015), blur: size * 0.03, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.addPath(glyph)
    ctx.fillPath()
    ctx.restoreGState()

    if let cgImg = ctx.makeImage() {
        let rep = NSBitmapImageRep(cgImage: cgImg)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}

let specs: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]

var body = Data()
for (osType, px) in specs {
    let pngPath = "\(outDir)/\(osType)_\(px).png"
    renderIcon(px: px, to: pngPath)
    if let pngData = try? Data(contentsOf: URL(fileURLWithPath: pngPath)) {
        body.append(contentsOf: osType.utf8)
        var chunkLen = UInt32(8 + pngData.count).bigEndian
        body.append(Data(bytes: &chunkLen, count: 4))
        body.append(pngData)
    }
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)
try icns.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
SWIFT

swiftc -sdk "$SDK" -target "$TARGET" -framework AppKit -framework CoreGraphics "$BUILD_DIR/gen_icon.swift" -o "$BUILD_DIR/gen_icon"
"$BUILD_DIR/gen_icon" "$ICONSET_DIR" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Compile Icon Composer Rowe.icon into Assets.car via actool if Xcode's actool is available
ACTOOL_BIN="$(xcrun -f actool 2>/dev/null || true)"
if [[ -z "$ACTOOL_BIN" ]]; then
    for xcode_dev in /Applications/Xcode*.app/Contents/Developer; do
        if [[ -x "$xcode_dev/usr/bin/actool" ]]; then
            ACTOOL_BIN="$xcode_dev/usr/bin/actool"
            break
        fi
    done
fi

if [[ -n "$ACTOOL_BIN" && -d "$SCRIPT_DIR/RoweMacOS/Resources/Rowe.icon" ]]; then
    echo "==> Compiling Rowe.icon via actool into Assets.car..."
    "$ACTOOL_BIN" \
        "$SCRIPT_DIR/RoweMacOS/Resources/Rowe.icon" \
        --compile "$APP_BUNDLE/Contents/Resources" \
        --output-format human-readable-text \
        --notices --warnings --errors \
        --output-partial-info-plist "$BUILD_DIR/icon-info.plist" \
        --app-icon Rowe \
        --include-all-app-icons \
        --optimization space \
        --enable-on-demand-resources NO \
        --development-region en \
        --target-device mac \
        --minimum-deployment-target 15.0 \
        --platform macosx || true
fi

for icon_bundle in Rowe.icon RoweIvory.icon RoweBlush.icon RoweSlate.icon RoweLegacy.icon; do
    if [[ -d "$SCRIPT_DIR/RoweMacOS/Resources/$icon_bundle" ]]; then
        cp -R "$SCRIPT_DIR/RoweMacOS/Resources/$icon_bundle" "$APP_BUNDLE/Contents/Resources/$icon_bundle"
    fi
done

if [[ -d "$SCRIPT_DIR/RoweMacOS/Resources/Wallpapers" ]]; then
    cp -R "$SCRIPT_DIR/RoweMacOS/Resources/Wallpapers" "$APP_BUNDLE/Contents/Resources/Wallpapers"
fi

# Keep the exact same offline iconSe vectors, manifest and notices as the iOS target.
cp -R "$SCRIPT_DIR/RoweShared/Icons/Assets/RoweIconSe.bundle" "$APP_BUNDLE/Contents/Resources/"

if [[ -d "$SCRIPT_DIR/RoweMacOS/Resources/OnboardingPreviews" ]]; then
    cp -R "$SCRIPT_DIR/RoweMacOS/Resources/OnboardingPreviews" "$APP_BUNDLE/Contents/Resources/OnboardingPreviews"
fi

if [[ -d "$SCRIPT_DIR/RoweMacOS/Resources/Shaders" ]]; then
    cp -R "$SCRIPT_DIR/RoweMacOS/Resources/Shaders" "$APP_BUNDLE/Contents/Resources/Shaders"
    if xcrun -f metal >/dev/null 2>&1; then
        echo "==> Compiling Metal shaders into default.metallib..."
        AIR_FILES=()
        for metal_file in "$SCRIPT_DIR/RoweMacOS/Resources/Shaders"/*.metal; do
            [[ -f "$metal_file" ]] || continue
            air_out="$BUILD_DIR/$(basename "$metal_file" .metal).air"
            if xcrun metal -target "air64-apple-macosx15.0" -isysroot "$SDK" -F "$SDK/System/Library/Frameworks" -c "$metal_file" -o "$air_out"; then
                AIR_FILES+=("$air_out")
            fi
        done
        if [[ ${#AIR_FILES[@]} -gt 0 ]]; then
            xcrun metallib "${AIR_FILES[@]}" -o "$APP_BUNDLE/Contents/Resources/default.metallib"
        fi
    fi
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Rowe</string>
    <key>CFBundleExecutable</key>
    <string>Rowe</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>Rowe</string>
    <key>CFBundleIdentifier</key>
    <string>com.rowe.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Rowe</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Rowe displays your Apple Calendar events in the Calendar tab.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Rowe uses the microphone to record voice note blocks inside your documents.</string>
    <key>NSCameraUsageDescription</key>
    <string>Rowe uses the camera to capture photos directly into your Pinboard.</string>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>Rowe uses your photo library to attach photos to your Pinboard and documents.</string>
    <key>NSHumanReadableCopyright</key>
    <string>Rowe Personal Workspace</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> Stripping local symbols from binaries..."
strip -x "$APP_BUNDLE/Contents/Frameworks/libRoweCore.dylib"
strip -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Signing $APP_NAME.app (ad-hoc)..."
codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/libRoweCore.dylib"
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ "$BUILD_ONLY" == true ]]; then
    exit 0
fi

TARGET_APP="$INSTALL_DIR/$APP_NAME.app"
echo "==> Installing to $TARGET_APP..."

if [[ -w "$INSTALL_DIR" ]]; then
    rm -rf "$TARGET_APP"
    cp -R "$APP_BUNDLE" "$TARGET_APP"
else
    echo "    Requires administrator permission for $INSTALL_DIR"
    sudo rm -rf "$TARGET_APP"
    sudo cp -R "$APP_BUNDLE" "$TARGET_APP"
fi

echo "==> Installed successfully! Launch with: open \"$TARGET_APP\""
