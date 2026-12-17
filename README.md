# Lookout

**Keep watch over your Git repositories.**

Lookout is a native macOS menu bar application that monitors local Git repositories and tells you when your work needs attention. Point it at one or more directories, such as `~/Sites` or `~/Developer`, and it will discover repositories recursively, check their working trees and compare their current branches with their remote upstream branches.

Whether you have forgotten to commit a change, left commits unpushed or need to pull updates made on another Mac, Lookout makes it visible at a glance.

[![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)](https://github.com/matthewjrallen/lookout) [![Swift](https://img.shields.io/badge/language-Swift-orange)](https://www.swift.org/) [![Status](https://img.shields.io/badge/status-in%20development-blue)](https://github.com/matthewjrallen/lookout) [![Releases](https://img.shields.io/github/v/release/matthewjrallen/lookout?include_prereleases&label=release)](https://github.com/matthewjrallen/lookout/releases)

[Releases](https://github.com/matthewjrallen/lookout/releases) · [Roadmap](#roadmap) · [Report a bug](https://github.com/matthewjrallen/lookout/issues/new) · [Request a feature](https://github.com/matthewjrallen/lookout/issues/new)

> **Development status.** Version 0.7.2 is in development. See [GitHub Releases](https://github.com/matthewjrallen/lookout/releases) for published pre-releases.

## Why Lookout?

Working across multiple repositories and computers makes it easy to lose track of what has been committed, pushed or pulled. Opening each project just to run `git status` is repetitive, and a local status check alone cannot reliably tell you whether new commits exist on a remote server.

Lookout is designed to solve that problem with a lightweight, always-available overview. It complements existing tools such as VS Code, Terminal and [Dockyard](https://github.com/matthewjrallen/dockyard), rather than replacing them or becoming a full Git client.

## Core features

- **Automatic discovery** — scan multiple selected directories recursively and discover new repositories as they appear.
- **Working tree monitoring** — detect staged, unstaged and untracked files.
- **Remote awareness** — fetch remote references and identify commits waiting to be pushed or pulled.
- **Branch information** — show the current branch, upstream and synchronisation state.
- **Menu bar overview** — see how many unique repositories need attention without opening a window.
- **Configurable refresh** — automatic checks and a manual refresh option.
- **Git quick actions** — fetch, fast-forward pull and push individual repositories or a selection of monitored repositories.
- **Notifications and reminders** — opt in to native alerts for incoming commits, outstanding work and an end-of-day summary.
- **Standalone window** — undock the repository interface from the menu bar into a resizable window.
- **Local-first design** — use installed Git and existing Git authentication; no Lookout account or telemetry.
- **Automatic updates** — receive signed application updates through Sparkle from the first release.

## Repository icons in 0.7.2

In the resizable **Personalise Repository** window, open **Choose Repository Icon** to preview the recommended icon, browse discoveries by source, import an image or choose an SF Symbol. Select **Use Selected Icon**, then **Save**. A manually chosen image stays available offline and after the source moves or changes. **Restore Automatic** switches back to the recommendation.

Lookout finds Apple Touch Icons, favicons, WordPress theme candidates, ICNS files and Xcode app icon assets. **Rescan Icons** refreshes local files and checks the development and production URLs saved in **Project Websites**. Website declarations can identify the Site Icon used by a running WordPress site. Local theme candidates include their theme paths for manual review.

## Git Actions in 0.7.1

Click the branch-and-arrow button beside the Inspector to fetch, pull, push, publish a branch, compose a commit, stash changes or open the branch and stash managers. Unavailable actions stay visible. Click the current branch to search and switch branches. Click the repository name to expand the developer toolbar.

Lookout intentionally retired its GitHub API integration in 0.7.1. Repository monitoring uses installed Git. Browser shortcuts use sanitised remote URLs. The app no longer needs a hosting-provider account.

## Personalisation and organisation in 0.7.0

Use **More → Personalise Repository** or the paintbrush in the Repository Inspector to change a display name, icon and accent colour. Choose an SF Symbol, import an image or use the automatic recommendation. The Inspector retains the original folder name and path.

Use **Settings → Repositories → Manage Repositories** to define groups and Lookout tags, organise multiple selected repositories and reorder groups. A repository can be in one group and have several tags. Deleting a group moves its repositories to Ungrouped. Switch between Git Status, Custom Groups, Parent Folder, No Grouping and Monitored Folder. Sort by name, status, activity, modifications, file or commit counts, or use a custom order.

The same interface supports Compact, Standard and Expanded layouts, with controls for icons, colours, branch names, tags and group counts. Search matches names, paths, branches, groups, tags, recognised remotes and Git status. Combine Git status filters with a group and any or all of the selected tags.

Use **Settings → Monitoring** or the Inspector to override a repository’s local fallback or Git fetch interval. Accessibility options for Git status appear in **Appearance**. **Import & Export** transfers selected preferences in a versioned JSON file with a matching preview and recovery snapshot. See the [preference transfer guide](docs/PREFERENCES.md).

## Repository statuses

| Indicator | Status | Meaning |
| :---: | --- | --- |
| ✓ | Up to date | Working tree is clean and the branch matches its upstream at the last successful check. |
| ● | Uncommitted changes | Staged, unstaged or untracked changes exist. |
| ↑ | Ahead | Local commits have not been pushed to the upstream branch. |
| ↓ | Behind | Upstream commits are not present in the local branch. |
| ↑↓ | Diverged | Local and upstream branches contain different commits. |
| ↑ | Unpublished branch | The branch has no upstream and Lookout found no matching local remote-tracking branch. Publish Branch verifies the destination before approval. |
| — | No upstream | The current branch has no tracking configuration. |
| — | No remote | The repository has no configured remote available for the branch. |
| ? | Missing upstream | The remote reported that the configured upstream branch is absent. |
| ! | Conflict / operation in progress | A merge, rebase or other Git operation requires attention. |
| ? | Remote status unknown | Remote checking failed or has not yet succeeded. |
| ◷ | Remote status stale | Previously fetched information may no longer reflect the remote. |
| ⏸ | Paused | Monitoring is disabled for this repository. |

A repository can have multiple simultaneous statuses, such as uncommitted changes on an unpublished branch. Git Status grouping puts each repository in one section, with attention conditions taking precedence. Statuses use text and symbols alongside colour.

## How it works

1. Add a directory to monitor in Lookout's settings.
2. Lookout discovers Git repositories within the directory and its subdirectories.
3. Local checks inspect each repository's working tree and current branch.
4. Periodic remote fetches update private references for ahead and behind comparisons against the configured upstream.
5. The menu bar indicator and repository list highlight projects that need attention. Expand the menu bar popover to see status and hover over a repository for the upstream, path and check times.

Lookout defaults to **30 seconds for local checks** and **5 minutes each for remote checks and discovery**. Change the intervals in Settings or use the refresh button to scan and check all repositories immediately. Each filter count includes every matching repository. A repository with multiple statuses contributes once to the menu bar attention count.

Filesystem events normally trigger a local check within one to two seconds. This includes changes made by Git clients and commands, such as a push that updates the local tracking reference. Lookout runs local checks while the popover is closed. Hover over a repository to see the source of its comparison and the last successful local and remote check times.

In **Settings → Exclusions**, toggle default directory names or add custom names and absolute paths. Names match the entire directory name and are case-sensitive. Paths exclude the directory and its descendants. Git metadata is always skipped during discovery. Lookout can discover nested repositories, linked worktrees and initialised submodules. It keeps each working tree’s branch and status separate.

Control an individual repository from its context menu. **Pause Monitoring** keeps its last status visible and takes it out of the attention count. **Exclude Repository** hides the repository and leaves any nested repositories eligible for monitoring. Restore excluded repositories in Settings. Both controls persist across launches. **Settings → General → Launch at Login** uses macOS Login Items and may require approval in System Settings.


## Git quick actions

Use a repository’s actions menu or the Repository Inspector to fetch, pull or push. The Inspector’s Incoming and Outgoing sections show the commits you can review before proceeding. **Fetch All**, **Pull All** and **Push All** are available in the menu bar popover.

- Fetch updates ordinary remote-tracking refs without pruning branches, updating tags or recursing into submodules. Lookout selects the upstream remote, or the sole configured remote. If neither choice is clear, choose a remote on the individual repository.
- Pull requires a clean, checked-out branch with a remote upstream and incoming commits. Lookout displays the branch, upstream and freshness, then applies only the confirmed fast-forward. Git also protects ignored files from being overwritten.
- Push previews the committed changes and their destination. A single-repository push may leave staged, unstaged and untracked files in place. Bulk push requires clean working trees. Lookout sends one explicit commit and branch refspec and respects Git hooks, remote permissions and branch protection.
- Bulk pull and push show eligible and skipped repositories, with reasons. Deselect any eligible repository before confirming. Lookout checks the selected commits, targets and repository state again when each repository starts.

Operations continue if you close the popover. Open **Git Operation History** from the clock menu to revisit results or copy sanitised diagnostics. You can cancel queued repositories while active commands finish. A timed-out or interrupted command may have an uncertain outcome. Lookout refreshes the affected repository and its linked worktrees.

**Settings → Git Operations** controls bulk actions, additional confirmation for default branches, simultaneous fetches and history retention. The default is two concurrent fetches, one pull or push at a time, and the most recent 200 results for up to 30 days. Approval remains mandatory for every pull or push.

Lookout uses installed Git, existing credentials and SSH configuration. Complete any interactive authentication in your terminal. Git hooks and filters can run local code as part of the operation. Lookout skips ambiguous remotes, unsafe fetch mappings, missing upstreams and conflicting Git operations. Pull and bulk push also skip working trees with index flags that hide changes from Git status. Submodules qualify independently, and a parent pull can change a Git pointer while the child working tree stays on its previous commit. Review parent and child results before continuing when both are selected.

## Branches and stashes in 0.5.0

Click the branch beside a repository name in the popover or standalone window. Search and use the arrow keys and Return to review a switch. **More**, the selector and **Inspector → Branches** open the same managers. Use **Settings → Branches & Stashes** to control suggestions, selectors, counts, tip age and stash defaults.

- **Switch** checks the index, working tree, hidden changes, ignored paths, current operations and other worktrees. A detached commit without a local branch or tag needs a branch before you switch away. For an unborn branch, make the first commit outside Lookout.
- **Create New Branch** defaults to HEAD and an immediate switch. You can choose another branch or an unambiguous commit hash and stay on your current branch. A remote selection creates a local branch tracking that exact remote. Choose a different name or review a switch to an existing local branch.
- **Publish Branch** checks the selected push destination online, creates one new remote branch from the checked-out unpublished tip and verifies upstream setup. Tracking and publication require a standard remote branch mapping. If setup fails after publication, verify the destination before configuring the upstream separately.
- **Branch Manager** compares tips against the selected reference or a known remote HEAD. Use the sliders to choose a branch if the default is unknown, protect comma-separated local names or override the global 30-day threshold. A tip date estimates age only. Upstream incoming and outgoing counts remain separate. Local tracking refs can lag the server. **Refresh Remote Branches** fetches without pruning. **Check Upstream on Remote** distinguishes a missing local ref from absence in the server’s advertisement. The server can hide refs.
- **Delete Merged Local Branch** requires an unprotected, unused local tip reachable from the named comparison. Verify that reference is trusted and up to date. Git can still refuse ordinary deletion. Age, an upstream match or a squash merge alone cannot qualify a branch.
- **Stash Manager** lists saved work shared by linked worktrees. Inspect staged, unstaged and untracked files and the combined patch. **Create Stash** removes selected changes from the working tree. **Stash and Switch** includes untracked files by default and verifies the stash and clean state before switching. A failed switch leaves the stash available. Save submodule and nested-repository work separately.
- **Apply Stash** requires a clean checkout. Optionally restore staged changes. Git may leave conflicts to resolve in your editor. The stash remains until you explicitly confirm deletion, which may make the work unrecoverable in every linked worktree.

Keep other Git clients idle during writes. Lookout coordinates its own commands and checks the confirmed state again. Other clients can still race a Git command. Review partial or uncertain results in **Git Operation History** before taking further action. Lookout never retries writes automatically. Branch reminders resume from previous observations. Stashing can clear a working-tree reminder without committing or pushing anything. Branch age and stashes do not add alerts or attention counts.

## Developer workflow in 0.1.0

Click a repository’s editor icon or use its actions menu to open its working-tree root in your editor, Finder or a terminal. The menu also has options to open a remote in your browser, copy paths and remote links, refresh one repository, pin it, pause monitoring or exclude it. Lookout uses the current upstream remote when available, then `origin`, then a sole remote. If several remotes are available, the menu lets you choose.

Lookout recognises browser links for GitHub, GitLab and Bitbucket, including GitHub Enterprise and self-hosted GitLab on hostnames with an explicit `github` or `gitlab` label. It strips remote user credentials, query strings and fragments before storing or copying links. Custom SSH aliases and non-standard SSH ports are available as sanitised copy links where supported. Local remotes have no browser action. Repository actions do not write Git history or working files.

### Preferred applications

Open **Settings → Developer Tools** to choose an editor, terminal and browser. Lookout detects installed apps using macOS, shows their icons and remembers your choices across launches and updates. Visual Studio Code is preferred when installed, and Apple Terminal is the default terminal. **Restore Defaults** resets these choices. These choices affect applications opened through Lookout.

| Type | Detected applications |
| --- | --- |
| Editors | Visual Studio Code, Visual Studio Code Insiders, Cursor, Zed, Sublime Text, Nova and Windsurf |
| Terminals | Apple Terminal, iTerm2, Ghostty, Warp, Rex, Alacritty, Kitty and WezTerm |
| Browsers | System Default, Safari, Google Chrome, Firefox and other installed HTTP and HTTPS handlers |

Use **Other…** to find a compatible application in the macOS picker, including copies installed outside Applications. Custom editors must advertise folder support. Tabby can also be selected through **Other…**. Lookout explains when it has no verified way to start a custom terminal in a specific folder. An unavailable selection stays saved so it can recover if the app returns. Choose another app or restore defaults to resume launching immediately.

Apple Terminal, iTerm2, Ghostty and Rex use their macOS folder-opening handlers. Warp uses its working-directory link. Alacritty, Kitty, WezTerm and Tabby use their documented directory arguments and may open a separate application instance. Terminal profiles and shell startup files can still override the starting directory. For a folder named with an iTerm2 document extension, choose another terminal.

### Find, filter and organise repositories

Search by name, path, branch, remote or monitored folder. Filter by status or favourites, and choose a sort and grouping from the popover. **Settings → Repositories** also lets you hide or collapse up-to-date repositories and choose whether favourites have a dedicated section. Explicit **Up to Date** and **Favourites** filters reveal those repositories. Search and display controls leave background monitoring and the global attention count active.

Recent Activity uses observed changes in the working-tree status or branch, with the latest local commit time as a fallback. Recent Local Commit uses the current HEAD commit date. Lookout uses cached monitoring data for the list and keeps worktrees as separate entries.

The checked-out branch appears beside the repository name, above Git status and counts. Hover over the branch to see its full name. Click the repository name or status area to show or hide the row’s toolbar for the editor, terminal, Finder, remote repository, Copy and More. The information button and eligible Git shortcut work in either state. With the summary button focused, Space toggles the toolbar.

### Keyboard shortcuts

Record **Toggle Lookout** in **Settings → Keyboard Shortcuts** to open or close Lookout from another app. It starts unassigned and supports Hyperkey combinations such as ⌃⌥⇧⌘L. Clear it from the same settings. In the popover, use ↑ and ↓ to select a repository, Return to open the editor, ⌘Return to open Finder, and ⌥Return to open the terminal. ⌘L focuses search. Esc clears search, then closes the popover when pressed again. Control automatic search focus in **Settings → General**.

## Repository inspector in 0.2.0

Click the information button in a repository row or choose **Inspect Repository** from More or the context menu. With the row selected, Command–I opens the inspector and Return opens your editor. Lookout reuses the window for that repository, restores the inspector frame and continues monitoring in the background.

- **Changes** separates staged, unstaged, untracked and conflicted files. A file can appear under both Staged and Unstaged. Search by name or relative path and use the section headers to collapse groups. Select a file for its unified diff. The file menu copies paths, opens an existing file in your preferred editor or reveals it in Finder.
- **History** loads 50 commits at a time from HEAD. Select a commit to see its full message, author and committer, parents, changed files and diff. Merge diffs and changed files compare with the first parent.
- **Incoming** and **Outgoing** use the upstream commit from the monitor, including updated local tracking refs after an external push. The sections show upstream, available counts and the last successful remote check. A cached comparison is labelled stale after a failed check. When only local refs are available, the counts describe those refs. Open either section offline. Click Refresh or press Command–R to request the existing monitoring refresh.
- **Details** shows repository and Git directories, the monitored root, branch and HEAD, sanitised fetch and push addresses, monitoring intervals and recent check times. Diagnostics explains errors and offers a copy action for troubleshooting.

Use Tab to move between controls, arrow keys to navigate a focused file or commit list, and Command–W to close the inspector. The Changes search field has Command–F. Copy selected text with Command–C and use the menus to copy full values. **Diff Settings** saves font size, wrapping, context and whitespace settings. Git counts are independent of these preferences.

Previews are limited to 512 KiB of Git diff output, 8,000 lines and 16 KiB per line. Untracked previews are available for regular UTF-8 text files up to 128 KiB. Use the editor for larger previews or other file types. The inspector identifies binary content and shallow history. Inspection keeps content local and leaves the working tree, index, branch history and Git configuration intact. Explicit refresh uses Lookout’s normal private fetch refs.

## Enhancements and refinements in 0.2.1

In **Settings → General → Menu bar**, preview and select Binoculars, Radar, Eye, Git Branch or Original Lookout. The icon changes immediately. The badge counts unique repositories needing attention. It disappears at zero and displays **99+** for higher counts. The tooltip and accessibility label show the exact count and monitoring state. You can hide the badge in the same settings.

Choose **Edit Project Websites…** from a repository’s menu in the popover or inspector. Save an optional **Development URL**, **Live URL** or both. Enter an HTTP or HTTPS address, including localhost and a custom port if needed. Clear a field and save to remove its link. Each worktree keeps its own settings. The globe opens a single configured site directly or presents a menu when both are set. The repository actions also let you copy each saved address.

When you edit the links, Lookout can suggest the standard HTTPS address for a DDEV project. It reads the project name, domain suffix and HTTPS router port from supported DDEV project and global configuration. Review the suggestion before saving, or enter the address you use. A missing or unsupported configuration can leave the suggestion empty. Lookout leaves DDEV and containers in their current state.

Choose **Preferred Browser** in Developer Tools. It applies to project websites and Git remote links opened from Lookout. **System Default** uses the browser configured in macOS. If a selected browser becomes unavailable, Lookout uses the system browser until the saved choice is available again or you select another. Use **Other…** to choose a compatible application.

## Appearance

Open **Settings → Appearance** to preview ten original Lookout families in Light and Dark alongside Native macOS appearance. One family supplies both palettes by default. Use **Use different themes for Light and Dark appearance** to choose them separately, and select System to follow macOS. Themes are installed with Lookout and work offline. Increase Contrast uses native surfaces and Reduce Transparency suppresses gradients. [Theme catalogue, gallery and migration](docs/THEMES.md)


## Notifications and reminders in 0.4.0

Open **Settings → Notifications** and enable Lookout notifications to request macOS permission. If permission is denied or disabled, use **Open Notification Settings** to allow Lookout, then return and use **Send Test Notification**. Banners, previews and Focus follow your macOS settings. The local history reports whether macOS accepted the request.

Lookout starts with a baseline of incoming commits when you enable notifications. Later successful upstream checks can alert you to new commits. Unpushed and uncommitted reminders default to one hour and two hours from the first reliable observation. Choose a preset or enter a custom delay in minutes. An unresolved condition normally sends one reminder. Optional repeat reminders use a separate interval. Lookout clears resolved conditions from the reminder schedule and retains reminder age and duplicate suppression across launches.

Working hours default to **Monday to Friday, 9 am to 5 pm**, with an optional quiet period. An overnight window belongs to the day it starts. In the repository's **More → Notifications** menu or the Inspector, override each notification type, mute the repository, or snooze for 15 minutes, 30 minutes, one hour, two hours, until tomorrow morning or until the next working day. Muting and snoozing leave the repository and its attention count visible. Monitoring continues outside permitted hours.

The end-of-day summary defaults to **4:55 pm on weekdays** in your local time zone. Change the days, time and included conditions in Settings. Repositories with overlapping conditions count once, and stale or unavailable statuses appear separately. An all-clear is opt-in and requires confirmed synchronisation. Use **Preview Summary** to review current counts. Lookout prepares the summary while running and can catch up within ten minutes after waking if the configured hours permit it.

Click a repository alert to open its Inspector. The alert can also open the preferred editor or snooze the repository. Several simultaneous alerts can appear as one activity notification. Open **Notification History** from Settings or the main Lookout menu to filter requests by repository or type. Lookout keeps up to 200 entries for 30 days. Clearing history leaves duplicate suppression in place. Alert content omits filesystem paths, remote URLs and commit messages. You can also hide repository and branch names in macOS alerts.

## Standalone window

Use **Undock Lookout** in the popover header to open the same interface in a resizable window with a Dock icon and normal Command–Tab switching. Lookout remembers the window size and position. Click the menu bar icon to bring it forward. The global shortcut shows or hides the main window while undocked.

Use **Dock to Menu Bar** to reopen the popover, or close the main window with its close button or Command–W to return to the menu bar with the popover closed. Both keep your repository selection, search and active operations. Choose your startup mode in **Settings → General → Main Interface**. Existing installations launch in the menu bar by default.

## Settings

Open Lookout Settings with Command–comma or the Settings button. Use the sidebar to switch categories and search by name or keyword. Monitoring contains monitored folders and refresh intervals. Branches & Stashes has its own page. Settings remembers the last category and its window size and position.

## Installation

1. Choose a published version on [GitHub Releases](https://github.com/matthewjrallen/lookout/releases).
2. Download its DMG and compare its SHA-256 with the attached `SHA256SUMS.txt`.
3. Open the DMG and drag Lookout to Applications. Open Lookout from that folder.
4. Click the menu bar icon and choose **Add Folder**. You can add multiple folders and change them later in **Settings → Monitoring**.

Ad-hoc signed previews may require first-launch approval in **System Settings → Privacy & Security**. See the release notes for the signing details of the build you install.

### System requirements

- macOS 14 or later. The app bundle contains Apple Silicon and Intel executables.
- Git installed through Apple Command Line Tools, Xcode or a supported executable on the local path.
- Existing Git credentials or SSH configuration for authenticated remotes. Local checks work offline.

### Known limitations

Discovery skips symbolic links inside monitored folders. Permission failures and disconnected volumes may delay discovery until a later scan. Lookout can preserve pause and exclusion settings for moves when the filesystem provides a stable identity. Remote checks can take longer on slow networks, and shallow histories may limit comparisons. Lookout keeps the last available remote information marked stale after a failed fetch. Repository icons support PNG, JPEG, WebP, ICO and ICNS. SVG icons and icons that require browser scripts or authentication are unavailable.

### Build from source

Install Swift 6 or newer and Apple’s developer tools. Run `scripts/test.sh`, `scripts/build-app.sh` and `scripts/package-dmg.sh` to produce the universal app and drag-and-drop DMG in `dist/`. See [architecture](docs/ARCHITECTURE.md), [test coverage](docs/TESTING.md) and [the release procedure](docs/RELEASING.md).

## Roadmap

Lookout is developed in incremental milestones. Checkboxes track implemented and verified features.

| Version | Milestone |
| --- | --- |
| [0.0.1](#001--core-application-and-automatic-updates) | Core application and automatic updates |
| [0.0.2](#002--discovery-and-monitoring-reliability) | Discovery and monitoring reliability |
| [0.1.0](#010--developer-workflow) | Developer workflow |
| [0.2.0](#020--repository-inspector) | Repository inspector |
| [0.2.1](#021--enhancements-and-refinements) | Enhancements and refinements |
| [0.2.5](#025--appearance-and-themes) | Appearance and themes |
| [0.2.6](#026--menu-bar-refinements) | Menu bar refinements |
| [0.3.0](#030--git-quick-actions) | Git quick actions |
| [0.3.5](#035--repository-row-redesign) | Repository row redesign |
| [0.4.0](#040--notifications-and-reminders) | Notifications and reminders |
| [0.5.0](#050--branch-intelligence) | Branch intelligence |
| [0.6.0](#060--github-integration) | GitHub integration |
| [0.6.5](#065--commit-and-working-tree-management) | Commit and working tree management |
| [0.7.0](#070--personalisation-and-organisation) | Personalisation and organisation |
| [0.7.1](#071--back-to-basics) | Back to basics |
| [0.7.2](#072--improved-repository-icon-discovery) | Improved repository icon discovery |
| [0.8.0](#080--performance-and-reliability) | Performance and reliability |
| [0.9.0](#090--workflow-and-usability) | Workflow and usability |
| [1.0.0](#100--stable-public-release) | Stable public release |

### 0.0.1 — Core application and automatic updates

The minimum viable application, with a reliable distribution and update pipeline from day one.

- [x] Native SwiftUI/AppKit menu bar interface with light and dark mode support.
- [x] Add, remove and persist multiple monitored root directories.
- [x] Recursively discover Git repositories and find newly created repositories on subsequent scans.
- [x] Deduplicate repositories discovered through overlapping directories.
- [x] Display current branch and staged, unstaged and untracked change counts.
- [x] Detect ahead, behind and diverged states against the configured upstream.
- [x] Handle missing upstreams, failed fetches and unknown remote status without misleading indicators.
- [x] Configurable automatic refresh and manual refresh; display last successful check.
- [x] Menu bar attention count and compact repository list.
- [x] Background Git execution without blocking the interface or prompting for credentials unexpectedly.
- [x] Persist preferences across launches and updates.
- [x] Integrate Sparkle, including automatic and manual update checks and a pre-release channel toggle.
- [x] Establish persistent EdDSA signing keys, signed update archives and the GitHub Pages appcast.
- [x] Build a drag-and-drop DMG and publish the first GitHub pre-release.
- [x] Establish repeatable build, test, release and appcast publishing workflows.
- [x] Verify an installed build can discover and install a higher-build-number signed test update, retaining its settings.

### 0.0.2 — Discovery and monitoring reliability

Make background monitoring fast, resilient and efficient across large project folders.

- [x] Configurable ignored directories and individual repository exclusions.
- [x] Sensible default exclusions, such as `node_modules`, `vendor` and `.ddev`, with overrides.
- [x] Support nested repositories, Git worktrees and submodules; distinguish separate working trees.
- [x] Handle moved, deleted, inaccessible and overlapping directories gracefully.
- [x] Avoid symlink loops and unnecessary directory traversal.
- [x] Separate local and remote refresh intervals.
- [x] File-system event monitoring with debouncing and periodic reconciliation.
- [x] Bound concurrent Git operations and enforce timeouts.
- [x] Handle offline mode, authentication failures and remote errors with backoff.
- [x] Refresh after wake and resume from sleep without flooding the network.
- [x] Per-repository pause controls.
- [ ] Launch at Login through a full macOS logout and login.

### 0.1.0 — Developer workflow

Make Lookout a useful everyday entry point for development projects.

- [ ] Open repositories in VS Code, Finder and a preferred terminal application.
- [ ] Open remote repository pages in the default browser.
- [x] Recognise common GitHub, GitLab and Bitbucket remote URL formats.
- [x] Search, filter and sort repositories by name, status and activity.
- [x] Pin favourite repositories and group by monitored root.
- [x] Collapse or hide repositories that are up to date.
- [ ] Global keyboard shortcut to open Lookout.
- [x] Copy repository paths and remote URLs.

### 0.2.0 — Repository inspector

Provide more context without requiring a separate Git client.

- [x] Expanded repository details and changed-file lists.
- [x] Read-only diffs for staged and unstaged changes.
- [x] Recent commit history with author, date, hash and message.
- [x] Lists of incoming and outgoing commits.
- [x] Remote URLs, tracking branch and last commit/fetch timestamps.
- [x] Copy file paths, commit hashes and branch names.
- [ ] Clear error details and useful troubleshooting guidance.

### 0.2.1 — Enhancements and refinements

- [x] Offer native menu bar icon choices with previews, an attention badge and a distinct status symbol.
- [x] Save and open independent development and live website URLs for each repository or worktree.
- [x] Suggest DDEV development URLs from supported configuration.
- [x] Open project sites and remote links in a preferred browser.

### 0.2.5 — Appearance and themes

- [x] Preview and choose Native or a colour theme in Appearance Settings.
- [x] Follow the system appearance or choose Light or Dark for Lookout.
- [x] Apply the palette immediately to the popover, inspector and Settings.
- [x] Save the theme, mode and optional gradients independently of other preferences.

### 0.2.6 — Menu bar refinements

- [x] Overlay a smaller attention count on the selected menu bar icon.
- [x] Remove the separate Git status symbol and use the compact layout in the Settings previews.

### 0.3.0 — Git quick actions

Introduce explicit, user-initiated Git operations with conservative safeguards.

- [x] Fetch, fast-forward-only pull and standard push for individual repositories.
- [x] Fetch all monitored repositories.
- [x] Preview and confirm eligible bulk pull and push operations.
- [x] Check repository state and upstream configuration before write operations.
- [x] Skip unsafe or ineligible repositories and explain why.
- [x] Progress, cancellation where safe, results and a local operation log.
- [x] Refresh repository status after each operation.

No automatic pulls or pushes, force pushes, hard resets or automatic discarding of changes.

### 0.3.5 — Repository row redesign

- [x] Keep the branch beside the repository name and show status and counts below.
- [x] Expand one row at a time for developer tools, clipboard actions and the full repository menu.
- [x] Keep Inspector and contextual Git controls available in collapsed rows.

### 0.4.0 — Notifications and reminders

Help prevent forgotten changes, particularly at the end of the working day.

- [x] Notify when incoming commits are detected.
- [x] Remind users about unpushed commits or uncommitted changes after a configurable interval.
- [x] Configurable end-of-day repository summary (for example, 4:55 pm on weekdays).
- [x] Per-repository notification preferences and snooze options.
- [x] Working hours, quiet periods and duplicate notification suppression.
- [ ] Open the relevant repository when a notification is selected. Native notification-click verification is pending.
- [x] Switch between the menu bar popover and a resizable standalone window.

### 0.5.0 — Branch intelligence

Improve awareness of local and remote branch states.

- [x] Display local and remote branches.
- [x] Flag potentially stale branches and missing tracking refs. Check remote availability explicitly.
- [x] Detect detached HEAD, merges, rebases and conflicts in detail.
- [x] Compare the current branch against the configured default branch.
- [x] Display stash counts and stash information.
- [x] Safely switch branches after checking for potential conflicts with local changes.
- [x] Create local branches, track remote branches and publish to new destinations.
- [x] Review integrated local branches and confirm individual deletion.
- [x] Inspect, create, apply and explicitly delete individual stashes. Save work before switching.

### 0.6.0 — GitHub integration

Historical milestone. Version 0.7.1 retired these features.

- [x] Connect an existing GitHub CLI account and browse GitHub data independently of Git monitoring.
- [x] Resolve upstream, custom and fork remotes, sharing data between worktrees.
- [x] Show a shared dashboard, repository indicators and issue, pull request, Actions, milestone and release views.
- [x] Page through issues, search and filter loaded results, and distinguish issues from pull requests.
- [x] Prepare issue edits, comments, assignments, labels, milestones and closure reasons with stale-edit checks.
- [x] Associate pull requests with repository and branch identities. Display draft, review, checks and merged states.
- [x] Prepare pull requests, reviews and explicit head-checked merges. Reject unsupported or uncertain conditions.
- [x] Inspect workflow jobs, steps and bounded plain-text logs. Browse release notes and assets.
- [x] Preview editable local Codex prompts for issues, selections, milestones and workflow failures.
- [x] Use conditional requests, back off on rate limits and keep local Git available offline.

### 0.6.5 — Commit and working tree management

Open **Commit Changes…** from a repository’s **Git Actions** menu. The same Inspector works from the menu bar and standalone window. Resize the file list, unified diff and commit editor. A partly staged file appears in both lists, with a separate diff for each side.

Use the plus and minus controls or select multiple files with Shift or Command. **Stage All** previews the exact eligible paths, including untracked files. Ignored files stay out, and filenames that commonly hold secrets start unchecked. This filename check does not inspect contents. **Unstage All** changes the index and preserves the working tree. An unstaged move that Git reports as a deletion and a new file requires selecting both paths. A staged rename shows both paths in one row.

Enter a summary and optional description. Drafts are scoped to the repository and branch and can be copied, cleared or restored. **Templates** offers Standard, Conventional Commits, recent messages and the repository’s configured Git template.

**Commit** shows the staged files, effective author and configured signing before it runs Git. It preserves the repository’s hooks and signing configuration. Hooks may change files or the index. Lookout reports a different committed tree and stops the combined push workflow. If a signer needs an interactive terminal, open the preferred terminal from the operation result. Detached HEAD, conflicts and in-progress merge, rebase, cherry-pick, revert or bisect states block ordinary commits. Initial commits are supported on an unborn branch.

**Commit & Push** creates the local commit and then asks for separate approval of the exact outgoing range. The range can include earlier unpushed commits. With no upstream, use **Publish Branch** to review a destination. If a push fails, the commit remains in local history and can be retried through Push. Operation History records the two outcomes.

- [x] Stage individual files.
- [x] Unstage individual files.
- [x] Stage all eligible changes.
- [x] Review staged and unstaged diffs.
- [x] Create commits.
- [x] Commit and push with confirmation.
- [x] Support appropriate commit message templates.
- [x] Respect Git hooks and signing preferences.
- [ ] Consider safely amending unpublished commits.

Partial staging and amendment are deferred. Git publication history may be incomplete even when a local branch is ahead of its upstream.

### 0.7.0 — Personalisation and organisation

Make the interface adaptable to different workflows.

- [x] Custom repository names, icons and colours.
- [x] Custom groups and tags.
- [x] Alternative menu bar icon styles and optional attention counts. Delivered in 0.2.1.
- [x] Appearance themes with accessibility-aware backgrounds and selection. Delivered in 0.2.5.
- [x] Additional accessibility options for Git status colours.
- [x] Per-repository monitoring intervals.
- [x] Compact and expanded display modes.
- [x] Import and export preferences without exporting credentials.

### 0.7.1 — Back to basics

Retire the GitHub API client and consolidate repository commands in one native Git Actions menu.

### 0.7.2 — Improved repository icon discovery

Browse bounded local and explicitly requested website discoveries in a native picker. Preview a recommendation or save an offline manual icon.

### 0.8.0 — Performance and reliability

- [ ] Measure and optimise memory, CPU and energy use.
- [ ] Speed up startup, repository discovery and status updates.
- [ ] Schedule local and remote checks around activity and reduce redundant Git subprocesses.
- [ ] Improve sleep and wake behaviour and handling of offline and unavailable repositories.
- [ ] Improve reliability for large repositories, working trees and repository collections.
- [ ] Add lightweight monitoring diagnostics and comprehensive performance regression tests.

### 0.9.0 — Workflow and usability

- [ ] Improve keyboard navigation, configurable shortcuts, quick search and repository selection.
- [ ] Customise the expanded toolbar and repository context menus.
- [ ] Refine bulk Git operations, staging, commit composition, diff viewing and branch management.
- [ ] Streamline access to favourites and provider-independent repository, branch and commit browser links.
- [ ] Standardise native menus and reduce clutter and unnecessary interactions.

### 1.0.0 — Stable public release

Polish the application and establish a dependable stable update channel.

- [ ] Complete performance, memory and energy efficiency review.
- [ ] Accessibility and keyboard navigation audit.
- [ ] Comprehensive regression testing of supported Git states and operations.
- [ ] Refined onboarding, interface and documentation.
- [ ] Confirm supported macOS versions and hardware architectures.
- [ ] Apple Developer ID signing and notarisation, subject to certificate availability.
- [ ] Verify stable and pre-release update channels and upgrade paths.
- [ ] Promote a tested release to the stable channel.

## Automatic updates and release engineering

Lookout uses [Sparkle](https://sparkle-project.org/) 2.10.1 for native update checks, download and installation over HTTPS. It verifies the appcast, release notes and update archive with Lookout’s embedded EdDSA key.

| Resource | Location |
| --- | --- |
| Source code | [GitHub repository](https://github.com/matthewjrallen/lookout) |
| Download archives | [GitHub Releases](https://github.com/matthewjrallen/lookout/releases) |
| Sparkle update feed | [Signed GitHub Pages appcast](https://matthewjrallen.github.io/lookout/appcast.xml) |
| Public verification key | Embedded in `Lookout.app` as `SUPublicEDKey` |
| Archive verification signature | Published in `appcast.xml` as `sparkle:edSignature` |
| SHA-256 checksums | `SHA256SUMS.txt` attached to each release |

The Pages deployment carries the signed appcast, signed release notes, public key and versioned checksums. [Release engineering](docs/RELEASING.md) covers publication, validation and key recovery.

### Release channels

- **Stable:** only releases explicitly approved for stable distribution.
- **Pre-release:** development builds and preview releases. This channel is enabled by default in 0.0.1 and can be turned off in Settings.

Each development milestone and subsequent update is to be tagged (for example, `v0.0.1`) and published as a GitHub pre-release through the release workflow. Sparkle channel metadata must explicitly distinguish pre-release items from stable ones; a GitHub pre-release flag alone does not control Sparkle eligibility. The first development build should make the preview channel available by default, with a clearly labelled setting. A future stable release should default to the stable channel.

### Release checklist

1. Complete implementation, run tests and update the roadmap and changelog.
2. Increment the marketing version and monotonically increasing build number.
3. Build the universal review app and package a local test DMG.
4. Submit source changes through a pull request against main. Wait for review and merge before tagging the reviewed commit.
5. Build the production app and DMG from the tagged commit. Apply Apple code signing and notarisation where available.
6. Sign the exact final DMG with Sparkle EdDSA and publish the pre-release with its notes and checksums through the release workflow.
7. Generate the signed appcast with the version, channel, download URL, archive length and signature.
8. Deploy the updated feed, signed release notes and public verification assets to GitHub Pages over HTTPS. Preserve earlier stable entries.
9. Verify the published XML, redirect chain, download, archive size, checksum and signature.
10. Test discovery and installation from an earlier build, including settings preservation and pre-release eligibility.

A release is not complete until its appcast is published and verified. If a required secret, build tool, repository permission or hosting configuration is missing, report the blocker rather than marking the release successful or publishing an unsigned replacement.

### Signing key management

Generate the Sparkle signing key once and retain the same signing identity across subsequent releases unless a supported key-rotation procedure is deliberately performed. Store the private key securely in macOS Keychain or an appropriately restricted CI secret, maintain a protected backup and never commit it, publish it to GitHub Pages or expose it in logs. Embed the corresponding public key in every distributed build. Any optional hosted public-key copy is informational, not a substitute for the embedded trust anchor.

See the official [Sparkle documentation](https://sparkle-project.org/documentation/) and [publishing guide](https://sparkle-project.org/documentation/publishing/) for implementation details.

## Development principles

| Area | Intended approach |
| --- | --- |
| Language | Swift |
| Interface | SwiftUI and AppKit, native macOS conventions |
| Git | Installed Git executable, invoked directly with explicit arguments |
| Monitoring | Background checks, bounded concurrency and file-system events |
| Storage | Local settings and lightweight status cache |
| Authentication | Existing Git credentials and SSH configuration |
| Dependencies | Sparkle for application updates and KeyboardShortcuts for global shortcuts |
| Distribution | DMG, GitHub Releases and GitHub Pages |
| Privacy | No Lookout account, telemetry or external analytics |
| Pricing | Free to use; no subscription planned |

Lookout will not assume that every branch is called `main`, every remote is called `origin` or every repository is hosted on GitHub. It will use the configured upstream when available and distinguish missing upstreams from successful synchronisation. Git output should be parsed using machine-readable formats rather than human-oriented output. Commands should not be constructed by interpolating repository paths into shell strings.

Background monitoring fetches into Lookout’s private references and preserves working files, the index and local branches. Explicit Git quick actions update ordinary tracking refs and require approval for a fast-forward pull or a non-force push. Credentials and sensitive remote URL components must not be written to logs or exported reports. Repository contents remain local except for normal communication with configured Git remotes and explicit user actions.

Build instructions will be added once the initial project structure and toolchain are established. The repository should maintain a `CHANGELOG.md` and an `AGENTS.md` describing recurring development, testing and release requirements.

## Testing and quality

The first release and subsequent milestones should be tested against temporary repositories and local test remotes, rather than modifying real development projects. Key regression scenarios include:

- Clean, staged, unstaged and untracked working trees, including mixed states.
- Ahead, behind and diverged branches; missing upstreams; failed remote fetches.
- Newly created repositories, nested repositories, duplicate roots and unusual file paths.
- Offline operation, slow commands, authentication failure and sleep/wake behaviour.
- Concurrent refreshes, stale status handling and responsiveness of the menu bar.
- Settings persistence, launch behaviour and successful signed updates.
- Rejection of tampered update archives and correct update-channel filtering.
- Safe handling of conflicts and ineligible bulk operations when quick actions are introduced.

## Feedback and contributing

Bug reports and feature suggestions are welcome via [GitHub Issues](https://github.com/matthewjrallen/lookout/issues). For bugs, include the Lookout version, macOS version, Git version, expected behaviour and steps to reproduce. Please redact private repository URLs, credentials and sensitive file paths from any logs or screenshots.

The contribution workflow and licence will be established as the project develops. Public repository visibility does not by itself grant permission to redistribute or modify the code; see the licence once one is selected and published.

## Related projects

Lookout is part of a growing collection of focused macOS utilities by [Matthew Allen](https://github.com/matthewjrallen):

- [Dockyard](https://github.com/matthewjrallen/dockyard) — manage local DDEV development environments.
- Distil — SVG optimisation and editing.
- Isolate — focus on the active application by hiding other windows.
- Unmoor — remove unwanted macOS metadata from external drives before ejecting.

## Acknowledgements

Lookout uses [Git](https://git-scm.com/) for repository operations and [Sparkle](https://sparkle-project.org/) for secure updates. The app bundle includes Sparkle’s acknowledgements and licence.

---

Built for macOS developers who want to spend less time checking repositories and more time working on them.

[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus powers the global shortcut under the MIT licence. The distributed application includes the licence in its Resources folder.
