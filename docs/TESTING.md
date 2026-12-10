# Testing Lookout

Run `scripts/test.sh` on macOS. The tests create temporary working repositories and bare remotes. They cover discovery and overlap, new and unavailable repositories, staged and unstaged file counts, unusual filenames and rename records, missing upstreams, noninteractive authentication failure, incoming and outgoing commits, divergence, stale fetch results, timeout cleanup, refresh coalescing, concurrency, attention counts and preference persistence.

The hotfix regression test runs the real monitor with a short local interval and temporary working and bare repositories. With no popover or manually triggered refresh, it checks that an external push clears outgoing commits and the attention count without fetching. It also covers dirty working trees, packed tracking refs, branch switching, external fetch and pull, and failed network checks.

## Packaged application

- Verify the DMG with `hdiutil verify` and the app with `codesign --verify --deep --strict`. Mount the DMG and check that it contains Lookout and the Applications shortcut. Confirm the app executable contains arm64 and x86_64 slices.
- Launch the copied app, check its menu bar item in light and dark appearances, and verify there's no permanent Dock icon. Open Settings from the popover and add only temporary fixture repositories for testing.
- Check first-launch, empty discovery, unavailable remote and clean states. Use a test repository with staged and unstaged changes and incoming and outgoing commits to check overlapping badges. Confirm the menu bar remains responsive during a slow refresh.

## Sparkle upgrade verification

Use disposable builds created with `scripts/build-app.sh --test-update BUILD http://127.0.0.1:PORT/appcast.xml` in separate output directories. The test builds use an isolated preference domain and the production EdDSA identity. Generate a separate signed feed with the official `generate_appcast` tool. Serve it on loopback only. The lower and higher builds must share the same test bundle identifier and chosen Apple signing identity.

1. Install the lower build in a writable test location. Change a preference and enable pre-releases.
2. Serve a higher build in `prerelease`. With the pre-release toggle off, a manual check should report no eligible update. Turn it on and repeat. Confirm Sparkle displays the higher build and signed notes.
3. Replace bytes in the served archive while keeping the signed feed unchanged. Confirm Sparkle rejects the download and the installed build stays unchanged.
4. Restore the exact signed archive, perform the update through Sparkle and confirm the higher build relaunches. Verify the test preferences survived.
5. Run the release workflow’s public verification job against the real release. Never use a test build or test feed as a release artifact.

## 0.0.1 verification

On Apple Silicon, 11 automated tests passed. The universal DMG mounted with a verified app bundle and an Applications shortcut, and the copied application launched. The build 1 test app found a repository in an isolated monitored folder. In the live Sparkle updater, stable-only mode excluded build 2, enabling pre-releases showed build 2 and its signed notes, and a one-byte modification to the DMG failed validation. Restoring the signed DMG let Sparkle install and relaunch build 2. The monitored folder, menu bar count preference and update preferences survived the upgrade. The test used a loopback feed and left the public version unchanged.

The popover content rendered in both light and dark appearances in an isolated window harness. The hosted macOS CI build, test and package job passed. The release’s DMG and SHA-256 file downloaded without authentication. The downloaded DMG matched the local release artifact and passed independent EdDSA and length verification. The signed appcast and notes, public key and checksum copy deployed successfully and matched the release snapshot over HTTPS. Public verification followed the configured GitHub Pages URL to the dedicated Lookout hostname, with HTTPS enforced throughout.
