#!/usr/bin/env bash
# Apple-hosted CI; does not depend on the owner's Mac. The caller may supply an existing
# simulator UDID and a persistent Xcode result-bundle path for the actual 3× PNGs.
set -euo pipefail
cd "$(dirname "$0")/../.."; ROOT="$PWD"; TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
UDID="${IOS_SIMULATOR_UDID:-}"
if [[ -z "$UDID" ]]; then
  UDID="$(xcrun simctl list devices available -j | python3 -c 'import json,sys,re; ds=json.load(sys.stdin)["devices"]; choices=[(tuple(map(int,re.findall(r"\d+",r.split("iOS-")[-1]))),x["state"]=="Booted",x["udid"]) for r,v in ds.items() if ".iOS-" in r for x in v if x.get("isAvailable") and x["name"].startswith("iPhone")]; print(max(choices)[2] if choices else "")')"
fi
[[ -n "$UDID" ]] || { echo "No available iPhone simulator" >&2; exit 1; }
cp "$ROOT/bench/iconse-native/ios/App.swift" "$ROOT/bench/iconse-native/ios/Tests.swift" "$ROOT/bench/iconse-native/ios/TabActivationTests.swift" "$TMP/"
cat > "$TMP/project.yml" <<YAML
name: IconSeProbe
options: {deploymentTarget: {iOS: "18.0"}}
packages:
  RoweCore: {path: "$ROOT/RoweApp/RoweCore"}
targets:
  IconSeProbe:
    type: application
    platform: iOS
    sources:
      - App.swift
      - "$ROOT/RoweApp/RoweIOS/DesignSystem/IOSTabIconPlayback.swift"
      - "$ROOT/RoweApp/RoweShared/Icons/RoweIcon.swift"
      - "$ROOT/RoweApp/RoweShared/Icons/RoweRuneIconCatalog.swift"
      - "$ROOT/RoweApp/RoweShared/Icons/RoweIconSe.swift"
      - {path: "$ROOT/RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle", type: folder, buildPhase: resources}
    dependencies: [{package: RoweCore}]
    settings:
      GENERATE_INFOPLIST_FILE: YES
      INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES
      INFOPLIST_KEY_UILaunchScreen_Generation: YES
      PRODUCT_BUNDLE_IDENTIFIER: me.traverses.rowe.iconse-probe
      SWIFT_VERSION: "6.0"
  IconSeProbeTests:
    type: bundle.unit-test
    platform: iOS
    sources: [Tests.swift, TabActivationTests.swift]
    dependencies: [{target: IconSeProbe}, {package: RoweCore}]
    settings:
      GENERATE_INFOPLIST_FILE: YES
      PRODUCT_BUNDLE_IDENTIFIER: me.traverses.rowe.iconse-probe.tests
      SWIFT_VERSION: "6.0"
schemes:
  IconSeProbe:
    build: {targets: {IconSeProbe: all}}
    test: {targets: [IconSeProbeTests]}
YAML
cd "$TMP"; xcodegen generate --spec project.yml
xcodebuild -project IconSeProbe.xcodeproj -scheme IconSeProbe -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath "$TMP/DerivedData" \
  -resultBundlePath "${IOS_ICONSE_RESULT_BUNDLE:-$TMP/IconSeProbe.xcresult}" test
