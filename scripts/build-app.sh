#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

output=${LOOKOUT_OUTPUT_DIR:-dist}
plist=Resources/Info.plist
signing_identity=${APPLE_SIGNING_IDENTITY:--}
mkdir -p "$output"
temporary=$(mktemp -d "$output/.build-app.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
app="$temporary/Lookout.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Resources,Frameworks}

# The native SwiftPM builder looks for package resources at the root of an
# app bundle. Use the Apple build engine so Bundle.module finds Resources.
build_system=xcode
if [[ $(swift build --help) == *swiftbuild* ]]; then
    build_system=swiftbuild
fi
# Lookout runs on macOS 14 or newer, where the Swift 5.9 runtime is built in.
# KeyboardShortcuts targets older macOS releases and otherwise requests a
# Swift 5.6 compatibility archive that newer CLT lacks for Intel.
build=(swift build --disable-sandbox --build-system "$build_system" -c release
    -Xswiftc -runtime-compatibility-version -Xswiftc none)

# Build slices separately so Apple Command Line Tools with Swift Build suffice.
for arch in arm64 x86_64; do
    "${build[@]}" --arch "$arch" --product Lookout
    bin=$("${build[@]}" --arch "$arch" --show-bin-path)
    cp "$bin/Lookout" "$temporary/Lookout-$arch"
done
ditto "$bin/KeyboardShortcuts_KeyboardShortcuts.bundle" "$contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle"
cp ".build/checkouts/KeyboardShortcuts/license" "$contents/Resources/KeyboardShortcuts-LICENSE.txt"
lipo -create "$temporary"/Lookout-{arm64,x86_64} -output "$contents/MacOS/Lookout"

sparkle=".build/artifacts/lookout/Sparkle"
framework="$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
ditto "$framework" "$contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
cp "$plist" "$contents/Info.plist"
if [[ ${LOOKOUT_DEFAULT_PRERELEASE:-true} == false ]]; then
    plutil -replace LookoutDefaultPreRelease -bool NO "$contents/Info.plist"
fi

if [[ ${1:-} == --test-update ]]; then
    # The test bundle identifier isolates preferences and the publicly trusted signing identity stays the same.
    [[ ${2:-} =~ ^[1-9][0-9]*$ && ${3:-} =~ ^http://127\.0\.0\.1:[0-9]+/appcast\.xml$ ]]
    plutil -replace CFBundleIdentifier -string com.matthewjrallen.lookout.upgradetest "$contents/Info.plist"
    plutil -replace CFBundleVersion -string "$2" "$contents/Info.plist"
    plutil -replace SUFeedURL -string "$3" "$contents/Info.plist"
    plutil -insert NSAppTransportSecurity -xml '<dict><key>NSAllowsLocalNetworking</key><true/></dict>' "$contents/Info.plist"
elif [[ $# -ne 0 ]]; then
    echo "Usage: $0 [--test-update BUILD http://127.0.0.1:PORT/appcast.xml]" >&2
    exit 2
fi

swift scripts/draw-icons.swift "$temporary/artwork"
iconutil --convert icns --output "$contents/Resources/Lookout.icns" "$temporary/artwork/Lookout.iconset"
cp "$temporary"/artwork/Menu-*.pdf "$contents/Resources/"
plutil -lint "$contents/Info.plist"

sign=(codesign --force --sign "$signing_identity")
if [[ "$signing_identity" != '-' ]]; then sign+=(--timestamp --options runtime); fi
embedded="$contents/Frameworks/Sparkle.framework"
"${sign[@]}" "$embedded/Versions/Current/Autoupdate"
while IFS= read -r -d '' bundle; do "${sign[@]}" "$bundle"; done < <(
    find "$embedded/Versions" -depth -type d \( -name '*.app' -o -name '*.xpc' \) -print0
)
"${sign[@]}" "$embedded/Versions/Current"
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"

if [[ -e "$output/Lookout.app" ]]; then
    echo "Move the previous $output/Lookout.app before replacing it." >&2
    exit 1
fi
mv "$app" "$output/Lookout.app"
