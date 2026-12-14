# Releasing Lookout

Use macOS with Swift 6 or newer, Git, Python 3, and an authenticated GitHub CLI for `matthewjrallen/lookout`. Packaging uses Swift Build from Apple Command Line Tools when available, or full Xcode with earlier Swift toolchains, to locate KeyboardShortcuts resources inside the signed bundle. The scripts use Apple’s `lipo`, `codesign`, `hdiutil` and `iconutil`. Developer ID notarisation also requires `notarytool` and `stapler`.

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

### Before merge

Create a `release/<version>` branch for a planned release or a `hotfix/<version>` branch for a dedicated fix from current `origin/main`. Set the matching `CFBundleShortVersionString` and increment `CFBundleVersion`. Update the changelog, README and both versioned release notes. Run the tests, build the universal app and package a local DMG. Open a pull request against main and wait for the repository owner to review and merge it. The release tag, GitHub release and public Pages deployment belong to the post-merge phase.

### After merge with the original macOS Keychain identity

Use the approved merge commit SHA from GitHub. The release gate verifies that the commit is on main’s first-parent history, introduces the matching version and a higher build, and contains both notes files. Use a merge or squash commit that includes the version bump.

```sh
git fetch origin main --tags
scripts/verify-release-commit.sh <approved-merge-sha> v0.0.2
git tag -a v0.0.2 <approved-merge-sha> -m "Lookout 0.0.2"
git push origin refs/tags/v0.0.2
git switch --detach v0.0.2
LOOKOUT_OUTPUT_DIR=dist/production-0.0.2 scripts/stage-release.sh v0.0.2 prerelease
gh workflow run release.yml --ref main -f tag=v0.0.2 -f channel=prerelease -f mode=deploy
```

Use a fresh output directory for the first publication. The staging script tests, packages, signs and verifies the final assets before publishing through a draft. Keep the same directory, tag and channel when retrying. If the tag or immutable assets already exist, verify they match and resume from the failed step. `LOOKOUT_STAGE_ONLY=1` prepares a local snapshot for testing when the existing signing identity is available.

### GitHub Actions signing

The owner can enable automatic pre-releases with repository variable `LOOKOUT_AUTOMATIC_RELEASE=true` after provisioning the existing `LOOKOUT_SPARKLE_PRIVATE_KEY` in the protected `production` environment. A merged same-repository `release/<version>` pull request qualifies only when the branch version equals the version introduced by its approved main commit. The workflow uses that exact commit, creates the matching tag if necessary, and publishes a pre-release. Hotfix branches use the manual post-merge procedure above. Ordinary pull requests never meet these conditions. Restrict the production environment to main and require the appropriate reviewers. For manual CI signing, create the reviewed tag and dispatch **Publish Lookout** on main with `mode=publish`.

The `deploy` job uses only public verification material and the read-only GitHub Actions token. Verify the workflow’s final job passed and check the release, DMG and [appcast](https://matthewjrallen.github.io/lookout/appcast.xml). An earlier release cannot replace a newer deployment.

Use `stable` only with explicit approval. Sparkle receives the explicit `stable` or `prerelease` channel element for each release. Stable clients allow the stable channel, and pre-release clients allow both. Older notes, checksums and feed items are carried forward by the signed site snapshot. The release script publishes full DMGs with deltas disabled. The site includes the signed feed and versioned notes, the public EdDSA key and matching checksums.

References are the [Sparkle setup guide](https://sparkle-project.org/documentation/), [publishing guide](https://sparkle-project.org/documentation/publishing/) and [customisation guide](https://sparkle-project.org/documentation/customization/).

## GitHub Pages HTTPS redirects

The permanent feed URL is `https://matthewjrallen.github.io/lookout/appcast.xml`. GitHub Pages redirects it to the project’s dedicated domain at `https://lookout.matthewallen.me/appcast.xml`. The `lookout.matthewallen.me` CNAME in Cloudflare is DNS-only and points to `matthewjrallen.github.io`. Let GitHub manage the project’s TLS certificate and keep **Enforce HTTPS** enabled in the Lookout repository’s Pages settings. The verification job requires HTTPS throughout the redirect chain and checks the downloaded files against the signed release snapshot.

### Manual 0.5.0 pre-release after approval and merge

During 0.5.0 review the repository variable `LOOKOUT_AUTOMATIC_RELEASE` was absent. GitHub listed only the github-pages environment. Automatic publication requires the production environment and its signing secret. Unless these gates have since been provisioned, use the Keychain route. First confirm that the approved PR is merged, the tree is clean, no publication is running and the tag and release are absent. For existing assets use the recovery procedure above.

```sh
set -e
git fetch origin main --tags
pr=$(gh pr list --base main --head release/0.5.0 --state merged --json number --jq '.[0].number')
test -n "$pr"
sha=$(gh pr view "$pr" --json mergeCommit --jq '.mergeCommit.oid')
scripts/verify-release-commit.sh "$sha" v0.5.0
git tag -a v0.5.0 "$sha" -m "Lookout 0.5.0"
git push origin refs/tags/v0.5.0
git switch --detach v0.5.0
LOOKOUT_OUTPUT_DIR=dist/production-0.5.0 scripts/stage-release.sh v0.5.0 prerelease
gh workflow run release.yml --ref main -f tag=v0.5.0 -f channel=prerelease -f mode=deploy
gh run list --workflow release.yml --event workflow_dispatch --limit 3
```

Identify the new dispatch and run `gh run watch <run-id> --exit-status`. Check that the public verification job succeeded, inspect the HTTPS redirect and test upgrading a disposable 0.4.0 installation. Retain the same tag and immutable assets for recovery. Never substitute a review DMG.
