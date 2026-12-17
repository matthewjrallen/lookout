# Changelog

## Unreleased

## 0.7.2 — Improved repository icon discovery

- Choose a repository icon in a native picker with a row preview, recommendations, source details, image import and SF Symbols.
- Discover local touch icons, favicons, WordPress theme candidates and macOS app icon assets. Rescan configured development and production websites on request.
- Keep chosen images available offline and include them in preference archives. Add WebP support alongside PNG, JPEG, ICO and ICNS.

## 0.7.1 — Back to basics

- Open the native Git Actions menu beside each repository’s Inspector to fetch, pull, push, publish, commit, stash or manage branches and stashes. Unavailable actions stay visible.
- Lookout has retired the GitHub API dashboard, authentication, activity polling, issue and pull request tools, notifications and prompts. Git monitoring, remote browser links and Git credentials continue to work across providers.
- Keep repository personalisation, appearance, shortcuts, commit drafts and local notifications when upgrading. Older preference archives remain importable.

## 0.7.0

- Give unpublished branches, unconfigured upstreams, missing upstreams and repositories without remotes distinct Git status groups. Preserve overlapping working-tree warnings.
- Create a local branch from a GitHub issue with an editable Git-validated name and explicit working-tree and starting-ref selection. Keep a local issue association and offer a non-closing commit or pull request reference.
- Personalise repository names, SF Symbols, imported image icons and accent colours.
- Organise repositories with ordered groups and Lookout tags, combined filters, broader search, custom sorting and Compact, Standard and Expanded layouts.
- Set per-repository local fallback and Git fetch intervals and choose accessible status colours, labels and symbols.
- Transfer selected preferences with versioned JSON, reviewed repository matching and a local recovery snapshot.

## 0.6.5

- Stage and unstage selected files from the Repository Inspector, including mixed changes and unborn branches.
- Review the exact files before Stage All, with explicit inclusion for untracked filenames that may contain secrets.
- Compose a commit with per-branch drafts, configurable templates and a reviewed staged snapshot.
- Run native Git hooks and configured signing. Report differences between the reviewed and committed trees.
- Review and approve the outgoing commit range separately after Commit & Push. Keep the local commit when a push fails.
- Reuse commit messages, inspect signatures and reference GitHub issues from the commit editor.
- Keep staging at file level. Amendment remains deferred.

## 0.6.0

- Added optional github.com integration through GitHub CLI or a Keychain-backed personal access token.
- Added a shared dashboard, repository associations, compact counts and branch-specific workflow and pull request links.
- Added issue and milestone editing, pull request creation and reviews, and confirmed merges with fresh head and policy checks.
- Added read-only Actions jobs and logs, release browsing, editable local Codex prompts and opt-in GitHub notifications.
- Added session caching, rate-limit handling and sanitised GitHub history alongside Git Operation History.
- Fixed vertical layout in dashboard lists and details and kept loaded pages in place during automatic refreshes.
- Added an Issues action that builds one editable Codex prompt from matching issues across every page.
- Made GitHub navigation and repository controls easier to recognise. Added a dedicated GitHub action to the expanded repository toolbar.

## 0.5.3

- Added ten original, built-in theme families with matching Light and Dark palettes. Ember Coast appears first after Native.
- Replaced theme import with a searchable gallery of paired previews and optional separate Light and Dark choices.
- Migrated previous selections to built-in families. Refined contrast for text, focus, selections and Git status indicators.

## 0.5.2

- Pick separate Light and Dark themes that follow the System, Light or Dark appearance setting.
- Browse searchable Lookout previews and optionally import a local Rex theme catalogue.
- Keep existing theme choices as recoverable legacy selections and refine contrast across imported palette surfaces.

## 0.5.1

- Replaced horizontal Settings tabs with a macOS-style sidebar with coloured category icons and keyword search.
- Made Settings resizable with independently scrolling pages, an adaptive menu bar icon grid and remembered window and category state.
- Grouped folders and refresh timing in Monitoring and gave Branches & Stashes its own page.

## 0.5.0

- Search local and remote-tracking branches from the repository row in either presentation mode. Create, switch, track and publish with a separate confirmation.
- Compare branches in the Inspector and Branch Manager. Review upstream availability, worktree usage and tip age. Protect local names and delete individual integrated branches after ancestry checks.
- Inspect shared stashes, create a stash or stash before switching, restore changes with optional staged state and delete a selected stash separately.
- Show ongoing Git operations and detached commits. Preserve reminder age and incoming notification history across branch changes.

## 0.4.0

- Added opt-in macOS alerts for new incoming commits and configurable reminders for unpushed commits and uncommitted changes.
- Added an end-of-day summary with configurable days, time and conditions, plus working hours and quiet periods.
- Added per-repository notification overrides, muting, snoozing and a bounded local history of requests submitted to macOS.
- Added notification actions to inspect a repository, open the preferred editor or snooze. The summary notification opens its detailed report.
- Added a resizable standalone Lookout window with a Dock icon, redocking, startup preferences and shared repository state.

## 0.3.5

- Moved the current Git branch beside the repository name, above status and counts. Long branch names show their full text in a tooltip.
- Added an inline toolbar for the preferred editor, terminal, Finder, remote repository, Copy and More. Click the repository name, branch or status to show or hide it.
- Kept the Inspector and eligible pull or push shortcut available on the collapsed row.

## 0.3.2

- Show the menu bar popover immediately when toggled, including when macOS delays or declines Lookout’s activation request.
- Apply keyboard focus to the visible popover when available and keep native menu tracking and Lookout window handoffs.

## 0.3.1

- Coordinate menu bar popover activation and keyboard focus with AppKit so search, buttons and menus receive input reliably.
- Keep Lookout active when opening Settings, the Repository Inspector, Git operations and other Lookout windows from the popover.

## 0.3.0

- Added Git quick actions in the popover and Repository Inspector, including Fetch All and selectable previews for Pull All and Push All.
- Pull fast-forwards the confirmed branch with a clean working tree. Push sends only approved commits to the named branch. Preview and execution both check the repository and upstream.
- Added shared progress, queued cancellation, per-repository results and a bounded local history with sanitised diagnostics.
- Shared Git metadata coordinates background fetches and user operations. Status and attention counts refresh automatically afterwards.
- Fixed stale status rows when repositories move between groups in the menu bar dropdown. The dropdown and Repository Inspector now show the same monitored changed-file total.

## 0.2.7

- Increased the menu bar attention badge and centred its larger semibold count over the lower-right corner of the Lookout icon. Settings previews show the same badge.

## 0.2.6

- Moved the smaller attention badge onto the lower-right corner of the Lookout icon to reduce the width of the menu bar item when repositories need attention.
- Removed the separate menu bar status symbol and applied the new layout to all five live previews in Settings.

## 0.2.5

- Added Appearance Settings with system, light and dark modes and visual previews for Native and ten colour themes from Dockyard and Relay RSS.
- Applied the selected palette immediately to the popover, inspector and Settings, with optional gradients and support for Reduce Transparency and Increase Contrast.
- Kept Git status indicators and diff colours semantic. Saved appearance choices independently of existing preferences.

## 0.2.1

- Choose from five live menu bar icon previews. A circular repository attention badge and distinct status symbols improve readability.
- Save, open and copy development and live website links for each repository or worktree from the popover and inspector.
- Suggest a development address from supported DDEV project and global settings when editing links.
- Choose a browser for project websites and Git remote links, with the system browser as the default and fallback.

## 0.2.0

- Open a resizable inspector for a repository from its row, context menu, double-click or Command–I.
- Search staged, unstaged, untracked and conflicted files. View read-only unified diffs, copy paths or diff text, open files in the preferred editor and reveal them in Finder.
- Page through commit history, inspect commit messages and first-parent merge diffs, and browse incoming and outgoing commits using the monitor’s effective upstream comparison.
- See Git directories, sanitised fetch and push URLs, check times, remote freshness and copyable troubleshooting details.
- Remember the inspector window frame and diff font size, wrapping, context and whitespace settings.

## 0.1.0

- Open repositories in the preferred editor, Finder or a terminal at the working-tree root. Manage applications with icons, native discovery and an application picker in Developer Tools.
- Open recognised remote repository pages and copy repository paths or sanitised remote and web links. Refresh an individual repository from its actions menu.
- Search cached repository metadata, combine search and status filters, and sort by name, priority, activity or local commit time.
- Pin favourites, group repositories by status or monitored folder, and collapse or hide synchronised repositories.
- Record a global Toggle Lookout shortcut with KeyboardShortcuts, including Hyperkey combinations, and navigate the popover with the keyboard.

## 0.0.2

- Add configurable directory exclusions and persistent per-repository pause, exclusion and restoration.
- Discover nested repositories, linked worktrees and initialised submodules independently.
- Debounce filesystem events for local checks and reconcile discovery after dropped events, wake and volume changes.
- Keep local checks responsive during slow fetches, share eligible worktree fetches and back off after remote failures.
- Show cached and unavailable states, independent check times, and offer native Launch at Login.

## 0.0.1.1

- Detect externally pushed commits on the next scheduled local check and update outgoing and menu bar attention counts automatically, without a manual refresh or another fetch.

## 0.0.1

- Native menu bar popover, Settings and About window for macOS 14 and later.
- Recursive discovery across multiple persisted folders, with overlap deduplication and retention when a folder is unavailable.
- Local Git status, unique repository attention count and upstream commit comparisons with noninteractive background fetches.
- Configurable refresh intervals, wake handling and explicit stale, unknown and unavailable states.
- Sparkle 2.10.1 with signed feeds, release notes and DMGs, and a configurable pre-release channel.
- Universal Apple Silicon and Intel app bundle and drag-and-drop DMG packaging.
