# Architecture

Lookout targets macOS 14 and later. The SwiftPM executable embeds Sparkle 2.10.1 from its official, checksum-pinned universal XCFramework. It uses KeyboardShortcuts for the global toggle, Apple frameworks for the interface and monitoring, and installed Git for repository checks.

## Discovery and preferences

Discovery runs off the main actor and enumerates directories once per selected root. An exact directory-name rule applies to every matching path component. An absolute rule applies to that directory and its descendants. Git metadata and symlinked descendants are skipped. A working tree can contain a directory or a Git pointer file. Git resolves the canonical working-tree root, the per-worktree metadata directory and the common directory before the first status is accepted. A common directory shared between worktrees does not merge their rows. Git identifies the superproject of an initialised submodule.

Overlapping roots share canonical working-tree paths. Readable scans remove deleted working trees. Unreadable subtrees retain their previous membership and are marked unavailable. Volume notifications and periodic scans reconcile unavailable roots. A filesystem volume identifier, inode and birth time preserve per-repository preferences for moves that retain that identity. On filesystems without these identifiers, preferences match the canonical path.

Lookout retains the existing UserDefaults keys for folders, membership, refresh intervals, menu bar count and Sparkle preferences. It adds keys for directory rules, paused and excluded working trees, and the filesystem event toggle. Only paused repositories persist a cached Git status. Launch at Login reads the system’s registration state through `SMAppService.mainApp`.

## Local monitoring

The accessory application starts monitoring independently of the popover. One native FSEvents stream watches monitored roots and any Git metadata directories outside them. File events route to working-tree paths. Index, HEAD, configuration, local and remote-tracking refs, and packed refs route via the per-worktree and common metadata directories. Changes to Lookout’s private refs, Git objects and lock files are ignored. Directory and Git marker changes reconcile intersecting roots. Dropped events schedule reconciliation and local checks.

Events coalesce for 500 milliseconds, with a one-second limit for continuous activity. The local worker runs up to three checks at a time and serialises local cycles. It reads NUL-delimited Git porcelain v2 and disables optional index writes. It preserves the independent staged, unstaged, untracked and conflict totals. Git comparisons use the configured tracking ref, including packed refs. A newer observed tracking ref can supersede a Lookout fetch snapshot. A later local check reuses the snapshot if the tracking ref is unchanged.

## Remote monitoring and lifecycle

Local fallback checks, discovery and remote work keep independent deadlines. One remote batch runs at a time with up to two in-flight fetches. Worktrees with the same Git directory, remote, effective URL and upstream source share a fetch result. Fetches for different sources in the same common directory run serially. A fetch maps its source explicitly into `refs/lookout/` without updating regular tracking refs or writing `FETCH_HEAD`. Divergence is recomputed for each working tree. Remote results only apply to the same upstream and current local sample.

Git runs with noninteractive credential handling and normal Git transport, certificate and SSH verification. A local subprocess has a 15-second limit and a fetch has a 45-second limit. Timeout or cancellation terminates its process group. Background retries start with a one-minute delay for transient failures or 30 minutes for authentication failures, double on repeated failure, and cap at one hour. Actual attempts follow the configured remote interval. Manual refresh can retry immediately. Failed fetches preserve the last successful fetch timestamp and any available comparison. Successfully reading a local ref does not refresh the network timestamp.

Sleep cancels scheduled work and the event stream. Wake starts one discovery and local reconciliation, and schedules remote work eight seconds later. Fallback scans also recover from missed filesystem or volume notifications.

## Developer workflow

The list builds a projection of monitored repositories. Search and status filters use observed metadata and do not call Git. Grouping chooses the most specific discovered root, and favourites are keyed by the same per-working-tree identity as pause and exclusion records. The list does not change the monitor’s attention count. Sort order, grouping, collapsed groups, synchronised visibility, favourites and search focus use the existing UserDefaults domain.

Local checks reuse Git configuration output to read the first fetch URL for each configured remote and cache only its sanitised copy and supported web forms. Monitoring continues to resolve the actual upstream URL using Git for fetch fingerprints, so Git’s `insteadOf` rules still apply to fetches. The UI uses the configured address for remote actions. HEAD timestamps are read without walking commit history and cached until HEAD changes. Recent activity uses meaningful changes in observed Git status.

Developer Tools resolves installed application bundle identifiers through LaunchServices. A saved choice has a file bookmark and bundle identifier so Lookout can recover a moved, renamed or replaced copy. Lookout passes directory URLs, Warp link components or discrete command-line arguments through NSWorkspace. Unknown terminal bundles have no generic launch fallback because launching an app alone cannot guarantee the starting directory. App choices are scoped to Lookout’s own preferences.

The application delegate registers one Toggle Lookout key-up handler with KeyboardShortcuts and presents the existing NSPopover. A local key monitor routes navigation keys only while that popover has focus. The SwiftPM KeyboardShortcuts 1.15.0 pin supports the standalone Swift toolchain used by the build scripts. Its resources and MIT licence are included in the application bundle.

## Updates

Sparkle performs checking, native presentation, validation, installation and relaunch. The app supplies allowed channels through its delegate. The production feed and trust anchor are compiled into the bundle’s Info.plist. See [RELEASING.md](RELEASING.md).

## Repository inspector

The accessory app owns one resizable AppKit window per inspected working-tree path. Each window hosts SwiftUI views and observes the same monitor as the popover. The inspector header and popover rows read the changed-file total and divergence from the monitor snapshot that also drives the attention badge and groups. Closing the window removes its view and cancels its tasks. The last window frame and diff presentation options use the app’s preference domain. Diffs and commit contents are held in memory for the open view.

Inspection is on demand. A separate two-process limit keeps inspector Git work independent of the monitor’s local and remote queues. Inspector commands use the same cancellable process runner and local timeout, with optional locks, the pager, filesystem monitor hooks and network transports disabled. Changed-file records are parsed as NUL-delimited porcelain v2, with raw path bytes preserved for Git arguments. The inspector checks directly initialised submodules separately so each child’s clean and process filter overrides apply. Those child working-tree changes supplement the file list. The parent’s monitored total counts changes to its tracked Git pointers. Inspect nested submodules individually for their own file changes.

Diffs disable external diff programs and text conversion. Staged changes compare HEAD with the index. Unstaged changes compare the index with the working tree. Conflict previews compare with our side. Submodule diffs show changes to Git commit pointers. Untracked previews read a bounded regular file without following symlinks. Git jobs have bounded output and the native selectable text view limits displayed lines and line length. Selection, repository refresh and diff options have separate request identities so an obsolete request cannot replace a new selection. A new working-tree check keeps the displayed patch visible and offers a reload.

The history and comparison lists use immutable commit IDs from the monitor’s snapshot. Incoming walks the effective upstream minus HEAD. Outgoing walks HEAD minus the effective upstream. A local tracking ref updated by an external push or fetch can supersede a private fetch snapshot without updating the last successful network check time. The inspector does not fetch for navigation. Commit details read actual parents from the commit object so a shallow boundary is distinct from a root commit. A merge diff uses the first parent. Diagnostics report categorised failures and times without exposing raw Git stderr.

## Menu bar appearance and project websites

AppKit draws the selected icon and its overlaid attention badge on the existing status item. The artwork leaves hit testing and accessibility with the status button. Settings uses the same drawing code for previews. The appearance preference changes the status item through observation, while the monitor remains the source of unique repository counts.

Project websites use the same path and per-working-tree identity as favourites. The two optional addresses are validated as HTTP or HTTPS without embedded authentication. The browser setting reuses native application discovery and bookmarks. LaunchServices handles opening validated URLs, with the system default as a fallback for an unavailable selection.

The website editor reads bounded, regular DDEV configuration files off the main actor when opened. It recognises the standard project name, domain and router port, including simple scalar overrides, and offers the result for explicit review. Unsupported syntax, a disabled router or inaccessible files can suppress the suggestion. The editor neither checks service availability nor starts DDEV. Repository scans and monitoring have no DDEV work.

## Colour themes and appearance

`LookoutCore/AppearancePreferences.swift` defines stable lowercase identifiers and the three appearance defaults. Lookout stores theme, mode and gradients in its existing defaults domain. Older profiles have no theme fields and open with Native, System and gradients enabled for colour themes. Unrecognised values fall back independently. Resetting Appearance leaves the monitor, developer tools, shortcuts, menu bar artwork and updater preferences intact.

Each hosted popover or window observes appearance through `ThemedScene` in `Lookout/Theme.swift`. The SwiftUI palette environment resolves semantic tokens from the effective colour scheme and accessibility settings. An AppKit view applies appearance to its own window and clears the override in System mode. This keeps existing windows, list selection and task identities in place. The menu bar artwork itself follows the system menu bar. The appearance fields are outside monitoring and inspector request inputs.

Add a case with a stable identifier and title in `ColourTheme`, then add its light and dark entries in `Theme.swift`. The preview grid reads the case list automatically. Dockyard supplies exact accent, gradient and surface colours for Cinder, Fern, Tidal, Amethyst and Carbon. Relay RSS supplies the exact ink and base surface colours for Graphite, Ember, Phosphor, Glacier and Ultraviolet. Lookout derives the supporting Relay colours from those values. Distil’s system, light and dark preference was reviewed as a native control reference.

The Native palette leaves controls and the popover material to macOS. Increase Contrast uses native surfaces and stronger selection cues. Reduce Transparency keeps surfaces opaque. Both settings disable gradients. Background, list and control tokens leave the diff text surface and Git status colours under their existing semantic styles.

## Explicit Git operations

The app delegate owns one `GitOperationQueue` shared by the popover, Inspector, operations window and settings. Its previews are read-only. It stores the chosen worktree, resolved layout, remote identity, branch and commit comparison. Push previews read the advertised branch at the effective push URL, which can differ from the fetch URL. Divergence comes from local Git objects. When a required comparison cannot be made, the repository is skipped. Review Commits opens the Inspector with the same commit range as the preview.

Execution shares `GitClient` and its noninteractive process runner. The monitor uses a common-directory lease around its remote commands, and the explicit queue waits for the lease before revalidating and running a command. Local and remote monitoring results from earlier operations are invalidated per working tree. Related worktrees are reconciled when the lease is released. Unrelated monitoring continues, and file events use the normal coalescing path. Fetch All deduplicates matching worktrees by common directory, remote, effective URL and refspecs. Explicit fetches run with up to two workers. Only one pull or push runs at a time. Remote commands share a two-process limit across monitoring and explicit actions.

Explicit fetch supplies validated refspecs limited to the named remote’s tracking namespace. It ignores the configured refmap because Git can otherwise add implicit destinations. It leaves tags and pruning disabled, and updates tracking refs atomically. A pull fetches the exact upstream branch and compares the received commit to the confirmed commit. After checking the working tree again it runs a fast-forward-only merge of that object, with autostash, ignored-file overwrite and submodule recursion disabled. A push supplies the confirmed object ID and one explicit destination ref, with mirror, automatic upstream setup, tag following and submodule recursion disabled. Git enforces a non-force push, invokes Git hooks and honours remote policies. Before each write Lookout rechecks the relevant branch, HEAD, upstream, status, Git metadata and endpoint. Keep external Git clients idle in a working tree during a pull. An external Git command can act independently of Lookout’s lease.

The monitor continues to use its private refs for background checks. The explicit operation returns the observed branch commits and time. Reconciliation uses that observation for the matching upstream and endpoint, and keeps ordinary ref changes that were observed later. A successful fetch outside the upstream can update the explicit fetch time while the upstream comparison retains its own freshness. The Inspector, dropdown, group projection and badge all reflect the resulting monitor snapshot. Nested submodule file details remain supplemental to the parent’s monitored count.

The queue holds active results in memory. A bounded local journal stores finished results and recent unfinished work in the existing UserDefaults domain. On relaunch, unfinished queued items are recorded as cancelled and previously running items as uncertain. History holds at most 200 entries and defaults to 30 days. It records sanitised destination information and categorised messages, without retaining raw command output. Cancelling a batch stops queued repositories. Active commands finish or reach the process timeout, and Lookout checks the actual state without undoing work.
