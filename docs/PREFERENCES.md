# Lookout preference transfer

Open **Settings → Import & Export**. Select the categories to include when exporting. Local paths and monitored folders are optional and can reveal usernames, project names and directory layout. Review any file before sharing it.

## Format

Lookout 0.7.2 writes UTF-8 JSON with `schemaVersion` set to 1 and the originating `lookoutVersion`. Optional top-level objects cover appearance, repository display, groups and tags, repository records, global monitoring, notifications, commit and branch preferences, developer application bundle identifiers and the global shortcut. `monitoredFolders` is present only when paths are selected. When repository image icons are included, `icons` maps SHA-256 identifiers to base64 PNG data. Lookout validates the length, identifiers, image types and dimensions before applying the file. A manually chosen image may include its source type, relative project path or website address without its query or fragment, and original dimensions and format. Older archives can omit this metadata. The maximum file size is 20 MB.

The exporter uses an explicit list of preference fields. It excludes credentials, Keychain items, authentication state, commit drafts, private issue content, cached responses, source files, Git history, operation logs and application bookmarks. Per-repository notification overrides and snoozes remain local. Exported repository records use opaque working-tree identifiers and hashes of recognised, sanitised remote identities. Personal names and group names are user-entered text.

## Review and apply

Select the categories you want to import. Lookout matches a repository by its stable local identity, eligible matching path or recognised remote identity. A remote can belong to more than one clone or linked worktree. Choose the intended working directory explicitly when the preview shows multiple matches or no automatic match. Unmapped records are skipped. Local folders start unselected. Choose each folder you recognise before Lookout checks its accessibility and adds it.

**Merge Selected Categories** keeps existing names, icons, colours, primary groups and interval overrides where set, adds missing values and combines tag memberships. Common group and tag names are matched case- and accent-insensitively. Selected single-value preferences such as the display mode take the imported value. **Replace Selected Categories** asks for confirmation before replacing the selected collections and the records mapped in the preview. Group definitions removed by replacement move affected repositories to Ungrouped.

Lookout saves a local recovery snapshot before applying a file. **Restore Recovery Snapshot…** restores the settings from before the last import. macOS notification permission remains local. Developer application preferences apply when a compatible app with the exported bundle identifier is installed.

Repository icons use bounded local raster decoding. Lookout supports PNG, JPEG, ICO and ICNS input, creates a maximum 128-pixel copy and keeps the copy in Application Support. Automatic discovery checks common local favicon and app-icon paths. SVG input and remote image discovery are unavailable in this release.

Version 0.7.1 reads schema 1 files from 0.7.0, ignoring retired GitHub display, refresh and issue-naming fields. On upgrade, Lookout removes its own GitHub token, integration preferences, issue associations and GitHub history. Existing Git credentials, local branches and commit drafts stay available.
