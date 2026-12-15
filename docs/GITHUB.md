# GitHub in Lookout 0.6.0

GitHub is optional and initially off. Git, Launch at Login, the menu bar badge and Sparkle remain independent of the account. The API integration supports github.com. GitHub Enterprise Server, GitLab and Bitbucket repositories retain their existing Git and browser actions.

## Connect an account

Open **Settings → GitHub** and enable the integration. Use **Detect** to locate a [GitHub CLI installation](https://cli.github.com/) and sign in using `gh auth login --hostname github.com` in Terminal. Choose **Connect to GitHub**. Lookout uses the CLI’s [active credential](https://cli.github.com/manual/gh_auth_token) and checks the account through GitHub. Use **Test Connection** after changing the active account in Terminal. The current Lookout session keeps using the account shown until reconnection.

Alternatively, choose **Personal access token**. Create a [fine-grained token](https://github.com/settings/personal-access-tokens/new) with a short expiry and access only to the intended repositories. Each fine-grained token has a resource owner. Your organisation may require approval or restrict CLI access. Lookout validates the account before storing a token in the login Keychain. It never displays a saved token. Choose **Disconnect GitHub** before switching methods. Disabling integration also disconnects. Neither action signs you out of the CLI or revokes tokens on GitHub.

### Permissions

| Task | Repository permissions |
| --- | --- |
| Identify repositories | Metadata read |
| Browse or manage issues, comments and milestones | Issues read or write |
| Browse or manage pull requests and reviews | Pull requests read or write. Issue metadata may also require Issues write |
| Read branch information, templates and releases | Contents read |
| View runs, jobs and logs | Actions read |
| Inspect checks and commit status | Checks and Commit statuses read where available to the chosen credential |
| Merge an eligible pull request | Contents write, pull request access and permission to merge into the base branch |

Start with read access and grant write only for actions you intend to perform. The account’s push access does not establish a token’s write permissions. GitHub evaluates the token, repository roles and organisation policies for each API operation. Lookout reports access errors without showing raw response bodies. Some GraphQL fields may be unavailable even when a REST list works. See [GitHub’s permissions reference](https://docs.github.com/en/rest/authentication/permissions-required-for-fine-grained-personal-access-tokens).

## Choose a repository

Lookout uses the configured upstream, then origin, then a recognised GitHub remote in name order. Use **Repository Inspector → Details → GitHub association** to override that choice for a working tree. A fork can track a published branch on one remote and display its parent’s pull requests using another. Multiple clones and worktrees share remote information and keep individual Git counts. Paused and unavailable working trees are left out of GitHub refreshes. Update an obsolete remote outside Lookout after a rename or transfer. Missing or private repositories can both produce a GitHub 404.

Use the GitHub button in the main header or the **GitHub** action in an expanded repository row. Click the toolbar icon to open the dashboard scoped to that repository. Use the adjacent menu to jump to a category, connect an account, or open the repository on GitHub. The **Remote** action still opens the preferred remote website. The same dashboard opens from both presentation modes. Configure collapsed indicators or hide the header button in Settings. A workflow matches the head repository, branch and commit. A missing match leaves the indicator out. A plus sign marks a lower bound. Local attention counts never include GitHub activity.

## Dashboard and search

Browse **Overview**, **Issues**, **Pull Requests**, **Actions**, **Milestones** and **Releases**. Choose a repository, favourites or your activity. My activity includes authorship, assignment and individual review requests. Use Command–F for search and the filter menu for sorting and narrower selections. Search in Overview spans categories.

Lists start with up to 100 records per endpoint and repository. GitHub includes pull requests in issue responses, so the first issue page can have fewer rows. **Load More** advances another page. **Load All Pages** follows pagination for the selected categories and repositories. Use **Stop** to cancel. Search, filters, selections and overview groups apply to loaded pages. Load all pages before treating a result as complete. GitHub can change page boundaries during a refresh. Lookout removes repeated identities. Long lists use more session memory, and large requests can hit API limits.

## Issues and milestones

Use **New → Create Issue**. Choose the repository, enter a title, write Markdown and preview it. Select available labels, assignees and a milestone. Use the independent self-assignment defaults in Settings. Cancelling retains the issue draft for that repository during the current session. Discard it explicitly or clear the cache. A Markdown template appends its body. GitHub Issue Forms and template metadata are handled on GitHub.

**Manage** lets you edit, add comments, change your own comments, close with a reason or reopen. Refresh and review changes after a stale-edit warning. A fresh comparison reduces races, but GitHub offers no atomic compare-and-replace for every edit. Check any partial-success message for metadata GitHub declined. Lookout never permanently deletes issues or milestones.

Milestones show due dates, progress and associated issues and pull requests. Edit a milestone or confirm a state change using **Manage**. Edit the issue to add or remove its milestone. Completion does not close a milestone automatically.

### Create a branch from an issue

Choose **Create Branch from Issue…** in the issue detail or its context menu. Select the monitored working directory if more than one clone or linked worktree has a matching GitHub remote. Review the issue, path, editable branch name and starting ref. A cached GitHub default branch can suggest a local or remote-tracking ref where available. The review displays the commit and explains remote-tracking freshness. You can explicitly choose HEAD, another ref or an unambiguous commit.

The branch stays local. **Switch immediately** is optional. A dirty switch uses the existing reviewed Stash and Switch workflow. Choose **Switch to Existing…** or enter a different name if a local branch already uses the suggestion.

Set the template in **Settings → GitHub → Branches from issues**. The default is `{prefix}/{number}-{slug}`. Bug, enhancement, feature, documentation, maintenance and refactoring labels suggest `fix`, `feature`, `docs`, `chore` and `refactor` prefixes. Set the fallback prefix for other issues. Lookout checks the preview and each reviewed branch name with Git.

Lookout records the association locally after it verifies creation. It appears in the issue detail, Inspector, Branch Manager and Commit Changes. **Insert Issue Reference** adds a non-closing `Refs` reference to the commit description. Pull request composition can start with an editable issue URL. Publish Branch and pull request submission remain separate approvals. An externally deleted or renamed branch can leave an obsolete local association until the original name is reused or a matching Lookout deletion clears it.

## Pull requests

Use **New**, the Branch Manager, Inspector or repository menu. Choose a published upstream and a monitored destination, then check the actual default base and proposed title. For a fork, associate the local clone with the parent in the Inspector and retain its fork upstream. If publication is needed, review **Publish Branch** separately. Creation checks for a matching open head and base. A matching pull request opens instead of creating another. Assignment and reviewer requests can succeed or fail separately after creation.

Use Conversation, Reviews, Commits, Files and Checks to inspect the remote changes. The commit list is limited to 250 and files to 3,000 by GitHub. Large, binary or omitted patches, complex inline threads, team requests and unavailable details need **Open on GitHub**. **Find Local Branch** looks up a matching tracking branch and hands it to Lookout’s existing switch review. It never adds a remote. Use Terminal for unsupported checkouts.

**Submit Review** identifies the reviewed head and offers a comment, approval or request for changes, subject to GitHub permissions. Self-approval is unavailable. **Potentially ready** uses GitHub’s aggregate merge state, check roll-up, draft and review information. It cannot guarantee a merge.

**Merge Pull Request** requires a fresh, clean, non-draft pull request and an enabled method. Lookout checks GitHub’s policy information, base and head identities, required checks and reviews. It rechecks the plan at submission and sends the reviewed head SHA. GitHub enforces the final decision. Queue requirements, unsupported methods, unavailable policy data or changed conditions can prevent a merge. Open GitHub for those cases. No bypass, automatic merge, local pull, branch deletion or separate issue closure follows. GitHub may close linked issues under its normal rules.

Open **Git Operation History → GitHub History** for results. A timeout after submission can leave the outcome unknown. Check the remote state before considering a new request. Lookout never queues or automatically retries a write.

## Actions and releases

Filter runs by workflow, branch, status or conclusion. Inspect jobs and steps, then select **Load Job Log**. Lookout accepts a plain-text job download up to 2 MiB through an approved HTTPS redirect. It never extracts archives or runs commands. Search to narrow the output before copying it. Expired logs, unsupported storage hosts and large files require GitHub. Run completion uses the latest available job finish time, falling back to the run update time. There are no workflow controls.

Read release notes, distinguish stable releases from pre-releases and copy asset links. Asset links open in the browser. Downloads never run automatically. The viewer is independent of Lookout’s updater.

## Codex prompts

On the Issues page, choose **Generate Codex Prompt**. The sheet starts with open issues in the repositories you were browsing. Choose repositories, status, assignees, labels and milestones. You can reuse the Issues page filters and search term or limit the prompt to issues you ticked there. Each checkbox group matches any selected value. Different groups narrow the results together. The sheet reads all issue pages before showing the count. If a page fails, retry before generating a prompt.

Choose whether to include descriptions, comments, labels, milestones, issue links, explicit acceptance criteria, testing and pull request instructions. Add custom instructions, open **Preview Prompt**, then edit, copy or save as Markdown. For a single issue, choose **Copy → Copy Codex Prompt** in its detail pane. In a milestone, choose the open issues to include. In Actions, select a failed job, filter the output and create a troubleshooting prompt. Review the included items, choose comments, checklist excerpts and optional filtered output, and edit the generated Markdown before copying or saving. Reset restores generated text. Excerpts supplement the full description. A prompt keeps each repository separate and quotes imported material as untrusted. No AI service is contacted. Review every export for secrets and private information. Pattern redaction cannot detect every credential.

## Notifications and privacy

Enable GitHub notifications separately and allow Lookout in macOS. Choose activity types and repository mutes. Initial defaults cover assigned issues, review requests, changes requested and failed workflows. Lookout respects working hours, quiet periods and snoozes. The first sample establishes a baseline. The service compares recent pages, so it can miss changes between polls or outside the most recent 100 records. It limits delivery to five events per repository and category per refresh. Suppressed events do not create a backlog. Click a notification to navigate in Lookout. Notifications contain no issue text, logs or write actions.

The five-minute default refresh is independent of the Git worker and continues with the dashboard closed when automatic refresh is enabled. Reopening the dashboard checks whether a refresh is due. On wake, Lookout catches up through the same refresh service. Search, filters, the selected issue and unsaved editors remain in place during refresh. The dashboard shows the last successful refresh. Milestone progress follows the configured schedule, and automatic release refreshes are spaced at least 30 minutes apart. Conditional reads reuse unchanged responses. Lookout honours rate-limit reset and retry instructions, limits concurrency and backs off after errors. **Refresh Now** retries safe reads within GitHub’s limits. A failed refresh marks results stale and limits writes. Offline browsing uses available session data. Restarting requires another successful sign-in.

Lookout stores the token only in Keychain. Account data, page responses, comments, patches, logs and drafts live in memory. Settings, opaque notification identities and bounded operation records persist locally. Operation history includes repository names and item numbers. Clear history separately from the response cache. Disconnect clears the active account’s data. Remote Markdown is rendered as selectable text with a subset of GitHub formatting. Pipe tables use monospaced text. HTML is inert. Remote images are never loaded from descriptions. GitHub attachments can be opened explicitly. External links outside github.com require inspecting the source on GitHub.

## API references

See [issues](https://docs.github.com/en/rest/issues/issues), [milestones](https://docs.github.com/en/rest/issues/milestones), [pull requests](https://docs.github.com/en/rest/pulls/pulls), [review submissions](https://docs.github.com/en/rest/pulls/reviews), [GraphQL review decisions](https://docs.github.com/en/graphql/reference/pulls), [job logs](https://docs.github.com/en/rest/actions/workflow-jobs), [releases](https://docs.github.com/en/rest/releases/releases) and [request limits and retries](https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api).
