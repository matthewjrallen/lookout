# Architecture

Lookout targets macOS 14 and later. The SwiftPM executable embeds Sparkle 2.10.1 from its official, checksum-pinned universal XCFramework. It uses KeyboardShortcuts for the global toggle, Apple frameworks for the interface and monitoring, and installed Git for repository checks.

## Discovery and preferences

Discovery runs off the main actor and enumerates directories once per selected root. An exact directory-name rule applies to every matching path component. An absolute rule applies to that directory and its descendants. Git metadata and symlinked descendants are skipped. A working tree can contain a directory or a Git pointer file. Git resolves the canonical working-tree root, the per-worktree metadata directory and the common directory before the first status is accepted. A common directory shared between worktrees does not merge their rows. Git identifies the superproject of an initialised submodule.

Overlapping roots share canonical working-tree paths. Readable scans remove deleted working trees. Unreadable subtrees retain their previous membership and are marked unavailable. Volume notifications and periodic scans reconcile unavailable roots. A filesystem volume identifier, inode and birth time preserve per-repository preferences for moves that retain that identity. On filesystems without these identifiers, preferences match the canonical path.

Lookout retains the existing UserDefaults keys for folders, membership, refresh intervals, menu bar count and Sparkle preferences. It adds keys for directory rules, paused and excluded working trees, and the filesystem event toggle. Only paused repositories persist a cached Git status. Launch at Login reads the system’s registration state through `SMAppService.mainApp`.

Repository customisations and monitoring overrides use the same opaque working-tree identity as notification routing. A UUID identifies each group and Lookout tag. A working tree stores one optional group UUID and a set of tag UUIDs. Groups keep their persisted order, and synthetic section identifiers keep expansion independent of repository row identity. A profile from 0.6.5 defaults to Standard rows, its existing grouping choice and inherited monitoring intervals. Content-addressed PNG files live in Application Support.

## Repository icon discovery

The repository icon library runs outside the main actor and the Git monitor. It caches successful and empty local results by repository path. The scanner opens directory entries relative to the resolved root, skips symlinks and common dependency and build directories, and caps depth, directory entries, image decodes and time spent traversing. Xcode app icon sets use macOS or universal image entries from `Contents.json`. WordPress theme images retain their project-relative theme path and appear as manual alternatives.

Automatic selection prefers suitable local Apple Touch Icons, high-quality local favicons and site icons, and then macOS app icons. App assets take priority for recognised application projects. Previously found website images rank next, followed by local ICO or other small local icons and the folder symbol. Each group ranks square images and then larger dimensions first.

Only **Rescan Icons** requests website resources. A scan checks the configured development and production addresses separately with ephemeral, bounded HTTP requests and standard TLS validation. It parses icon declarations and web manifests as text, accepts linked HTTP(S) resources and uses the conventional root favicon as a fallback. It limits redirects and omits cookies, stored credentials and authentication challenges. The most recent usable icon from each website is cached on disk per repository and address. A failed scan retains that copy.

ImageIO validates PNG, JPEG, WebP, ICO and ICNS, selects the best suitable ICO or ICNS representation, and produces bounded PNG thumbnails up to 128 pixels per side with transparency. SHA-256 identifies thumbnail content and collapses duplicates within each source while retaining distinct website and theme origins. Confirmed manual images continue to use content-addressed Application Support storage. Optional origin metadata survives preference transfers.

## Local monitoring

The accessory application starts monitoring independently of the popover. One native FSEvents stream watches monitored roots and any Git metadata directories outside them. File events route to working-tree paths. Index, HEAD, configuration, local and remote-tracking refs, and packed refs route via the per-worktree and common metadata directories. Changes to Lookout’s private refs, Git objects and lock files are ignored. Directory and Git marker changes reconcile intersecting roots. Dropped events schedule reconciliation and local checks.

Events coalesce for 500 milliseconds, with a one-second limit for continuous activity. The local worker runs up to three checks at a time and serialises local cycles. It reads NUL-delimited Git porcelain v2 and disables optional index writes. It preserves the independent staged, unstaged, untracked and conflict totals. Git comparisons use the configured tracking ref, including packed refs. A newer observed tracking ref can supersede a Lookout fetch snapshot. A later local check reuses the snapshot if the tracking ref is unchanged.

## Remote monitoring and lifecycle

Local fallback checks, discovery and remote work keep independent deadlines. One remote batch runs at a time with up to two in-flight fetches. Worktrees with the same Git directory, remote, effective URL and upstream source share a fetch result. Fetches for different sources in the same common directory run serially. A fetch maps its source explicitly into `refs/lookout/` without updating regular tracking refs or writing `FETCH_HEAD`. Divergence is recomputed for each working tree. Remote results only apply to the same upstream and current local sample.

Git runs with noninteractive credential handling and normal Git transport, certificate and SSH verification. A local subprocess has a 15-second limit and a fetch has a 45-second limit. Timeout or cancellation terminates its process group. Background retries start with a one-minute delay for transient failures or 30 minutes for authentication failures, double on repeated failure, and cap at one hour. Actual attempts follow the configured remote interval. Manual refresh can retry immediately. Failed fetches preserve the last successful fetch timestamp and any available comparison. Successfully reading a local ref does not refresh the network timestamp.

Sleep cancels scheduled work and the event stream. Wake starts one discovery and local reconciliation, and schedules remote work eight seconds later. Fallback scans also recover from missed filesystem or volume notifications.

Per-working-tree local and remote deadlines use the last observed sample or attempt and the effective interval. One scheduler chooses the nearest deadline across repositories and discovery. Due repositories use the existing worker limits and shared remote-observation batches. Manual refresh, filesystem events and wake continue to trigger reconciliation. Appearance and organisation changes leave scheduling preferences unchanged.

## Developer workflow

The list builds a projection of monitored repositories. Search and status filters use observed metadata and do not call Git. Grouping chooses the most specific discovered root, and favourites are keyed by the same per-working-tree identity as pause and exclusion records. The list does not change the monitor’s attention count. Sort order, grouping, collapsed groups, synchronised visibility, favourites and search focus use the existing UserDefaults domain.

With no configured upstream, local checks distinguish repositories with no remote and check exact known remote-tracking branch names. An unpublished label describes that local evidence. An exact fetch diagnostic confirming a missing remote ref is distinct from a missing local ref or a transport failure. Uncommitted work and unresolved operations take precedence in Git Status grouping. Collapsed custom groups retain rows with attention conditions and check failures.

The popover keeps one expanded repository by working-tree ID. The summary has separate controls for expansion and branch selection beside the Inspector and Git buttons. A flat list keeps row identity during group moves, so the branch and status can update in place while the toolbar is open. Hiding the repository clears expansion. A fresh presentation clears it before AppKit requests keyboard focus. The toolbar uses cached repository data and shares clipboard, remote link and developer tool actions with the existing menus.

Local checks reuse Git configuration output to read the first fetch URL for each configured remote and cache only its sanitised copy and supported web forms. Monitoring continues to resolve the actual upstream URL using Git for fetch fingerprints, so Git’s `insteadOf` rules still apply to fetches. The UI uses the configured address for remote actions. HEAD timestamps are read without walking commit history and cached until HEAD changes. Recent activity uses meaningful changes in observed Git status.

Developer Tools resolves installed application bundle identifiers through LaunchServices. A saved choice has a file bookmark and bundle identifier so Lookout can recover a moved, renamed or replaced copy. Lookout passes directory URLs, Warp link components or discrete command-line arguments through NSWorkspace. Unknown terminal bundles have no generic launch fallback because launching an app alone cannot guarantee the starting directory. App choices are scoped to Lookout’s own preferences.

The status item button and the single KeyboardShortcuts key-up handler share the popover toggle. The artwork overlay passes hit testing through to the status item. PopoverPresentation captures the previous app, requests activation when needed and shows the native transient popover on the same toggle. Activation, popover and key-window events set keyboard focus for the visible popover only. The coordinator requests key status at most once per opening and sends the search-focus event once the popover becomes key. The local keyboard monitor gives native menus precedence and is removed when closing begins.

Version 0.3.0 showed the popover immediately and tried twice to make it key. Version 0.3.1 queued presentation until AppKit confirmed activation. An unfulfilled activation request left the popover hidden, and the next toggle cancelled the queued presentation. Version 0.3.2 removes that queue. A late activation notification can update focus only for a popover that is still open.

Native outside dismissal, explicit dismissal and handoff to another Lookout interface retain separate paths. Only explicit dismissal can restore the previous app, after closure and while Lookout is still active with no other visible key-capable window. A handoff or application deactivation clears any restoration request. The SwiftPM KeyboardShortcuts 1.15.0 pin supports the standalone Swift toolchain used by the build scripts. Its resources and MIT licence are included in the application bundle.

## Updates

Sparkle performs checking, native presentation, validation, installation and relaunch. The app supplies allowed channels through its delegate. The production feed and trust anchor are compiled into the bundle’s Info.plist. See [RELEASING.md](RELEASING.md).

## Repository inspector

The accessory app owns one resizable AppKit window per inspected working-tree path. Each window hosts SwiftUI views and observes the same monitor as the popover. The inspector header and popover rows read the changed-file total and divergence from the monitor snapshot that also drives the attention badge and groups. Closing the window removes its view and cancels its tasks. The last window frame and diff presentation options use the app’s preference domain. Diffs and commit contents are held in memory for the open view.

Inspection is on demand. A separate two-process limit keeps inspector Git work independent of the monitor’s local and remote queues. Inspector commands use the same cancellable process runner and local timeout, with optional locks, the pager, filesystem monitor hooks and network transports disabled. Changed-file records are parsed as NUL-delimited porcelain v2, with raw path bytes preserved for Git arguments. The inspector checks directly initialised submodules separately so each child’s clean and process filter overrides apply. Those child working-tree changes supplement the file list. The parent’s monitored total counts changes to its tracked Git pointers. Inspect nested submodules individually for their own file changes.

Diffs disable external diff programs and text conversion. Staged changes compare HEAD with the index. Unstaged changes compare the index with the working tree. Conflict previews compare with our side. Submodule diffs show changes to Git commit pointers. Untracked previews read a bounded regular file without following symlinks. Git jobs have bounded output and the native selectable text view limits displayed lines and line length. Selection, repository refresh and diff options have separate request identities so an obsolete request cannot replace a new selection. A new working-tree check reloads the selected file’s patch while commit diffs retain their immutable source.

The history and comparison lists use immutable commit IDs from the monitor’s snapshot. Incoming walks the effective upstream minus HEAD. Outgoing walks HEAD minus the effective upstream. A local tracking ref updated by an external push or fetch can supersede a private fetch snapshot without updating the last successful network check time. The inspector does not fetch for navigation. Commit details read actual parents from the commit object so a shallow boundary is distinct from a root commit. A merge diff uses the first parent. Diagnostics report categorised failures and times without exposing raw Git stderr.

## Menu bar appearance and project websites

AppKit draws the selected icon and its overlaid attention badge on the existing status item. The artwork leaves hit testing and accessibility with the status button. Settings uses the same drawing code for previews. The appearance preference changes the status item through observation, while the monitor remains the source of unique repository counts.

Project websites use the same path and per-working-tree identity as favourites. The two optional addresses are validated as HTTP or HTTPS without embedded authentication. The browser setting reuses native application discovery and bookmarks. LaunchServices handles opening validated URLs, with the system default as a fallback for an unavailable selection.

The website editor reads bounded, regular DDEV configuration files off the main actor when opened. It recognises the standard project name, domain and router port, including simple scalar overrides, and offers the result for explicit review. Unsupported syntax, a disabled router or inaccessible files can suppress the suggestion. The editor neither checks service availability nor starts DDEV. Repository scans and monitoring have no DDEV work.

## Colour themes and appearance

`LookoutCore/AppearancePreferences.swift` stores stable family identifiers, the optional split selection, mode and gradients in the existing defaults domain. Older profiles have no theme fields and open with Native, System and gradients enabled for colour themes. Unrecognised values fall back independently. Resetting Appearance leaves the monitor, developer tools, shortcuts, menu bar artwork and updater preferences intact.

Each hosted popover or window observes appearance through `ThemedScene` in `Lookout/Theme.swift`. The SwiftUI palette environment resolves semantic tokens from the effective colour scheme and accessibility settings. An AppKit view applies appearance to its own window and clears the override in System mode. This keeps existing windows, list selection and task identities in place. The menu bar artwork itself follows the system menu bar. The appearance fields are outside monitoring and inspector request inputs.

`LookoutCore/ColourThemes.swift` defines paired sRGB seeds for the ten built-in families. It derives supporting surfaces, focus, selection and readable foregrounds once for each pair. Semantic Git inks use separate hue anchors and are checked against the theme’s surfaces. Native and Increase Contrast use system colours. Lookout’s native diff view retains its plus and minus markers and system diff colours.

Appearance preferences use a single family by default. An optional split preserves independent Light and Dark selections. The themed scene resolves the current palette from either macOS appearance or the forced appearance mode. Existing hosted windows observe the same preferences without changing application activation or restarting their services. A one-time migration resolves saved identifiers and discards the obsolete Lookout cache. No parser or file access is required. [Theme catalogue and migration](THEMES.md)

## Explicit Git operations

The app delegate owns one `GitOperationQueue` shared by the popover, Inspector, operations window and settings. Its previews are read-only. It stores the chosen worktree, resolved layout, remote identity, branch and commit comparison. Push previews read the advertised branch at the effective push URL, which can differ from the fetch URL. Divergence comes from local Git objects. When a required comparison cannot be made, the repository is skipped. Review Commits opens the Inspector with the same commit range as the preview.

Execution shares `GitClient` and its noninteractive process runner. The monitor uses a common-directory lease around its remote commands, and the explicit queue waits for the lease before revalidating and running a command. Local and remote monitoring results from earlier operations are invalidated per working tree. Related worktrees are reconciled when the lease is released. Unrelated monitoring continues, and file events use the normal coalescing path. Fetch All deduplicates matching worktrees by common directory, remote, effective URL and refspecs. Explicit fetches run with up to two workers. Only one pull or push runs at a time. Remote commands share a two-process limit across monitoring and explicit actions.

Explicit fetch supplies validated refspecs limited to the named remote’s tracking namespace. It ignores the configured refmap because Git can otherwise add implicit destinations. It leaves tags and pruning disabled, and updates tracking refs atomically. A pull fetches the exact upstream branch and compares the received commit to the confirmed commit. After checking the working tree again it runs a fast-forward-only merge of that object, with autostash, ignored-file overwrite and submodule recursion disabled. A push supplies the confirmed object ID and one explicit destination ref, with mirror, automatic upstream setup, tag following and submodule recursion disabled. Git enforces a non-force push, invokes Git hooks and honours remote policies. Before each write Lookout rechecks the relevant branch, HEAD, upstream, status, Git metadata and endpoint. Keep external Git clients idle in a working tree during a pull. An external Git command can act independently of Lookout’s lease.

The monitor continues to use its private refs for background checks. The explicit operation returns the observed branch commits and time. Reconciliation uses that observation for the matching upstream and endpoint, and keeps ordinary ref changes that were observed later. A successful fetch outside the upstream can update the explicit fetch time while the upstream comparison retains its own freshness. The Inspector, dropdown, group projection and badge all reflect the resulting monitor snapshot. Nested submodule file details remain supplemental to the parent’s monitored count.

The queue holds active results in memory. A bounded local journal stores finished results and recent unfinished work in the existing UserDefaults domain. On relaunch, unfinished queued items are recorded as cancelled and previously running items as uncertain. History holds at most 200 entries and defaults to 30 days. It records sanitised destination information and categorised messages, without retaining raw command output. Cancelling a batch stops queued repositories. Active commands finish or reach the process timeout, and Lookout checks the actual state without undoing work.

## Notifications and reminders

The notification service observes the monitor on the main actor. It uses the completed working-tree sample and effective upstream comparison, including ordinary tracking refs updated outside Lookout and reconciliation after a quick action. The existing comparison process streams exact divergence counts and keeps the latest incoming object IDs, so notification rules need no separate Git process or fetch. Rules defer repositories while a Lookout Git operation is active.

An incoming baseline is kept per working tree and effective comparison scope. The rules recognise same-count changes by object ID, retain recently seen IDs to suppress repeats after a pull or rewind, and discard pending IDs once the monitor has observed their resolution. The monitor keeps up to 128 incoming IDs per comparison and notification rules retain up to 256 previously observed IDs per repository. Large history rewrites that extend beyond that history may surface commits again. Stale network samples cannot establish or trigger an incoming alert. Local tracking refs can reconcile outgoing state offline.

Reminders persist the first observation and the last successful submission for each unresolved condition. Further edits and commits keep the original reminder age. Each branch keeps its own episodes. Changing its upstream restarts the comparison episode. Mute and snooze gate submission while leaving monitoring and age tracking active. Repository preference keys use a digest of the monitor's per-working-tree identity or canonical-path fallback.

The service submits immediate UserNotifications requests using ordinary interruption behaviour. It coalesces eligible repository alerts, limits batches to one per minute, and re-evaluates deferred conditions from current snapshots. The app records requests accepted or rejected by macOS in a separate, bounded local history. Notification actions contain an opaque repository ID and delegate to existing Inspector or editor entry points. No action writes to Git.

Daily summaries are created at delivery time from monitored samples. Local calendar rules handle workdays, overnight hours, quiet periods and daylight saving time. A single timer is rearmed around due reminders, snooze expiries and daily deadlines. Workspace sleep and clock or time zone changes cancel the previous deadline. Wake waits for fresh local observations, and a scheduled summary can run within ten minutes while permitted by working hours. Persisted local day keys prevent duplicate summaries across relaunches.

## Standalone presentation

The menu bar popover and the resizable AppKit main window host the same SwiftUI repository interface and share its query, filter, selection and expansion state. They share the monitor, Git operation queue, notification service, updater and one global shortcut registration. The popover retains its established focus coordinator. A handoff closes it without restoring the previously active app. The main window owns its keyboard event monitor only while it exists and uses normal window levels and native controls.

The activation policy changes to regular while the main window exists and returns to accessory on closure. Clicking the status item restores the existing window while undocked, including when minimised. The toolbar redocks and reopens the popover with its current selection. Close and Command–W redock with the popover closed. Secondary windows keep their own lifecycle. The main frame is restored within an available display.

## Branch intelligence and stashes

The app delegate owns one BranchWindows coordinator for both presentations and the Inspector. Each manager follows a working-tree identity and is released on closure. Name, branch, status and Git buttons have independent hit targets. The selector gives its native search field the field editor when the child popover gains a window. Inspector views reset their request state when the checked-out branch or HEAD changes.

Ordinary porcelain checks ask for the stash count and inspect operation markers at the resolved per-worktree directory. Common metadata and stash reflog events also invalidate linked worktrees. Detailed branch data uses bounded, offline Git inspection only while requested. The selector skips the integration ancestry query. Managers refresh from completed monitor samples, including filesystem invalidations. Two process slots limit inspection. A 128-entry cache keys comparison results by working tree and both object IDs. The monitor's upstream counts and network freshness remain independent.

Branch preferences use the same stable working-tree digest as notifications. Rules keep separate reminder and incoming observations per branch, migrating the previous observation from 0.4.0. Inactive branches expire after 30 days without observations. Saving changes can end a dirty episode. No stash content or age is used to schedule notifications.

A BranchPlan binds the confirmation to the repository layout and identity, local and target commits, relevant refs, configuration digest, index entries, porcelain, working changes and untracked file metadata. Stash actions re-read the common stash stack. Review data stays in memory. The Git operation queue acquires its existing common-directory lock, validates the plan again, runs Git without retrying and reconciles the worktrees. The bounded journal retains outcomes and object IDs. Stash and Switch journals the saved object before attempting the switch.

Publication requires an absent remote ref. The push specifies one immutable source and an explicit destination, disables force, automatic tracking, mirror, follow-tags and submodule recursion, and adds Git's empty expected-value lease for that destination only. This rejects even an ordinary fast-forward if a concurrent publisher wins the race. Tracking setup is separate and verified. Deletion requires integration ancestry with replacement objects disabled and uses ordinary branch -d. The branch's upstream alone cannot establish integration.

Stash review uses the base, index, working and optional untracked trees. Apply uses the object ID and retains the stash. Drop verifies the ordered stack and selected ID immediately before using Git's positional drop and checks the remaining stack. External clients do not participate in Lookout's lock. In particular, the Git CLI offers no atomic compare-and-drop by stash ID. Keep other clients idle during writes and investigate uncertain outcomes before continuing.

## Settings window

One resizable AppKit window hosts a SwiftUI sidebar and the selected content view. The Settings window has its own autosave frame and clamps the restored rectangle to an available display. The app delegate retains the window and shares it across the menu bar, standalone and notification entry points.

The sidebar uses native list selection and filters an in-memory index of category names and keywords. Settings navigation persists only the category identifier. Selecting a result or opening Settings from a notification clears the filter. The window uses the existing theme environment and binds displayed pages to the shared preference and service instances.

## Repository actions

The repository row uses a native AppKit pull-down menu. Its eight commands derive availability from the observed working tree, upstream, remotes and queue state. Opening the menu reads no network data. The Inspector, branch windows and existing operation queue own review and execution. Read-only managers remain available during queued operations.

## Working tree management

The Changes section uses the Inspector’s existing NUL-delimited status, literal path representation and selectable diff view. It reloads the selected bounded preview when the monitor completes a new working-tree sample. Composition lives in the Inspector and stores drafts by repository identity and branch in the local preference domain. Drafts and Git hook output are outside the operation journal.

The shared operation queue serialises confirmed index and commit changes with other Git writes. Under the common-directory lease, Lookout rechecks the worktree layout, identity, branch, HEAD, operation markers and index. It takes Git’s per-worktree index lock, copies the index to a private directory and runs native Git with that reviewed index. Stage and unstage compare the resulting entries against the approved path set before replacing the real index. Commit hooks inherit the reviewed index and use Git’s normal hook and signing configuration. Lookout reconciles the index and compares the resulting commit’s parent and staged delta. A hook-induced tree change stops Commit & Push and appears as a partial result. A failed or interrupted reconciliation can leave a private index copy in the Git directory for recovery. An abrupt application exit can leave Git’s index lock in place until inspected.

Commit & Push uses the existing single-branch push review. It checks the effective push endpoint and advertised remote commit again after the local commit. It requires approval of the refreshed outgoing range and uses the normal non-force push. A different destination or remote tip stops the combined workflow. The local commit remains available for a fresh push or explicit branch publication.

## Preference transfer

The preference archive uses typed JSON fields. Matching uses working-tree, path and sanitised remote signals. The preview requires a user mapping when the evidence is ambiguous. Decoding, file I/O and raster validation run off the main actor. Lookout saves a local snapshot before applying validated data to the normal preference services. See [Preference transfer](PREFERENCES.md) for the format and exclusions.
