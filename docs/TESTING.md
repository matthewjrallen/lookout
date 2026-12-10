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

## 0.0.2 verification

The 24 default tests pass on Apple Silicon. They include the previous push-detection regressions, native FSEvents without a popover, debounce and dropped-event reconciliation, shared worktree fetches and filesystem events, nested detached submodules, pause and exclusion persistence after a directory move, periodic fallback, remote timeouts, retry and recovery, and local updates during a blocked fetch. Login registration and wake handling are exercised using test services and synthetic lifecycle events.

### Collection benchmark

Run `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkMonitoringCollections` on macOS. The harness creates collections with nested repositories, tracked source and documentation paths, excluded dependency and build trees, and a local bare remote. It records Git invocations through a wrapper, measures short idle CPU and resident memory samples in the Swift test process, and measures the longest interval between a nominal 16 ms main-actor heartbeat. These are single runs on the same Apple Silicon Mac running macOS 27.0.1. Times in the table are seconds.

| Repositories | Initial scan | Repeat scan | Local pass | Full refresh | File event to status | Git processes, local / full | Peak fetches | Idle CPU | RSS | Main-actor gap |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10 | 0.008 | 0.005 | 0.239 | 0.943 | 0.406 | 40 / 120 | 2 | 0.00% | 9.7 MiB | 21.0 ms |
| 50 | 0.028 | 0.025 | 0.948 | 3.831 | 0.598 | 200 / 600 | 2 | 0.00% | 28.7 MiB | 31.9 ms |
| 100 | 0.054 | 0.048 | 2.059 | 8.226 | 0.599 | 400 / 1,200 | 2 | 0.01% | 21.8 MiB | 31.9 ms |

On 0.0.1.1, the same 100-repository fixture took 0.042 s to scan initially, 0.035 s to rescan, 5.654 s for a warm local pass and 11.346 s for a full refresh. It used 900 Git processes for that full refresh and sampled 15.8 MiB RSS. The 0.0.2 initial pass adds Git layout validation and checks for concurrent tracking-ref updates. Both versions use four Git invocations per repository in the warm local fixture. At ten repositories the baseline detected the edit in 29.945 s through polling. The benchmark covers local bare remotes and a test process. WAN latency and packaged-app memory and UI timings vary.

### Hardware checks

The native tests do not simulate a MacBook lid close, a physical volume disconnect, switching Wi-Fi networks or logging out and back in. Use the packaged-app checklist above for these checks and to verify the Login Items registration end to end.

### Packaged app and upgrade

The local, ad-hoc signed DMG verified and mounted with the Applications shortcut and HTML release notes. The mounted app passed strict nested-signature verification, contained arm64 and x86_64 executables, and carried version 0.0.2, build 3 and the existing Sparkle trust settings. The archive matched its SHA-256 file.

A disposable loopback Sparkle feed signed with the existing EdDSA identity offered build 3. Stable mode hid the pre-release. Enabling pre-releases showed the signed notes and allowed the installer to replace build 2 and relaunch build 3. The app copies opened Settings at launch for this test. The monitored folder, remote interval, menu bar count preference and update settings survived. In the relaunched app, adding and removing a custom directory-name rule changed the fixture count from three to two and back to three. The live feed for the existing builds also passed archive, note and signature verification over the configured HTTPS redirect.
