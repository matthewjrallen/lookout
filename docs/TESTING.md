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

## Developer workflow in 0.1.0

The workflow tests use temporary repositories, isolated defaults suites and synthetic application bundles. They cover remote URL sanitisation and fallback, search and overlapping filters, the most specific monitored folder, favourite identity after a move, group persistence, visibility overrides and per-terminal launch arguments for paths with spaces, Unicode and reserved characters.

For an interactive launch check, use a disposable Lookout build and Git repository with a directory such as `München project + tools`.

- In Developer Tools, check the installed app names and icons. Select an alternate editor and terminal, relaunch Lookout, and confirm the choices persisted. Rename or remove a disposable custom app to check how the selection recovers. Check an unsupported app in **Other…** and restore the defaults.
- Open the repository in Finder, the selected editor and each available terminal. Run `pwd` or inspect the terminal process’s working directory. Repeat with the terminal already running. For a separate worktree, check the working-tree root instead of the shared Git directory.
- Record a Hyperkey shortcut, switch to another app and press it twice. Check that the existing popover opens and focuses the search field, then closes. Use the arrow keys across filters and collapsed groups. Confirm Return, Command–Return and Option–Return match the row actions, and Esc clears search and then closes the popover.
- Verify copied values in a disposable pasteboard or text window. Check an upstream remote, an origin fallback and an ambiguous remote menu. Inspect the About window and verify KeyboardShortcuts resources and the MIT licence in the bundle.
- For a disposable signed Sparkle upgrade, select non-default developer tools in the lower build and confirm those choices survive installation and relaunch in the higher build.

### Developer list and monitoring performance

Run `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkDeveloperList` to measure list operations. The table reports median milliseconds across 30 in-memory projections per operation on Apple Silicon macOS 27.0.1. Search and filters include the resulting grouping and sort. The harness excludes window presentation and drawing.

| Repositories | Full list | Search | Filter | Activity sort |
| ---: | ---: | ---: | ---: | ---: |
| 10 | 0.074 | 0.093 | 0.045 | 0.058 |
| 50 | 0.355 | 0.467 | 0.256 | 0.492 |
| 100 | 0.671 | 0.810 | 0.460 | 0.457 |
| 500 | 3.328 | 4.052 | 2.459 | 2.557 |

The monitoring benchmark passed separately with peak fetch concurrency of two. The 100-repository local pass took 2.091 s and used 400 Git processes, compared with 2.059 s and 400 processes in the recorded 0.0.2 run. The 0.1.0 full refresh took 9.347 s versus 8.226 s. The first refresh includes one HEAD timestamp lookup per repository. At 10 / 50 / 100 repositories the monitoring harness sampled 18.5 / 16.9 / 48.4 MiB RSS and 0.00% / 0.01% / 0.01% idle CPU. These figures describe the test process and local bare remotes. Packaged-app drawing time and memory may differ.

### Native Settings and upgrade

The native Developer Tools pickers displayed the installed VS Code, Apple Terminal, Ghostty and Rex icons and exposed their selected values to accessibility. The application chooser rejected an unsupported app with an explanation and kept the previous choice. Restore Defaults returned to Apple Terminal. Native folder-open events started Terminal, Ghostty and Rex shells in temporary repository paths containing spaces, a plus sign and Unicode.

A signed loopback Sparkle feed offered a disposable build 5. The stable channel excluded it. Enabling pre-releases showed the signed notes, and Sparkle installed the update and relaunched. The selected Rex terminal and recorded Control–Option–Shift–Command–L shortcut survived the upgrade. The review DMG’s checksum, mounted app signature, release notes and Applications shortcut verified. Both executable slices target macOS 14.0. The review package uses ad-hoc Apple signing.

## Repository inspector in 0.2.0

Inspector tests use temporary Git repositories and local bare remotes. They cover staged and unstaged comparisons, conflicting changes, renames, literal paths with spaces, Unicode and newlines, submodules, binary and truncated previews, whitespace and context settings, suppression of configured diff, text conversion and clean filters, and preservation of the index. History tests cover multiline messages, empty repositories, root and merge commits, detached HEAD, pagination and shallow boundaries. Comparison tests cover custom remotes, divergence, failed checks, external pushes and pulls. The tests also cover a cancelled Git process, preference persistence and background monitoring during a blocked inspection.

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --filter InspectorWindowTests` in a logged-in macOS session for the AppKit window identity, close and frame restoration tests and the isolated native pasteboard test.

For a packaged-app check, use disposable monitored repositories. Open the same repository from the information icon, context menu, More and Command–I. Verify the window becomes key, can resize, and closes with Command–W. Confirm Return in the popover opens the preferred editor and the recorded global shortcut still toggles the popover. Check light and dark appearances, keyboard traversal, search, row selection, VoiceOver announcements and text copying. Open a changed file in the selected editor and reveal it in Finder. Confirm that an external push updates Outgoing without an extra fetch. Use the loopback Sparkle procedure above when verifying an installed 0.1.0-to-0.2.0 upgrade.

### Inspector performance

Run `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkInspectorLoads`. These single-run measurements on Apple Silicon macOS 27.0.1 include Git subprocesses and parsing. They exclude window presentation and text drawing.

| Fixture | Changed entries | First history page | Displayed diff lines | Changes | History | Diff |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 commit | 5 | 1 | 27 | 19.2 ms | 7.1 ms | 19.1 ms |
| 3,001 commits | 1,201 | 50 | 8,000 | 21.8 ms | 13.8 ms | 31.4 ms |

With the inspector closed, the existing 100-repository benchmark measured a 2.180 s local pass, 8.974 s full refresh, 0.614 s event-to-status update, 0.02% sampled idle CPU, 13.6 MiB resident memory and a 29.2 ms maximum main-actor heartbeat gap. The 0.1.0 recorded baseline was 2.091 s for the local pass and 9.347 s for full refresh, with 0.01% sampled idle CPU and 48.4 MiB resident memory. Both runs used 400 Git invocations per warm local pass and peaked at two fetches. These are short test-process samples, and the memory results vary between runs.

### Review package and upgrade

The macOS suite passed with the two opt-in AppKit tests enabled. Native captures of a disposable repository verified the changed-file sections, original and modified line numbers, and diff colours in light and dark appearances. A native window harness presented the inspector in about 145 ms. That sample measures window presentation before asynchronous content loading.

The local 0.2.0 build 5 DMG mounted with its release notes and Applications shortcut. Its SHA-256 and the app’s nested ad-hoc signature verified. The executable and Sparkle framework both contained Intel and Apple Silicon slices, and the app executable targeted macOS 14.0 on both architectures.

A scripted Sparkle driver in a disposable 0.1.0 build 4 bundle excluded the signed loopback pre-release in stable-only mode. Enabling pre-releases offered build 5 and its signed release notes. Sparkle installed and relaunched the 0.2.0 executable. The monitored folder, refresh interval, list sort, menu bar count and update channel settings survived. Interactive checks for the popover entry points, keyboard shortcuts, VoiceOver and launching a changed file in the preferred editor remain open.

## Enhancements and refinements in 0.2.1

The full macOS suite passed with native AppKit tests enabled. URL tests cover localhost, ports, IPv6, invalid schemes and embedded credentials. Preferences tests cover saving, editing and clearing URLs, independent worktrees, moving a repository and retaining the selected icon. Browser fixtures cover Safari, Chrome, Firefox, a compatible custom application, rejection of an incompatible application and fallback after removal. DDEV fixtures cover project names, global and project domain and port overrides, a disabled router, unsupported values, oversized files and symlinks.

Native drawings verified all five icon silhouettes, the badge and status symbols in light and dark appearances at 1× and 2×. The AppKit status item hosted the artwork at 63 × 22 points with a badge. The inspector test covered opening a single website editor sheet on the selected repository. Safari loaded both loopback links requested through System Default and through an explicit Safari choice. Chrome and Firefox were covered using selection and routing fixtures.

For interactive review, use a disposable Lookout profile with monitored test repositories. Change the icon in General while the menu bar item is visible, toggle the count setting, and check zero, two-digit and capped counts. Use both website actions from the popover and the inspector, verify the copy actions, and use VoiceOver and the recorded global shortcut to check the presentation. Review the suggestion on a running DDEV project with a custom domain or router port.

The 0.2.1 build 6 test DMG mounted and verified against its SHA-256. It includes the app, Applications shortcut and release notes. The app and bundled Sparkle framework have arm64 and x86_64 slices. Both app slices target macOS 14.0. The review app uses ad-hoc signing.

Sparkle filtered the signed loopback pre-release in stable-only mode and offered build 6 after pre-releases were enabled. It installed over disposable build 5 and relaunched. The monitored folder, interval, menu bar count setting, sort order, inspector diff options and update channel preference survived.

## Appearance and themes in 0.2.5

`scripts/test.sh` covers unique theme identifiers, complete semantic tokens, text contrast for colour themes, gradient suppression, persistence, invalid values and a profile from an earlier version. Run with `LOOKOUT_NATIVE_TEST=1` in a logged-in session to test live AppKit appearance changes on already-open windows.

For visual review, use temporary repositories with a selected changed file, local bare remotes, incoming and outgoing commits and a repository that needs attention.

- Review all themes in Light and Dark in Settings, the popover and the inspector. Check selected and hovered rows, search and filters, favourites, file and commit lists, diff readability, empty and error states, and the attention badge.
- Switch theme and mode with an inspector open. Check that search, selection, keyboard focus and loaded content persist. Switch to System and change macOS appearance and the system accent with Native selected.
- Turn off gradients, then verify Reduce Transparency and Increase Contrast independently. Check selection outlines, keyboard navigation and VoiceOver labels.
- Relaunch with a custom appearance. Verify Restore Appearance Defaults and confirm that folders, icon and badge, shortcuts, Git tools and the Sparkle update channel keep their saved values.

The release review captured the popover, Appearance Settings and the inspector’s selected-file diff in each of the 22 theme and appearance combinations on Apple Silicon. The [light gallery](releases/screenshots/0.2.5-themes-light.png) and [dark gallery](releases/screenshots/0.2.5-themes-dark.png) use disposable repositories with clean, modified, incoming and outgoing states. The repository-list, inspector and monitoring benchmarks passed. The signed loopback Sparkle feed excluded the pre-release in stable-only mode, then installed and relaunched build 7 from build 6 with the monitored folder, refresh interval, menu bar settings and channel intact.

## Menu bar refinements in 0.2.6

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --filter MenuBarAppearanceTests` in a logged-in macOS session. The drawing test checks all five icon designs with counts of 0, 1, 5, 9, 10, 25, 99 and 100 in light and dark appearances at 1× and 2×.

For a packaged-app check, add five disposable repositories in Settings and make one untracked change in each. With the popover closed, remove and restore those changes to check that the badge disappears and returns automatically. Change each icon in **Settings → General** and compare the preview with the live status item. Toggle **Show repository attention count** while the five repositories still need attention.

The [0.2.5 menu bar](releases/screenshots/0.2.6-menu-bar-before.png) and [0.2.6 menu bar](releases/screenshots/0.2.6-menu-bar-after.png) screenshots show five repositories needing attention at native Retina scale.

## Attention badge refinement in 0.2.7

The menu bar drawing test also checks the 12-point badge, padding and visual centring of the count at 1× and 2×. The [0.2.6 baseline](releases/screenshots/0.2.7-attention-badge-before.png) and [0.2.7 review build](releases/screenshots/0.2.7-attention-badge-after.png) show the Git Branch icon with two repositories needing attention at native Retina scale.

## Git quick actions in 0.3.0

Run `scripts/test.sh` for temporary local checkout and bare-remote tests. The Git operation suites cover explicit refs, private and ordinary comparison state, branch and working-tree changes after confirmation, non-force push rejection, hooks, fast-forward-only pull, untracked and ignored files, configuration overrides, and linked worktrees and submodules. The queue tests cover selection, default-branch confirmation, cancellation, monitoring during a held operation, progress, stale previews, history and existing preference profiles. Hosted CI runs the suite serially to avoid fixture timeouts when Git subprocesses compete for the runner.

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh` in a logged-in macOS session. The quick-action window test renders the real SwiftUI views with disposable repositories and drives a pull and a push, including monitoring after the windows are dismissed. The issue #10 regression checks five unstaged files and one untracked file, the six-file total, Inspector status, attention counts, keyboard selection and automatic return to clean. Set `LOOKOUT_SCREENSHOT_DIR` to an existing review directory to save the captures.

To verify the packaged app interactively, use disposable repositories for incoming, outgoing, modified and diverged branches alongside a paused repository and an unavailable remote. Review individual commit lists and the pull and push previews, then approve only the intended targets. Select and deselect targets in bulk previews. Cancel queued work during a slow fetch and confirm the active operation reports its actual result. Reopen the popover and review the badge, Inspector status and history. Check keyboard navigation, VoiceOver and operation windows in the native appearance and a colour theme.

Run the collection benchmark with `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkFetchAll` for 10, 50 and 100 repositories with local bare remotes. Run the collection sizes separately for comparable wall-clock timings. Use the existing packaged app and Sparkle checks above for the review DMG and the signed post-merge update.

The local review package is version 0.3.0 build 10. SHA-256 verification and read-only mounting passed. The DMG includes the Applications shortcut and release notes. Strict nested code-signature verification passed for the ad-hoc signed app, and the app and Sparkle framework both have arm64 and x86_64 slices. Both app slices target macOS 14.0.

An isolated signed Sparkle loopback DMG upgraded build 9 to build 10. Stable-only excluded the pre-release. Enabling pre-releases offered build 10 and its signed notes. Sparkle verified and installed the DMG, then relaunched the new executable. The monitored folder, refresh interval, menu bar icon, count visibility and channel preference survived. The production feed was unchanged. Native tests ran on Apple Silicon macOS 27.0.1. An Intel launch, a macOS 14 launch and a manual VoiceOver pass remain review checks.

### Collection measurements

Single runs on Apple Silicon macOS 27.0.1 used temporary working repositories and local bare remotes. Fetch All time includes preflight, the fetches and status reconciliation. Background refresh was measured separately with the existing nested collection harness.

| Repositories | Fetch All | Background full refresh | Background file event to status | Peak concurrent fetches | Background sampled idle CPU |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 10 | 1.58 s | 1.047 s | 0.446 s | 2 | 0.01% |
| 50 | 7.63 s | 4.265 s | 0.585 s | 2 | 0.01% |
| 100 | 14.98 s | 8.123 s | 0.619 s | 2 | 0.00% |

### Native captures

[Popover actions](releases/screenshots/0.3.0-quick-actions.png) · [Inspector review](releases/screenshots/0.3.0-inspector-actions.png) · [Pull confirmation](releases/screenshots/0.3.0-pull-confirmation.png) · [Push confirmation](releases/screenshots/0.3.0-push-confirmation.png) · [Bulk preview](releases/screenshots/0.3.0-bulk-preview.png) · [Progress](releases/screenshots/0.3.0-operation-progress.png) · [Results](releases/screenshots/0.3.0-operation-results.png) · [History](releases/screenshots/0.3.0-operation-history.png) · [Issue #10 regression](releases/screenshots/0.3.0-corrected-status.png)

## Popover focus in 0.3.1

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel` in a logged-in macOS session. The popover lifecycle regression uses an AppKit popover with controlled activation notifications. It checks queued and cancelled openings, repeated presentation, closing through AppKit and handoff to another native window. The existing repository status and Git operations window regressions still exercise the SwiftUI row and confirmation interfaces with disposable repositories.

For interactive review, repeatedly open the packaged app from its icon and the configured shortcut while Finder, Safari or an editor is active. Try the first click, search focus, Escape, status and repository menus, outside dismissal, and Settings, Inspector, Git, folder picker and Sparkle handoffs. Repeat with an existing Lookout window, after sleep, in a full-screen Space and across display changes.

The full native suite passed on Apple Silicon macOS 27.0.1. The universal review DMG mounted with the Applications shortcut and release notes. Its SHA-256 and the ad-hoc signed app verified. Both app slices target macOS 14. The signed loopback Sparkle test excluded the pre-release in stable-only mode, then installed and relaunched build 11 over build 10 with the monitored folder, refresh interval, icon, count visibility and update channel preserved.

## Critical popover hotfix in 0.3.2

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel` on macOS. The AppKit regression withholds the activation notification and requires the first toggle to show a real popover. It exercises 20 more open and close cycles with active and inactive application states, duplicate activation notifications, native close and a Lookout window handoff. A late activation event must leave a closed popover closed. The new regression fails on 0.3.1 at the first presentation assertion. The artwork test checks hit-test pass-through over both the icon and the red badge for each icon style and supported badge width.

The AppKit fixture drives the controller with simulated activation state. A separate packaged-app acceptance pass needs real menu bar clicks, including the badge, across Finder, Safari and VS Code. Check the first click, dropdowns and context menus, outside dismissal, search focus, the existing Hyperkey shortcut, Settings, Inspector and Git confirmation windows. Repeat for 20 physical cycles and include full-screen Spaces and multiple displays where available. Verify the previously active app keeps or regains focus as appropriate during each dismissal or Lookout window handoff.

The full native suite passed on Apple Silicon macOS 27.0.1, including the repository status and Git confirmation regressions. The universal build 12 review DMG passed checksum, read-only mount and strict app-signature checks. The app and Sparkle framework contain both arm64 and x86_64, and both app slices target macOS 14. The signed loopback test excluded the pre-release in stable-only mode, then installed and relaunched build 12 over build 11 with monitored folders, refresh interval, menu bar settings, search focus and update channel preserved.

The desktop tool timed out accessing the windowless status item of both released 0.3.1 and the isolated packaged candidate. No physical menu bar clicks or cross-app focus transitions were verified. Complete the packaged-app acceptance pass before approving the hotfix for publication.

## Repository rows in 0.3.5

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel`. The repository row regression uses temporary working trees and a local bare remote. It checks the collapsed summary, the independent Inspector and Pull buttons, single-row expansion, external branch switches, detached HEAD, a move between status groups, hidden rows and a fresh popover presentation.

For a packaged-app check, open Lookout from the menu bar with another app frontmost, then repeat with Lookout active and via the configured shortcut. For 0.3.5, expand and collapse using the name, branch and status. From 0.5.0 the branch opens its own selector. Open Copy and More, select a clipboard command, and verify the toolbar stays open. Inspect the same repository and open a Git confirmation, then check outside-click dismissal and collapsed rows on reopening. Test long names and their tooltips, Tab and Space, VoiceOver, appearance themes, Increase Contrast, Reduce Transparency and Reduce Motion. Switch branches in one of the temporary working trees and verify the displayed branch follows without a manual refresh.

The review captures show the [previous row](releases/screenshots/0.3.5-before.png), [incoming and synchronised rows](releases/screenshots/0.3.5-collapsed-light.png), the expanded toolbar in [light](releases/screenshots/0.3.5-expanded-light.png) and [dark](releases/screenshots/0.3.5-expanded-dark.png), and a [long branch name](releases/screenshots/0.3.5-long-branch-dark.png). The native test window hosts the production popover content.

On Apple Silicon, the ad-hoc signed build 13 DMG verified and mounted. The app and Sparkle framework include arm64 and x86_64, and both app slices target macOS 14. The signed loopback feed excluded build 13 in stable-only mode, then verified the notes and archive, installed the pre-release and relaunched it over build 12. The monitored folder, interval, icon, count visibility, search focus, shortcut and update channel persisted.

## Notifications and standalone presentation in 0.4.0

The rules tests inject time and calendars to check commit identity, baseline and restart behaviour, failed or stale checks, outgoing and dirty episodes, snooze, overrides, overnight hours, daylight saving, summary overlap and the local-day grace period. A temporary repository and local bare remote check the monitored object IDs and outgoing reconciliation after an external push. The app service tests check permission requests, action routing, history retention and persistence independently of Notification Centre.

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel` in a logged-in macOS session. The native presentation test uses AppKit windows and performs 20 popover to standalone handoffs. It checks regular and accessory policies, window reuse, preserved filters and search, toolbar routing, ordinary closure and frame restoration. To save captures of disposable fixtures, set `LOOKOUT_SCREENSHOT_DIR` to an existing directory.

Review the packaged app using temporary working repositories and a local bare remote. Open Lookout through its menu bar icon and check that opening Notifications Settings leaves permission unchanged. Enable Lookout notifications and send a test. Verify the macOS alert, click an incoming alert to open the correct Inspector, and try Snooze for 1 Hour and the preferred editor action. Use a one-minute custom delay to test dirty and outgoing reminders, resolve one condition while snoozed, and verify the other resumes once a permitted working period starts. Preview a summary, then schedule one for the current day and verify one delivery across an app restart. Restore normal timings after testing.

Undock and redock the packaged app repeatedly with another app active. Check the Dock icon, Command–Tab, minimise and menu bar restoration, closing a secondary window, Command–W, the global shortcut and state preservation. Check a display change, Mission Control, Stage Manager, Spaces, startup at login and theme and accessibility settings where available. Native test fixtures exercise AppKit but cannot simulate all system interactions or confirm macOS displayed a banner.

Verify a local review DMG and the unchanged Sparkle settings with the packaged-application and upgrade checks above. The production feed remains subject to the post-merge release workflow.


### 0.4.0 review results

A disposable copy of the final package requested and received macOS notification permission. The test notification, scheduled summary, incoming changes and both one-minute reminders reached the macOS delivery service. Snoozing Field Notes deferred its requests while Trail Guide submitted an incoming alert. Ending the snooze released the still-current alerts. The notification history retained six submissions without duplicates after relaunch. The timing and working hours were restored to their defaults.

The packaged review copy completed 20 dock and undock cycles with an expanded repository row and snooze indicator. Closing the Settings and summary windows left the standalone main window in place. AppKit tests cover normal main-window closure, frame restoration, and appearance and popover regressions. The combined native run stopped in the Inspector suite. The affected Inspector test passed when run separately.

The review app has a separate bundle identifier so its preferences and notification authorisation stay independent of the installed Lookout. The production-identifier bundle passed signature and metadata validation. The desktop session shared the display, which restricted notification presentation. An on-screen banner capture and a click from Notification Centre into the Inspector remain open. Multiple displays, Stage Manager, Spaces and a login-item launch also remain unverified.

[Notifications Settings](releases/screenshots/0.4.0-notifications-settings.png) · [Menu bar popover](releases/screenshots/0.4.0-menu-bar.png) · [Standalone window](releases/screenshots/0.4.0-standalone.png). These screenshots show native views with disposable fixtures.

The ad-hoc signed universal review DMG passed checksum, read-only mount and strict bundle-signature checks. It includes the Applications shortcut and release notes. The app and Sparkle framework include arm64 and x86_64 slices, and both app slices target macOS 14. The signed loopback feed excluded build 14 in stable-only mode, then verified the release notes and update, installed build 14 over build 13 and relaunched. Monitored folders, refresh timing, menu bar preferences, the shortcut and the update channel survived.

## Branch intelligence in 0.5.0

Run `scripts/test.sh --no-parallel`. The branch fixtures use temporary working trees, bare peers, linked worktrees and an initialised submodule. They cover remote HEAD, missing tracking refs and explicit remote absence checks, custom remotes, protection, detached and unborn states, operation markers, ignored files, changed targets and content, integration ancestry, Git refusal, create-only publication races and partial remote success. Stash tests exercise the index and working tree separately, conflicts, changed positions, unsuccessful creation, shared lists and partial switches. Queue tests check the refreshed identity, counts and separate journal results. Reminder tests switch away and back across persistence.

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel` in a logged-in session. Check that both test targets print completion lines. On this Mac the native runner can end early between window suites even with exit code zero. Run the two groups below independently if necessary.

```sh
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter GitOperationsWindowTests
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter 'InspectorWindowTests|MainWindowPresentationTests|MenuBarAppearanceTests|NotificationServiceTests|PopoverPresentationTests|RepositoryStatusTests|ThemeTests'
```

Run `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkBranchDiscovery` to measure the on-demand snapshot including integration and the separate stash list. One local Apple Silicon run with 1,002 refs and 100 stashes took 280 ms and 25 ms respectively. These timings exclude fixture setup, patch loading and network access.

For packaged acceptance, isolate the profile and use only disposable working directories and local bare remotes. Open the selector from each presentation mode, search, navigate, cancel and confirm. Verify the repository toolbar remains independent. Confirm both local and remote switches, change branches with the Inspector visible, publish to a custom remote and check the resulting upstream. Test a dirty switch, apply the stash, check its original object ID and verify Operation History. Test protected and current branches alongside an integrated branch. Check focus after opening auxiliary windows, redock with and without the app frontmost, try the configured shortcut and dismiss outside. Run the notification checks above without changing the installed application's permissions.

[Docked](releases/screenshots/0.5.0-docked.png) · [Standalone](releases/screenshots/0.5.0-standalone.png) · [Selector](releases/screenshots/0.5.0-selector.png) · [Branch Manager and comparisons](releases/screenshots/0.5.0-manager.png) · [Create](releases/screenshots/0.5.0-create.png) · [Publish](releases/screenshots/0.5.0-publish.png) · [Stash Manager](releases/screenshots/0.5.0-stashes.png) · [Dirty switch](releases/screenshots/0.5.0-dirty.png) · [Stash and Switch](releases/screenshots/0.5.0-stash-switch.png) · [History](releases/screenshots/0.5.0-history.png)

### 0.5.0 review results

The serial suite completed with 103 core and 18 app test results, including opt-in skips. The combined native run exited early without a failure status. Both native groups completed separately with all 18 app tests passing. The serial and both split runs passed again after the final selector key handling and redock timing adjustments.

With an isolated review bundle and disposable Atlas repository, the status item opened the popover. Clicking the branch left row expansion unchanged. Search, local switch confirmation, automatic updates, creation, publication to a custom bare remote, tracking, integrated deletion and the current-branch restriction were exercised. Applying a stash restored the file and kept its object. A dirty checkout blocked ordinary switching. Stash and Switch created a second stash, checked out the tracking branch cleanly and recorded the two outcomes. Both managers, the Inspector and history were exercised. The screenshots above span these review builds.

Docked and standalone views opened, outside dismissal worked and the main window returned to accessory mode. Return in the docked selector and popover visibility immediately after explicit redocking were intermittent during testing. The final isolated build accepted an accessibility press on the status item but exposed no popover window to the driver. Retest the physical status item, docked Return and redocking on the final build. The configured shortcut appeared in Settings but synthetic activation was inconclusive. Physical shortcut activation, repeated focus changes across applications, notification banner delivery and clicks, VoiceOver, Intel and macOS 14 runtime checks and installation over 0.4.0 remain manual checks.

The universal review package passed the SHA-256 and strict code-signature checks. Both executable slices target macOS 14. Review builds are ad-hoc signed and unnotarised. The mounted DMG contained the verified app, Applications link and release notes. The archive, temporary pre-release feed and signed notes passed local Sparkle verification against the existing identity. It did not deploy an update.

## Settings redesign in 0.5.1

Run `scripts/test.sh --no-parallel` for the full suite. Settings regressions check the ordered category labels and SF Symbols, case- and diacritic-insensitive search, remembered selection, programmatic navigation and frame adjustment across display layouts. Run opt-in AppKit coverage with `LOOKOUT_NATIVE_TEST=1`. If the combined window runner exits before reporting completion, run the two native groups described under 0.5.0 and include `SettingsNavigationTests` in the second filter.

Use an isolated copy of the review app and disposable monitored folders for native acceptance. Open Settings from the main window and menu bar, and exercise Command–comma. Visit all eleven categories, check search with terminal, stash, reminder, Sparkle and theme, and verify no-results and clear. Drag to the minimum size, enlarge the window and close and reopen it. Check the icon grid wraps, Notifications scrolls independently, and switching appearance leaves the current page selected. Verify the application remains active in its previous presentation mode after Settings closes.

[Before](releases/screenshots/0.5.1-before.png) · [Light at default size](releases/screenshots/0.5.1-light-default.png) · [Light at minimum size](releases/screenshots/0.5.1-light-minimum.png) · [Dark](releases/screenshots/0.5.1-dark.png) · [Search](releases/screenshots/0.5.1-search.png)

### 0.5.1 review results

The packaged app was exercised with app-scoped accessibility automation and mouse events in a disposable profile on Apple Silicon. All eleven pages opened, including the original Settings controls under their new categories. The review verified default, minimum and enlarged window sizes, the adaptive grid, notification page scrolling, search and its empty state, category and frame restoration across relaunch, Light and Dark with Native, and the Fern and Amethyst theme controls. Command–comma, repeated close and reopen, and opening Settings from the standalone window worked. The simulated status-item press did not expose the popover window in menu bar mode, so the menu bar entry point still needs a physical check. VoiceOver, Full Keyboard Access, display disconnection and native Intel and macOS 14 launches were outside the available test environment.

The ad-hoc signed universal review DMG passed a read-only mount, checksum and strict bundle signature checks. Both app slices target macOS 14. The existing Sparkle identity verified the archive, versioned notes and a temporary pre-release feed with all 15 earlier items. The live feed was left unchanged. An end-to-end installation over 0.5.0 remains a post-merge check.

## Original colour themes in 0.5.3

Run `scripts/test.sh --no-parallel` for the full suite and `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter ThemeTests` for the focused native window checks. The theme tests cover all twenty custom palettes and Native. They check normal text, muted text, focus and control borders, the accent foreground, selected rows, semantic Git colours and disabled gradients. Migration fixtures include split imported identifiers, older built-in themes, invalid identifiers and an unrelated monitored folder and update preference.

For packaged review, use a disposable profile and temporary repositories. Switch both schemes for every family with the same repositories visible. Check paired previews, search, independent selections, System appearance, contrast settings, open Inspector windows and focus. Verify the packaged bundle, DMG checksum and local signed Sparkle snapshot before opening the pull request.

### 0.5.3 review results

The complete serial suite passed with 105 core and 21 app results, including opt-in skips. The two native groups passed all 21 app tests. The packaged Apple Silicon app was exercised using four disposable repositories with synchronised, modified, incoming and outgoing states. All twenty custom palettes were captured in the same standalone window and reviewed visually. Ember Coast was also checked in the Appearance picker and in an Inspector window that stayed open during a scheme change. The split-selection control saved Ember Coast for Light and Cobalt Current for Dark. Relaunching the package with 0.5.2-style settings migrated Coastal Linen and Velvet Dusk to Ember Coast and Violet Frequency, while preserving Dark mode and independent selection.

The lowest measured contrast ratios across custom palettes were 4.51:1 for supported text, 4.50:1 for semantic Git inks and accent-button labels, 7.52:1 for selected-row labels, 3.52:1 for focus and 3.01:1 for tested control boundaries. Diff highlighting retains the system treatment and line markers. These measurements apply to the palette tokens and sampled surfaces.

The dock toolbar returned the packaged app to menu bar mode with the Inspector still open. The simulated status-item press was accepted and the attention label showed three repositories. The automation could not inspect the resulting popover, so physical status-item and global shortcut interaction remain manual checks. VoiceOver, Intel and macOS 14 runtime checks and installation over 0.5.2 also remain outstanding.

The mounted universal DMG passed the checksum, strict bundle signing, bundled notes and Applications shortcut checks. Both app and Sparkle slices are present and the app targets macOS 14. The existing Sparkle identity verified a temporary build 18 appcast, archive and versioned notes with all 16 earlier feed items retained. The review DMG is ad-hoc signed and unnotarised.

## GitHub integration in 0.6.0

Run the serial suite, then the native suite on a logged-in Mac. Check for completion lines from both targets. The macOS test host can exit between window suites even if the shell reports success. Use the separate groups below when needed.

```sh
scripts/test.sh --no-parallel
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter GitOperationsWindowTests
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter 'InspectorWindowTests|MainWindowPresentationTests|MenuBarAppearanceTests|NotificationServiceTests|PopoverPresentationTests|RepositoryStatusTests|SettingsNavigationTests|ThemeTests'
LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel --filter GitHub
```

The standard GitHub tests inject a transport, account store and clock. Real credentials are unnecessary. Fixtures cover remote association, mixed issue pages and search, structured issue status, conditional requests, rate limits, sanitised failures, stale edits, issue and milestone mutations, fork heads, duplicate prevention, review identity, partial creation, merge method, head, queue and policy rejection, uncertain writes, workflow identity, download isolation, release metadata, notifications, prompts and large collections. The AppKit test hosts the application’s SwiftUI views with a synthetic repository checker and API. Set `LOOKOUT_SCREENSHOT_DIR` to an existing empty directory for native captures.

Two additional tests require explicit local opt-in. `LOOKOUT_KEYCHAIN_TEST=1` exercises an isolated, randomly named Keychain service with a disposable value. `LOOKOUT_GITHUB_READ_TEST=1` checks an already authenticated GitHub CLI account and reads public Lookout resources, including a GraphQL query. Run either with `scripts/test.sh --no-parallel --filter GitHubTests`. These tests do not perform live GitHub mutations.

For live acceptance, use an explicitly designated disposable repository and a test account. Check token expiry and lost private access, paginated mixed issues and PRs, simultaneous edits from another client, metadata denial after creation, review from a second account, a changed head during confirmation and a protected merge. Verify an offline refresh retains stale data, writes are disabled and the Git badge still follows local changes. Reconnect, change account, clear the cache and disconnect. Check that private items and draft text never cross sessions. Confirm a real Notification Centre click opens the expected item and has no write side effects. Do not use development projects as write fixtures.

### Native captures

These are native views with disposable data in Ember Coast Light and Dark. The account and project details are fictional.

| Area | Views |
| --- | --- |
| Connection | [Settings](releases/screenshots/0.6.0-settings.png) · [Account](releases/screenshots/0.6.0-account.png) |
| Monitoring | [Overview](releases/screenshots/0.6.0-overview.png) · [Repository indicators](releases/screenshots/0.6.0-indicators.png) |
| Issues | [Across repositories](releases/screenshots/0.6.0-issues.png) · [Details](releases/screenshots/0.6.0-issue.png) · [Create](releases/screenshots/0.6.0-create-issue.png) |
| Planning | [Milestone](releases/screenshots/0.6.0-milestone.png) · [Prompt editor](releases/screenshots/0.6.0-prompt.png) |
| Pull requests | [List](releases/screenshots/0.6.0-pulls.png) · [Details](releases/screenshots/0.6.0-pull.png) · [Create](releases/screenshots/0.6.0-create-pull.png) · [Merge confirmation](releases/screenshots/0.6.0-merge.png) |
| Delivery | [Runs](releases/screenshots/0.6.0-actions.png) · [Failed job log](releases/screenshots/0.6.0-logs.png) · [Release](releases/screenshots/0.6.0-release.png) |

### 0.6.0 review results

On 14 December 2026, macOS 27.0.1 on Apple Silicon reported 105 core and 42 app tests in the standard serial run, with five optional core benchmarks and 14 opt-in app tests skipped. Existing preference, theme migration, Git monitoring, worktree, status and operation tests passed. A combined native run stopped during the Inspector suite without a final app summary. Splitting the app suites produced complete results with all 42 passing (19 + 23). The latter group enabled read-only GitHub and disposable Keychain checks.

Authenticated reads returned 2 issues, 18 pull requests, 84 workflow runs, no milestones and 17 releases from the public Lookout repository. The GraphQL read and temporary Keychain round trip passed. A copy of the packaged app with an isolated bundle identifier detected GitHub CLI, connected, distinguished a local fixture from a GitHub remote, opened the dashboard, searched and displayed an issue, validated and discarded a draft and listed merged pull requests. Closing secondary windows returned to the standalone repository list. The review profile was disconnected.

| 5,000 synthetic records | Decode | Search and sort |
| --- | ---: | ---: |
| Issues | 47.1 ms | 24.9 ms |
| Pull requests | 51.5 ms | 24.6 ms |
| Workflow runs | 32.9 ms | 30.2 ms |

These single-run measurements exclude network requests and rendering. The local DMG passed checksum and image verification. A read-only mount contained the matching executable and Applications shortcut. The ad-hoc signatures verified. The app and Sparkle contain arm64 and x86_64 slices and the app targets macOS 14 on both.

Write operations used mocks. Live token and private-repository access, protected merges and fork publication, real Notification Centre clicks, a full VoiceOver pass, Intel execution, macOS 14 execution and a Sparkle upgrade remain unverified.

### GitHub issue refinements

The Issue layout regression checks that results begin beneath the controls at 920 × 555 and 1170 × 740. It uses the same dashboard split as pull requests, Actions, milestones and releases. Compare the [reported layout](https://github.com/matthewjrallen/lookout/issues/22) with [the corrected list](releases/screenshots/0.6.0-issues-after.png) and [the selected detail](releases/screenshots/0.6.0-issue-detail-after.png). The new captures use the app’s native SwiftUI views and fictional repositories in Violet Frequency Dark.

The refresh tests advance an injected clock and use two fixture pages. They check that interval and wake refreshes keep the loaded selection, search, filters and unsaved edit text. Closing the dashboard returns to first-page polling, milestone progress refreshes on the regular schedule and releases stay on a slower cadence.

The bulk prompt tests follow all issue pages for two repositories, filter out pull requests, deduplicate issue identities and test assignment, label, milestone, search and explicit selection. They also verify that optional prompt fields can be omitted and that explicitly stated acceptance criteria are kept. The native repository row regression verifies independent branch and repository controls. The [expanded toolbar capture](releases/screenshots/0.6.0-github-toolbar.png) uses the 460-point repository interface.

## Working tree management in 0.6.5

Run `scripts/test.sh --filter WorkingTreeOperationsTests` for the disposable repository tests. Coverage includes literal paths, mixed staged and unstaged content, untracked additions after review, unborn branches, renames, stale approvals, operation markers, hook output, hook-edited index contents, signing failures, templates, draft isolation and bare-remote push rejection and retry.

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh` and install or launch the local review bundle against disposable repositories. In Changes, test multi-selection, stage and unstage, diff refresh, template replacement and commit confirmation. Use a local bare remote to exercise the separate outgoing review, then add a rejecting pre-receive hook and verify Git retains the local commit. Test restart with an unfinished draft, separate Light and Dark themes, both presentation modes and the popover handoff. Verify commit history and reminder reconciliation after external changes. Use a disposable signing key and trust configuration for any end-to-end signing check. Use a disposable managed GitHub repository for live issue and pull request navigation.

### 0.6.5 Inspector performance

The existing `LOOKOUT_BENCHMARK=1 scripts/test.sh --filter benchmarkInspectorLoads` fixture measured the following on Apple Silicon running macOS 27.3. These single-run figures include Git subprocesses and parsing. Diff rendering is capped at 8,000 lines.

| Changed files | Displayed diff lines | Load changes | First history page | Load diff |
| ---: | ---: | ---: | ---: | ---: |
| 5 | 27 | 19.8 ms | 12.8 ms | 19.1 ms |
| 1,201 | 8,000 | 21.2 ms | 13.0 ms | 35.3 ms |

## Personalisation and organisation in 0.7.0

Run `LOOKOUT_NATIVE_TEST=1 scripts/test.sh --no-parallel` in a logged-in macOS session. Verify that both test targets finish. If the native runner exits during a window suite, run `GitOperationsWindowTests`, the other AppKit window suites and `GitHubNativeTests` separately. The combined review run completed 122 core test results. An OCR read of “Pull All” as “Pull AII” caused a native assertion failure. The split Git operation and other AppKit window suites passed after the OCR helper accepted that spelling.

- Branch fixtures cover external creation, no remote, no upstream, a remote-confirmed absence, overlapping working-tree conditions and publication. The deleted-ref check verifies the bare remote with an exact query and exercises the missing-ref fetch diagnostic separately.
- Issue fixtures cover naming and Git validation, duplicate names, creating from a remote-tracking ref with a dirty tree, persisting a local association and rendering the working-directory picker and review window.
- Organisation fixtures cover persisted names, icons, accents, group and tag changes, tag matching and priority, plus all three display modes. The optional `benchmarksLargeOrganisedCollection` test measured a 43.6 ms median for search, filter, grouping and sorting of 2,000 repositories, 30 groups and 55 tags on Apple Silicon. It measures list projection before SwiftUI rendering.
- Scheduling fixtures cover inherited intervals, per-repository overrides, pause and wake. Archive tests use disposable preference suites and check category selection, credential exclusion, ambiguous remotes, malformed records, unsafe images and recovery.
- The local DMG mounted and passed its checksum and strict signature checks. The enclosed app included arm64 and x86_64 slices and macOS 14 minimum metadata. A separately signed copy launched with an isolated 0.6.5 profile, retained its monitored folders, grouping, monitoring interval, menu bar count preference, independent themes, presentation mode and Sparkle channel, and displayed the fixture repository in the standalone window.

The local DMG is ad-hoc signed and unnotarised. Packaged menu bar interaction, physical drag and drop, VoiceOver, an Intel or macOS 14 runtime launch, and an end-to-end signed Sparkle upgrade remain manual verification. The reviewed 0.7.0 app retains the production feed settings, verification key and embedded Sparkle version.
