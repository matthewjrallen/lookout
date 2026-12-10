# Architecture

Lookout targets macOS 14 and later. The SwiftPM executable embeds Sparkle 2.10.1 from its official, checksum-pinned universal XCFramework. The rest of the runtime uses Apple frameworks and installed Git.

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

## Updates

Sparkle performs checking, native presentation, validation, installation and relaunch. The app supplies allowed channels through its delegate. The production feed and trust anchor are compiled into the bundle’s Info.plist. See [RELEASING.md](RELEASING.md).
