# Lookout development

- Read [README.md](README.md) and its roadmap before making changes. Implement only the requested milestone or feature.
- Maintain the native macOS design language and keep dependencies to a minimum.
- Preserve preferences, backwards compatibility and the bundle identifier `com.matthewjrallen.lookout`.
- Introduce destructive Git operations only with explicit requirements and safeguards. Monitoring must preserve the working tree, index and current branch.
- Keep credentials and private signing keys out of source control, UI, logs and public artifacts. Never generate a new Sparkle signing identity during a normal release.
- Run the relevant tests before completing changes. Record any unverified results.
- Update [CHANGELOG.md](CHANGELOG.md) for each release. Check README roadmap items only after the features are complete and verified.
- Increment the marketing version and use a monotonically increasing build number. Commit and push completed changes to GitHub.
- Publish every completed version as a GitHub pre-release unless explicitly instructed to publish it as stable. Attach the DMG, release notes and checksums.
- Publish the Sparkle appcast and all public verification material to GitHub Pages. Verify the public feed, archives, signatures and download URLs.
- Preserve stable and pre-release channel behaviour. Keep previous signed release archives immutable.
- Report essential validation failures, blockers and outstanding manual steps. Call a release complete only after it meets the release checks in [docs/RELEASING.md](docs/RELEASING.md).
