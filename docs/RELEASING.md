# Releasing Lookout

Use macOS with Swift 6 or newer, Apple Command Line Tools or Xcode, Git, Python 3, and an authenticated GitHub CLI for `matthewjrallen/lookout`. The scripts use Apple’s `lipo`, `codesign`, `hdiutil` and `iconutil`. Developer ID notarisation also requires `notarytool` and `stapler`.

## Build and test

```sh
scripts/test.sh
scripts/build-app.sh
scripts/package-dmg.sh
```

The outputs are `dist/Lookout.app`, `dist/Lookout-<version>.dmg`, and `dist/SHA256SUMS.txt`. Choose an empty build directory with `LOOKOUT_OUTPUT_DIR` to rebuild. Packaging preserves an existing final DMG.

To sign and notarise locally, set `APPLE_SIGNING_IDENTITY` to a valid Developer ID Application identity and `APPLE_NOTARY_PROFILE` to the name of a Keychain profile set up with `xcrun notarytool store-credentials`. Where configured, the application and nested code are signed with hardened runtime, then the DMG is signed, notarised and stapled before hashing or Sparkle signing. An ad-hoc preview uses Sparkle’s EdDSA signature for update authenticity. Document that preview’s Gatekeeper behaviour in its release notes.

For a four-component hotfix such as 0.0.1.1, keep the three-component base in `CFBundleShortVersionString` and set `LookoutReleaseVersion` to the full hotfix version. Use the full version for the tag, DMG and Sparkle display metadata. The release script updates the generated appcast display metadata and re-signs the feed. Sparkle uses the incremented `CFBundleVersion` to order updates. Remove the hotfix override for the next three-component release.

## Signing identity and recovery

Lookout uses the Keychain account `com.matthewjrallen.lookout` in Sparkle’s official signing tools. Its public verification key is in [Resources/Info.plist](../Resources/Info.plist). Verify the existing account with `generate_keys --account com.matthewjrallen.lookout -p`. The tools are under `.build/artifacts/lookout/Sparkle/bin` after dependency resolution.

Keep an offline backup of the original identity. On a trusted Mac, mount an encrypted removable volume or encrypted disk image with a separately stored passphrase, set `umask 077`, and export directly to that mounted volume using `generate_keys --account com.matthewjrallen.lookout -x /Volumes/LookoutBackup/signing-seed`. Unmount it when finished. To recover on a trusted replacement Mac, import with `-f` under the same account and compare `-p` with the committed public key before signing anything. Keep the export out of this repository, shell output, CI artifacts and GitHub Pages. Generate a key only at initial provisioning, or during a separately planned rotation.

## Publish and deploy

1. Set `CFBundleShortVersionString` and a strictly increasing positive integer `CFBundleVersion` in [Resources/Info.plist](../Resources/Info.plist). Update the changelog, README and versioned Markdown and HTML notes in `docs/releases/`. Run the tests in [TESTING.md](TESTING.md).
2. Submit the changes through a pull request. After review and merge, create and push the matching tag from the exact reviewed commit on main.
3. For Keychain signing, check out the tagged commit and run `scripts/stage-release.sh v0.0.1 prerelease`. The script runs tests, packages as needed, generates and signs the appcast and notes, validates the bundle and archive, and publishes the verified assets through a draft. Retry with the same tag and channel to reuse existing asset bytes. Use `LOOKOUT_STAGE_ONLY=1` to prepare locally before merge without tagging or publishing.
4. Dispatch the **Publish Lookout** workflow on `main` with the same tag and channel and `mode=deploy`. It verifies the release’s existing snapshot, deploys it to GitHub Pages and verifies the public HTTPS resources without a release credential. Keep older stable entries in every new feed.
5. Confirm the workflow’s verification job passed. Check the release, DMG and [appcast](https://matthewjrallen.github.io/lookout/appcast.xml). A publish retry must reuse any previously published DMG. An earlier tag cannot replace the site of a newer release.

If the repository owner has provisioned the existing private key as the encrypted secret `LOOKOUT_SPARKLE_PRIVATE_KEY` in the protected `production` Actions environment, `mode=publish` builds, signs, publishes and deploys in one run. Protect that environment with appropriate reviewers and branch restrictions. Optional Apple CI credentials are configured in [release.yml](../.github/workflows/release.yml). The `deploy` path uses only public verification material and the read-only GitHub Actions token.

Use `stable` only with explicit approval. Sparkle receives the explicit `stable` or `prerelease` channel element for each release. Stable clients allow the stable channel, and pre-release clients allow both. Older notes, checksums and feed items are carried forward by the signed site snapshot. Deltas are disabled for 0.0.1. The site includes the signed feed and versioned notes, the public EdDSA key and matching checksums.

References are the [Sparkle setup guide](https://sparkle-project.org/documentation/), [publishing guide](https://sparkle-project.org/documentation/publishing/) and [customisation guide](https://sparkle-project.org/documentation/customization/).

## GitHub Pages HTTPS redirects

The permanent feed URL is `https://matthewjrallen.github.io/lookout/appcast.xml`. GitHub Pages redirects it to the project’s dedicated domain at `https://lookout.matthewallen.me/appcast.xml`. The `lookout.matthewallen.me` CNAME in Cloudflare is DNS-only and points to `matthewjrallen.github.io`. Let GitHub manage the project’s TLS certificate and keep **Enforce HTTPS** enabled in the Lookout repository’s Pages settings. The verification job requires HTTPS throughout the redirect chain and checks the downloaded files against the signed release snapshot.
