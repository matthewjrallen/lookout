# Lookout — Development instructions

These instructions apply to all work in this repository, including changes made by Codex. Read them before modifying code. Follow any more specific instructions in nested AGENTS.md files, without bypassing the repository-wide Git, release or safety requirements below.

## Project

- Lookout is a lightweight native macOS Git companion for repository awareness, safe Git operations and developer tool navigation. Prioritise reliability and minimal background resource use. Keep project management and hosting-provider API clients outside the application.
- Repository: https://github.com/matthewjrallen/lookout
- Default branch: `main` (protected).
- Bundle identifier: `com.matthewjrallen.lookout`.
- Preserve the established Swift/SwiftUI/AppKit architecture, macOS 14 minimum, and Apple Silicon and Intel support unless an explicit task changes these requirements.
- Read [README.md](README.md), its roadmap, [CHANGELOG.md](CHANGELOG.md), [docs/RELEASING.md](docs/RELEASING.md) and relevant testing/architecture documentation before beginning work.
- Implement only the requested milestone, feature or fix; do not silently expand scope.

## Mandatory Git and pull request workflow

All changes, including documentation, release metadata, workflow files and hotfixes, must be developed on a separate branch and submitted through a pull request targeting `main`.

1. Inspect the current branch, working tree, existing commits and remote configuration. Preserve the user's uncommitted work. Never discard, overwrite or silently stash it.
2. Fetch the latest `origin/main`. Start a new task branch from that revision. If the current checkout contains unrelated work, use a separate worktree or otherwise isolate the task safely. If continuing an existing task or PR, reuse its branch rather than creating a duplicate.
3. Name branches according to the following conventions:
   - `release/<version>` — planned versioned updates (e.g. `release/0.0.2`).
   - `hotfix/<version>` — dedicated hotfix releases.
   - `feature/<short-description>` — standalone features.
   - `fix/<short-description>` — standalone bug fixes.
   - `docs/<short-description>` — documentation-only changes.
4. Implement the requested changes on the task branch. Review the diff for unrelated changes and secrets.
5. Run relevant tests and update documentation, changelog and version metadata as applicable.
6. Commit only task-related changes, using clear commit messages. Push the task branch to GitHub.
7. Open a pull request against `main` (or update the existing PR). Include a summary, implementation details, testing results, known limitations, release impact and any manual steps. Link relevant issues if available.
8. Leave the PR open for Matthew Allen to review and merge. Report its URL and the branch name. Do not merge, enable auto-merge, approve on the owner's behalf, or bypass protection rules unless Matthew explicitly instructs you to merge that PR.

Never commit or push changes directly to `main`. Never force-push `main`, delete it, disable branch protection or use administrative bypasses. Avoid rewriting published task history. Do not use destructive Git commands to resolve conflicts or remove the user's work. If branch creation, push or PR creation fails, report the blocker; never fall back to pushing directly to `main`.

### Separate development and release phases

- Before merge: build, test, prepare release metadata, and open the PR. Local test packages and non-production CI artifacts are permitted. Do not publish a production release, create/push a production version tag, or change the production Sparkle feed.
- After merge: a versioned release may be published only from the exact reviewed commit now on `main`, through the established release workflow. A merged versioned release PR may trigger a configured release workflow or a subsequent explicitly requested release session. Do not assume a workflow ran successfully; verify it.
- Automatic publication requires the protected production signing environment and explicit opt-in through `LOOKOUT_AUTOMATIC_RELEASE`. Only same-repository `release/<version>` pull requests merged to `main` qualify. The reviewed commit must introduce the matching version and a higher build number.
- Documentation-only or non-versioned PRs must not automatically produce app releases.
- If a release needs further source changes after merge, use another branch and PR. Never amend `main` directly or move an existing release tag.
- These rules supersede old direct-to-main instructions. If any release script or documentation conflicts, correct it on the task branch and include the correction in the PR.

## Development standards

- Maintain native macOS design, light/dark appearance, accessibility and keyboard usability.
- Keep the menu bar and standalone window on the same repository interface and services. Closing the main window returns Lookout to accessory mode while monitoring continues. Only explicit redocking reopens the popover. Secondary window closure leaves the main presentation mode in place.
- Notification permissions require explicit opt-in. Base notifications on the existing monitor and keep their actions limited to navigation, opening the preferred editor and snoozing.
- Prefer Apple frameworks and minimal dependencies. Preserve existing dependency pins unless changes are justified.
- Keep the menu bar app responsive; run Git commands and network operations away from the main thread, with cancellation, timeouts and bounded concurrency.
- Preserve user preferences, monitored folders, backwards compatibility and the bundle identifier across updates.
- Do not add telemetry, analytics, mandatory accounts or subscriptions.
- Do not choose or change the project's software licence without the owner's approval.
- Do not log or expose credentials, private signing keys, sensitive remote URLs or private repository contents.

## Git monitoring and safety

- Monitoring must preserve monitored repositories' working files, index, current branch and local branch history. Only intentional, documented Git metadata/reference updates needed for monitoring are allowed.
- Never automatically commit, stage, push, pull, merge, rebase, stash, reset, discard changes or switch branches. Background monitoring and its manual refresh button are read-only for working files, indexes and local branches.
- Explicit Git quick actions can fetch to ordinary tracking refs. After the user reviews and confirms the target and commits, they can perform a fast-forward-only pull or a single-branch non-force push. Revalidate immediately before execution, preserve hook and transport safeguards, and reconcile status without retrying writes.
- Branch and stash writes require an explicit user request, a reviewed plan and fresh validation under the shared Git directory lease. Permit non-force switches, local creation or tracking, publication to an absent destination, ordinary deletion of proven integrated local branches, and individual stash creation, application or deletion. Stash and Switch verifies the new stash before switching. Never automatically restore or drop it. Keep background checks read-only for worktrees, the index and local branches.
- Staging, unstaging and commit creation require explicit user action. Use reviewed literal paths, revalidate the index under the shared Git directory lease, and preserve working-tree contents when unstaging. Stage All previews the exact paths and requires deliberate inclusion of suspicious untracked filenames.
- Commit only the reviewed staged contents on the verified branch. Preserve applicable Git hooks and signing, reconcile changes made by hooks and surface uncertain outcomes. Commit & Push must reuse the independently reviewed single-branch push or Publish Branch workflow. Preserve a successful local commit if the push fails.
- Use machine-readable Git output and handle arbitrary valid filenames, custom remotes, non-main branches, missing upstreams, detached HEAD and empty repositories.
- Local checks must recalculate ahead/behind status against appropriate locally available upstream references, including after external pushes, and must not depend solely on cached remote comparison results. Preserve remote freshness separately; local success is not proof of a successful network fetch. Reconcile Lookout-specific fetch references with normal tracking references without replacing newer results with stale data.
- Distinguish clean/synchronised, uncommitted, ahead, behind, diverged, unknown and stale states. Support overlapping statuses and count each affected repository only once in the overall attention count.
- Keep automatic monitoring active when the menu bar popover is closed. Respect configured intervals and avoid redundant network fetches, authentication prompts and overlapping refresh cycles.
- Respect Git authentication, SSH host-key verification and TLS certificate validation. Do not weaken security to make remote checks succeed.
- Handle inaccessible directories, overlapping roots, symbolic links and unusual Git layouts safely. Never delete monitored user files.

## Testing and documentation

- Run `scripts/test.sh` and any relevant existing tests; consult [docs/TESTING.md](docs/TESTING.md). Add regression tests for bugs and tests for new functionality.
- Use temporary repositories and local bare remotes for Git tests. Never modify the user's real projects to test monitoring or write operations.
- Test automatic detection of edits, staging, commits, pushes and pulls, including external pushes without manual refresh or an additional network fetch when the local tracking reference has updated.
- Test stale and failed remote checks, concurrent refreshes, persistence and menu bar attention counts where relevant.
- Build and test on macOS where available. Verify native UI behaviour and packaging if affected. Do not report unperformed tests as passed.
- Update `CHANGELOG.md` for each release, and update README roadmap checkboxes only for completed and verified features. Keep future milestones intact.
- Maintain release notes, build instructions, known limitations and technical documentation. Update `docs/RELEASING.md` to reflect the PR-first workflow if it still instructs direct commits to main.

## Versioning and packaging

- Inspect existing versions, tags and release scripts before choosing metadata. Do not invent a release version or conflict with a planned milestone.
- Set valid macOS bundle marketing version metadata and a strictly increasing positive integer `CFBundleVersion` for releases. Verify the mapping between bundle version, release tag, filename and Sparkle version before publishing. Report incompatible requested version formats rather than silently renumbering the roadmap.
- Documentation-only and non-versioned changes do not require a version bump.
- Follow the established build scripts: `scripts/test.sh`, `scripts/build-app.sh`, `scripts/package-dmg.sh`, and the documented staging/release workflow.
- Distribute a proper Lookout.app in a drag-and-drop DMG with an Applications shortcut. Include release notes and `SHA256SUMS.txt`.
- Sign and notarise with Apple Developer ID only when the required credentials are available. Document ad-hoc signing and Gatekeeper limitations otherwise. Never claim notarisation without evidence. Apple signing and Sparkle signing are separate.
- Do not modify a final archive after hashing or signing. Published release assets must remain immutable.

## Sparkle and release publishing

Sparkle is a core requirement, not an optional follow-up. Follow [docs/RELEASING.md](docs/RELEASING.md) and the existing scripts/workflows, subject to the mandatory PR-first release gate above.

- Default to GitHub pre-releases for versioned updates. Publish a stable release only with explicit approval.
- Preserve explicit `stable` and `prerelease` Sparkle channels and the user's selected update preferences. A GitHub pre-release flag alone is not sufficient for channel filtering.
- Preserve the existing Sparkle EdDSA signing identity, Keychain account `com.matthewjrallen.lookout`, and public verification key in `Resources/Info.plist`. Verify that the existing signing key matches before signing.
- Never regenerate the signing identity during normal releases. Never publish private keys, seeds, passwords or tokens. If credentials are unavailable, report the blocker and stop publication rather than substituting a new key or fake signature.
- Sign the exact final update archive with official Sparkle tooling. Include the correct version, build number, signature, length and download URL in the signed appcast.
- Preserve signed-feed verification and signed release notes. Publish the public EdDSA verification material, matching checksums, release notes and any other required public assets alongside the appcast.
- Preserve the permanent feed URL `https://matthewjrallen.github.io/lookout/appcast.xml` and the existing HTTPS custom-domain redirect to `https://lookout.matthewallen.me/appcast.xml`. Do not change DNS, Pages settings or update URLs without approval.
- Publish through the established `scripts/stage-release.sh` and **Publish Lookout** GitHub Actions workflow. Use the documented `deploy` or `publish` mode according to the provisioned signing environment. Do not put secrets in untrusted pull request workflows.
- Preserve older stable entries, valid signed notes and previously published verification assets. Do not overwrite existing signed archives or allow an older deployment to replace a newer one.
- Verify the actual public HTTPS feed and redirect chain, hosted verification files, release download URLs, archive length, checksums, EdDSA signatures and channel behaviour. Confirm the release workflow verification job passed.
- Where practical test upgrading from the previously released build, including successful installation, relaunch and preserved settings. Clearly distinguish verified infrastructure from an unperformed end-to-end installation test.
- If publication fails, report the exact failed step. Retry using the same tag and immutable assets as documented. Do not advertise an incomplete or broken release as complete.

## Completion reports

Before merge, report:

- Branch name, commit SHA and pull request URL.
- Summary of changes and tests performed, including failures or untested areas.
- Known limitations, review requirements and any manual actions.
- State explicitly that the PR is awaiting review and the production release has not been published.

After an authorised release from merged main, report:

- Released version, build number, commit/tag and GitHub release URL.
- DMG and public appcast URLs.
- Apple signing/notarisation status, Sparkle signature and public verification results.
- GitHub Pages deployment status and actual update-installation test result.
- Blockers, remaining manual actions and any deviations from the requested scope.

Never claim completion of work that could not be verified.
