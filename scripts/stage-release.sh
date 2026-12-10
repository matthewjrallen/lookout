#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

tag=${1:?Pass the release tag}
channel=${2:-prerelease}
[[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.[1-9][0-9]*)?$ ]]
[[ "$channel" == prerelease || "$channel" == stable ]]
version=${tag#v}
repo=matthewjrallen/lookout
bundle=com.matthewjrallen.lookout
feed=https://matthewjrallen.github.io/lookout/appcast.xml
project_plist=Resources/Info.plist
build=$(plutil -extract CFBundleVersion raw "$project_plist")
public_key=$(plutil -extract SUPublicEDKey raw "$project_plist")
bundle_version=$(plutil -extract CFBundleShortVersionString raw "$project_plist")
release_version() {
    local version
    if ! version=$(plutil -extract LookoutReleaseVersion raw "$1" 2>/dev/null); then
        version=$(plutil -extract CFBundleShortVersionString raw "$1") || return
    fi
    printf '%s\n' "$version"
}
[[ "$version" == "$(release_version "$project_plist")" ]]
[[ "$bundle_version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
[[ "$version" == "$bundle_version" || "${version%.*}" == "$bundle_version" ]]
[[ "$build" =~ ^[1-9][0-9]*$ ]]
if [[ ${LOOKOUT_STAGE_ONLY:-} != 1 ]]; then
    [[ "$(git rev-parse "$tag^{commit}")" == "$(git rev-parse HEAD)" ]]
    git diff --quiet HEAD --
    [[ -z "$(git ls-files --others --exclude-standard)" ]]
    scripts/verify-release-commit.sh HEAD "$tag"
fi

output=${LOOKOUT_OUTPUT_DIR:-dist}
mkdir -p "$output"
output=$(cd "$output" && pwd)
export LOOKOUT_OUTPUT_DIR="$output"
name="Lookout-$version"
archive="$output/$name.dmg"
snapshot=Lookout-update-site.tar.gz
site="$output/pages"
sparkle="$PWD/.build/artifacts/lookout/Sparkle/bin"
notes="docs/releases/$version"
[[ -s "$notes.md" && -s "$notes.html" ]]
work=$(mktemp -d "$output/.release.XXXXXX")
trap 'rm -rf "$work"' EXIT

release() { gh release "$@" --repo "$repo"; }

if release view "$tag" --json isDraft,isPrerelease > "$work/current.json"; then
    published=$(python3 -c 'import json,sys; print(not json.load(sys.stdin)["isDraft"])' < "$work/current.json")
    current_channel=$(python3 -c 'import json,sys; print("prerelease" if json.load(sys.stdin)["isPrerelease"] else "stable")' < "$work/current.json")
    [[ "$current_channel" == "$channel" ]]
else
    published=False
    : > "$work/current.json"
fi

previous=$(release list --exclude-drafts --limit 1000 --json tagName | python3 -c '
import json, re, sys
tags = [item["tagName"] for item in json.load(sys.stdin)
        if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+(?:\.[1-9][0-9]*)?", item["tagName"])]
key = lambda tag: tuple(map(int, tag[1:].split(".")))
latest = max(tags, key=key, default="")
if latest and key(latest) > key(sys.argv[1]):
    raise SystemExit("Cannot deploy a feed older than the latest published release.")
print(latest)
' "$tag")

swift package --disable-sandbox resolve
scripts/test.sh
sign() {
    if [[ -n ${LOOKOUT_SPARKLE_PRIVATE_KEY:-} ]]; then
        printf '%s\n' "$LOOKOUT_SPARKLE_PRIVATE_KEY" | "$sparkle/$1" --ed-key-file - "${@:2}"
    else
        "$sparkle/$1" --account "$bundle" "${@:2}"
    fi
}

# Verify the configured identity against the app’s trust anchor before signing its assets.
if [[ -n ${LOOKOUT_SPARKLE_PRIVATE_KEY:-} ]]; then
    printf 'Lookout Sparkle signing identity check\n' > "$work/key-check"
    signature=$(sign sign_update -p "$work/key-check")
    swift scripts/verify-signature.swift "$public_key" "$signature" "$work/key-check"
else
    [[ "$("$sparkle/generate_keys" --account "$bundle" -p)" == "$public_key" ]]
fi

download_asset() {
    release download "$1" --pattern "$2" --dir "$3" --skip-existing
}

# Always prefer any existing release asset. A retry never changes its bytes.
remote_archive=false
if [[ -s "$work/current.json" ]]; then
    if download_asset "$tag" "$name.dmg" "$work"; then
        remote_archive=true
        if [[ -f "$archive" ]]; then cmp "$archive" "$work/$name.dmg"; else cp "$work/$name.dmg" "$archive"; fi
    elif [[ "$published" == True ]]; then
        echo "Published DMG is unavailable." >&2
        exit 1
    fi
fi
if [[ ${LOOKOUT_STAGE_ONLY:-} != 1 && "$remote_archive" == false ]]; then
    commit=$(git rev-parse HEAD)
    if [[ -e "$archive" || -e "$output/Lookout.app" ]]; then
        if [[ ! -f "$output/.release-commit" || "$(cat "$output/.release-commit")" != "$commit" ]]; then
            echo "Choose a fresh output directory for production packaging from the reviewed commit." >&2
            exit 1
        fi
    else
        printf '%s\n' "$commit" > "$output/.release-commit"
    fi
fi
if [[ ! -f "$archive" ]]; then
    if [[ ! -e "$output/Lookout.app" ]]; then
        if [[ "$channel" == stable ]]; then
            LOOKOUT_DEFAULT_PRERELEASE=false scripts/build-app.sh
        else
            scripts/build-app.sh
        fi
    fi
    scripts/package-dmg.sh
fi
(cd "$output" && shasum -a 256 "$name.dmg" > "$work/SHA256SUMS.txt")
mv "$work/SHA256SUMS.txt" "$output/SHA256SUMS.txt"

mount="$work/mount"
mkdir "$mount"
cp "$archive" "$work/inspection.dmg"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$work/inspection.dmg"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$work"' EXIT
app="$mount/Lookout.app"
info="$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
archs=" $(lipo -archs "$app/Contents/MacOS/Lookout") "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]]
[[ "$(readlink "$mount/Applications")" == /Applications ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$bundle" ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$bundle_version" ]]
[[ "$(release_version "$info")" == "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$info")" == "$build" ]]
[[ "$(plutil -extract SUPublicEDKey raw "$info")" == "$public_key" ]]
[[ "$(plutil -extract SUFeedURL raw "$info")" == "$feed" ]]
[[ "$(plutil -extract SURequireSignedFeed raw "$info")" == true ]]
[[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$info")" == true ]]
default_channel=prerelease
if [[ "$(plutil -extract LookoutDefaultPreRelease raw "$info")" == false ]]; then default_channel=stable; fi
[[ "$default_channel" == "$channel" ]]
hdiutil detach -quiet "$mount"

mkdir "$work/site" "$work/updates" "$work/prior" "$work/downloads"
if [[ -n "$previous" ]]; then
    download_asset "$previous" "$snapshot" "$work/prior"
    tar -xzf "$work/prior/$snapshot" -C "$work/site"
    sign sign_update --verify "$work/site/appcast.xml"
fi

if [[ "$published" == True ]]; then
    cp "$work/prior/$snapshot" "$work/$snapshot"
else
    if [[ -s "$work/current.json" ]] && download_asset "$tag" "$snapshot" "$work"; then
        tar -xzf "$work/$snapshot" -C "$work/site"
    else
        if [[ -n "$previous" ]]; then cp "$work/site/appcast.xml" "$work/updates/"; fi
        cp "$archive" "$work/updates/$name.dmg"
        cp "$notes.html" "$work/updates/$name.html"
        sign generate_appcast --maximum-versions 0 --maximum-deltas 0 --channel "$channel" \
            --download-url-prefix "https://github.com/$repo/releases/download/$tag/" \
            --release-notes-url-prefix "https://matthewjrallen.github.io/lookout/" --versions "$build" "$work/updates"
        if [[ "$version" != "$bundle_version" ]]; then
            python3 scripts/set-appcast-version.py "$work/updates/appcast.xml" "$build" "$version"
            sign sign_update "$work/updates/appcast.xml"
        fi
        cp "$work/updates/appcast.xml" "$work/updates/$name.html" "$work/site/"
        cp "$output/SHA256SUMS.txt" "$work/site/$name-SHA256SUMS.txt"
        printf '%s\n' "$public_key" > "$work/site/lookout-ed25519.pub"
        touch "$work/site/.nojekyll"
        tar -czf "$work/$snapshot" -C "$work/site" .
    fi
fi

sign sign_update --verify "$work/site/appcast.xml"
python3 scripts/verify-feed.py --site "$work/site" --key "$public_key" --version "$version" \
    --build "$build" --channel "$channel" --archive "$archive"

if [[ ${LOOKOUT_STAGE_ONLY:-} != 1 && "$published" != True ]]; then
    if [[ ! -s "$work/current.json" ]]; then
        args=(--draft --verify-tag --title "Lookout $version" --notes-file "$notes.md")
        if [[ "$channel" == prerelease ]]; then args+=(--prerelease); fi
        release create "$tag" "${args[@]}"
    fi
    for asset in "$archive" "$output/SHA256SUMS.txt" "$work/$snapshot"; do
        asset_name=$(basename "$asset")
        if release view "$tag" --json assets --jq '.assets[].name' | grep -Fxq "$asset_name"; then
            download_asset "$tag" "$asset_name" "$work/downloads"
            cmp "$asset" "$work/downloads/$asset_name"
        else
            release upload "$tag" "$asset"
        fi
    done
    release edit "$tag" --draft=false
fi

mkdir -p "$site"
ditto "$work/site" "$site"
cp "$work/$snapshot" "$output/$snapshot"
