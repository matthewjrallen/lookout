# Changelog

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
