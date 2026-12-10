#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

output=${LOOKOUT_OUTPUT_DIR:-dist}
app="$output/Lookout.app"
info="$app/Contents/Info.plist"
if ! version=$(plutil -extract LookoutReleaseVersion raw "$info" 2>/dev/null); then
    version=$(plutil -extract CFBundleShortVersionString raw "$info")
fi
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.[1-9][0-9]*)?$ ]]
name="Lookout-$version.dmg"
[[ ! -e "$output/$name" ]] || { echo "Preserving existing $output/$name." >&2; exit 1; }

staging=$(mktemp -d "$output/.dmg.XXXXXX")
trap 'rm -rf "$staging"' EXIT
mkdir "$staging/volume"
codesign --verify --deep --strict "$app"
ditto "$app" "$staging/volume/Lookout.app"
ln -s /Applications "$staging/volume/Applications"
cp "docs/releases/$version.html" "$staging/volume/Release Notes.html"
hdiutil create -quiet -fs HFS+ -volname Lookout -srcfolder "$staging/volume" -format UDZO "$staging/$name"

if [[ -n ${APPLE_SIGNING_IDENTITY:-} ]]; then
    codesign --force --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$staging/$name"
    if [[ -n ${APPLE_NOTARY_PROFILE:-} ]]; then
        xcrun notarytool submit "$staging/$name" --keychain-profile "$APPLE_NOTARY_PROFILE" --wait
        xcrun stapler staple "$staging/$name"
        xcrun stapler validate "$staging/$name"
    fi
fi

hdiutil verify -quiet "$staging/$name"
(cd "$staging" && shasum -a 256 "$name" > SHA256SUMS.txt)
mv "$staging/$name" "$staging/SHA256SUMS.txt" "$output/"
