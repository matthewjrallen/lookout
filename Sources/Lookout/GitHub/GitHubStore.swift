import SwiftUI
import LookoutCore

struct GHFeed {
    var items = [GHItem]()
    var next: Int?
    var pages = 0
    var firstPageCount = 0
    var openCount: Int?
    var updated: Date?
    var error: GitHubError?
    var incompleteReviews = false
}

@MainActor @Observable
final class GitHubStore {
    let monitor: Monitor
    let preferences: Preferences
    let notifications: NotificationService
    let defaults: UserDefaults
    private let credentials: any GitHubCredentials
    private let now: () -> Date
    private let makeClient: (String) throws -> GitHubAPI
    var settings: GitHubSettings {
        didSet { save(settings, key: "github.settings") }
    }
    var user: GHUser?
    var api: GitHubAPI?
    var session = UUID()
    var status = "Not connected"
    var quota = "No rate information yet"
    var busy = false
    var writing = false
    var connecting = false
    var lastRefresh: Date?
    var message = ""
    var revision = 0
    var information: [String: GHRepo] = [:]
    var errors: [String: GitHubError] = [:]
    var feeds: [String: [GHSection: GHFeed]] = [:]
    var records = [GHRecord]()
    var selectedJob: Int?
    var syncProblem: String? {
        let failures = errors.map { ($0.key, $0.value) } + feeds.flatMap { repo, sections in
            sections.compactMap { section, data in data.error.map { (repo + " · " + section.rawValue, $0) } }
        }
        return failures.sorted { $0.0 < $1.0 }.first.map { $0.0 + " · " + $0.1.rawValue }
    }
    var selected: GHItem? {
        didSet { if oldValue?.key != selected?.key { selectedJob = nil } }
    }
    var editor: GHMutation?
    var issueBranchItem: GHItem?
    var prompt: GitHubPrompt?
    var drafts: [String: GHMutation] = [:]
    var query = ""
    var checked = Set<String>()
    var route: GHRoute?
    var present: () -> Void = {}
    var openSettings: () -> Void = {}
    var branchAction: ((BranchPage, Repository) -> Void)?
    var loadingPages = false
    private var showingDashboard = false
    private var sleeping = false
    private var wakeRefreshPending = false
    private var lastAttempt: Date?
    // Older pages are an explicit browsing working set. Never retain or poll them in the background.
    func closeDashboard() {
        showingDashboard = false
        cancelPages()
        selected = nil
        checked = []
        for repo in Array(feeds.keys) {
            for section in GHSection.allCases {
                guard var feed = feeds[repo]?[section], feed.pages > 1 else { continue }
                feed.items = Array(feed.items.prefix(feed.firstPageCount))
                feed.pages = 1
                feed.next = 2
                feeds[repo]?[section] = feed
            }
        }
    }
    func cancelPages() {
        guard loadingPages else { return }
        refreshTask?.cancel()
    }
    private var refreshTask: Task<Void, Never>?
    private var scheduler: Task<Void, Never>?
    private var lastRepos = Set<String>()
    private var baseline = GHBaseline()
    private var failures = 0
    private var retry = Date.distantPast
    var account: String { user?.id.map(String.init) ?? user?.login ?? "" }
    var login: String { user?.login ?? "" }
    var section: GHSection { settings.section }
    var repositories: [Repository] { monitor.repositories.filter { !$0.isPaused && !$0.isUnavailable } }
    func name(_ repository: Repository) -> String? {
        repository.githubName(chosen: settings.remotes[repository.notificationID])
    }
    var names: [String] { Array(Set(repositories.compactMap(name))).sorted() }
    func displayLabel(for name: String) -> String {
        let matches = repositories.filter { self.name($0) == name }
        if matches.count == 1, let repository = matches.first,
           let customName = preferences.personalisation(for: repository).customName {
            return customName + " · " + name
        }
        return name
    }
    var scopeNames: [String] {
        if settings.scope == "Favourites" {
            let paths = Set(preferences.favourites.map(\.path))
            return Array(Set(repositories.filter { paths.contains($0.path) }.compactMap(name))).sorted()
        }
        if ["All", "Mine"].contains(settings.scope) { return names }
        return names.filter { GitHubID.digest($0) == settings.scope }
    }

    init(monitor: Monitor, preferences: Preferences, notifications: NotificationService,
         defaults: UserDefaults = .standard, credentials: any GitHubCredentials = GitHubKeychain(),
         now: @escaping () -> Date = { Date() },
         makeClient: @escaping (String) throws -> GitHubAPI = { try GitHubAPI(token: $0) }) {
        self.monitor = monitor
        self.preferences = preferences
        self.notifications = notifications
        self.defaults = defaults
        self.credentials = credentials
        self.now = now
        self.makeClient = makeClient
        settings = defaults.data(forKey: "github.settings").flatMap {
            try? JSONDecoder().decode(GitHubSettings.self, from: $0)
        } ?? GitHubSettings()
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
    func start() {
        if settings.enabled && settings.connected { Task { await connect() } }
    }

    private func schedule() {
        scheduler?.cancel()
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self else { return }
                self.tick()
            }
        }
    }
    func dashboardDidOpen() {
        showingDashboard = true
        if refreshDue { tick(foreground: true) }
    }

    func willSleep() {
        sleeping = true
        refreshTask?.cancel()
    }

    func didWake() {
        sleeping = false
        wakeRefreshPending = settings.automatic
        if wakeRefreshPending { retry = .distantPast }
        tick()
    }

    private var refreshInterval: TimeInterval { Double(max(1, settings.minutes) * 60) }

    private var refreshDue: Bool {
        now().timeIntervalSince(lastAttempt ?? .distantPast) >= refreshInterval
    }

    func tick(foreground: Bool = false) {
        guard api != nil, !sleeping, !busy, !writing else { return }
        let changed = Set(names) != lastRepos
        if changed {
            let current = Set(names)
            feeds = feeds.filter { current.contains($0.key) }
            information = information.filter { current.contains($0.key) }
            errors = errors.filter { current.contains($0.key) }
            drafts = drafts.filter { current.contains($0.key) }
            if let editor, !current.contains(editor.repo) { self.editor = nil }
            if let prompt, prompt.items.contains(where: { !current.contains($0.repo) }) { self.prompt = nil }
            if !current.isEmpty, !["Mine", "All", "Favourites"].contains(settings.scope),
               !current.contains(where: { GitHubID.digest($0) == settings.scope }) {
                settings.scope = "All"
            }
            if let selected, !current.contains(selected.repo) { self.selected = nil }
        }
        if now() >= retry && (changed || wakeRefreshPending || (refreshDue && (settings.automatic || foreground))) {
            wakeRefreshPending = false
            refresh(manual: false)
        }
        resolveRoute()
    }

    private func clearSession() {
        session = UUID()
        scheduler?.cancel()
        refreshTask?.cancel()
        busy = false
        loadingPages = false
        if let api { Task { await api.clear(stop: true) } }
        api = nil
        user = nil
        clearContent()
        records = []
        baseline = GHBaseline()
        status = "Not connected"
        quota = "No rate information yet"
        message = ""
        query = ""
        failures = 0
        retry = .distantPast
        lastAttempt = nil
        wakeRefreshPending = false
    }

    func clearContent() {
        feeds = [:]
        information = [:]
        errors = [:]
        lastRefresh = nil
        lastAttempt = nil
        selected = nil
        editor = nil
        drafts = [:]
        prompt = nil
        checked = []
        revision += 1
        if let api { Task { await api.clear() } }
    }

    func disconnect() async {
        guard !writing, !connecting else { return }
        connecting = true
        settings.connected = false
        defaults.removeObject(forKey: "github.activity." + account)
        defaults.removeObject(forKey: "github.history." + account)
        clearSession()
        route = nil
        do { try await credentials.replace(nil) }
        catch { status = GitHubError.keychain.rawValue + " Disconnect again to remove the credential." }
        connecting = false
    }

    func connect(token: String? = nil) async {
        guard !connecting, !writing, settings.enabled else { return }
        connecting = true
        defer { connecting = false }
        let method = settings.method
        clearSession()
        status = "Checking account…"
        do {
            let value: String
            if let token, !token.trimmed.isEmpty, method == .token { value = token.trimmed }
            else { value = try await credentials.load(method) }
            let client = try makeClient(value)
            let profile: GHUser = try await client.get("/user", fresh: true)
            guard profile.id != nil else { throw GitHubError.authentication }
            if method == .token && token?.trimmed.isEmpty == false { try await credentials.replace(value) }
            if method == .cli { try await credentials.replace(nil) }
            user = profile
            api = client
            settings.connected = true
            status = "Connected"
            if let data = defaults.data(forKey: "github.activity." + account) {
                baseline = (try? JSONDecoder().decode(GHBaseline.self, from: data)) ?? GHBaseline()
            }
            if let data = defaults.data(forKey: "github.history." + account) {
                records = (try? JSONDecoder().decode([GHRecord].self, from: data)) ?? []
            }
            prune()
            schedule()
            refresh()
        } catch {
            status = GitHubError.safe(error).rawValue
        }
    }

    func prune(clear: Bool = false) {
        let cutoff = Date().addingTimeInterval(-Double(max(1, min(90, preferences.gitOperations.historyDays))) * 86400)
        records = clear ? [] : Array(records.filter { $0.start >= cutoff }.prefix(200))
        if !account.isEmpty { save(records, key: "github.history." + account) }
    }

    func handle(_ error: Error, repo: String, section: GHSection? = nil) {
        let problem = GitHubError.safe(error)
        if problem == .cancelled { return }
        if problem == .authentication {
            defaults.removeObject(forKey: "github.history." + account)
            defaults.removeObject(forKey: "github.activity." + account)
            clearSession()
            settings.connected = false
            status = problem.rawValue
            return
        }
        if let section { feeds[repo, default: [:]][section, default: GHFeed()].error = problem }
        else { errors[repo] = problem }
        if [.missing, .moved, .forbidden].contains(problem) {
            if let section { feeds[repo]?[section] = GHFeed(error: problem) }
            else {
                information[repo] = nil
                feeds[repo] = nil
                records.removeAll { $0.repo == repo }
                prune()
            }
            if selected?.repo == repo && (section == nil || section == selected?.section) { selected = nil }
            if let editor, editor.repo == repo, section == nil || editor.original?.section == section || (editor.action == .issue && section == .issues) { self.editor = nil }
            prompt = nil
            if section == nil || section == .issues { drafts[repo] = nil }
            if let api { Task { await api.clear() } }
        }
    }

    func refresh(manual: Bool = true, more: [GHSection] = [], allPages: Bool = false) {
        guard let api, !sleeping, !busy, !writing else { return }
        busy = true
        if more.isEmpty { lastAttempt = now() }
        loadingPages = !more.isEmpty
        let token = session
        let repos = more.isEmpty ? names : scopeNames
        if more.isEmpty { lastRepos = Set(repos) }
        refreshTask = Task {
            defer {
                if session == token {
                    busy = false
                    loadingPages = false
                    resolveRoute()
                    if wakeRefreshPending { tick() }
                }
            }
            for repo in repos {
                guard session == token, !Task.isCancelled else { return }
                if more.isEmpty {
                    do {
                        let metadata: GHRepo = try await api.get("/repos/" + repo)
                        guard token == session, !Task.isCancelled else { return }
                        guard metadata.full_name.lowercased() == repo else { throw GitHubError.moved }
                        information[repo] = metadata
                        errors[repo] = nil
                    } catch {
                        guard token == session else { return }
                        handle(error, repo: repo)
                        continue
                    }
                }
                for section in more.isEmpty ? Array(GHSection.allCases.dropFirst()) : more {
                    guard session == token, !Task.isCancelled else { return }
                    let previous = feeds[repo]?[section]
                    if !more.isEmpty && previous?.next == nil { continue }
                    if !manual && section == .releases, previous?.error == nil,
                       let last = previous?.updated, now().timeIntervalSince(last) < 1800 { continue }
                    do {
                        try await refreshFeed(section, repo: repo, api: api, session: token,
                                              append: !more.isEmpty, allPages: allPages)
                    } catch {
                        guard token == session, !Task.isCancelled else { return }
                        handle(error, repo: repo, section: section)
                    }
                }
                if more.isEmpty, [.issues, .pulls].contains(where: { feeds[repo]?[$0]?.next != nil }) {
                    do {
                        let counts = try await api.openCounts(repo)
                        guard session == token else { return }
                        for (category, count) in counts { feeds[repo]?[category]?.openCount = count }
                    } catch GitHubError.authentication {
                        if session == token { handle(GitHubError.authentication, repo: repo) }
                    } catch { /* An unavailable total leaves the visible lower bound in place. */ }
                }
            }
            guard token == session else { return }
            let currentQuota = await api.quota
            guard token == session, !Task.isCancelled else { return }
            quota = currentQuota
            if more.isEmpty {
                revision += 1
                let problems = Array(errors.values) + feeds.values.flatMap { $0.values.compactMap(\.error) }
                if problems.isEmpty { lastRefresh = now() }
                // Missing or inaccessible repositories should not slow down healthy repositories.
                let transient: Set<GitHubError> = [.offline, .service, .limited]
                failures = problems.contains(where: transient.contains) ? min(6, failures + 1) : 0
                retry = failures == 0 ? .distantPast :
                    now().addingTimeInterval(refreshInterval * pow(2, Double(failures - 1)))
            }
        }
    }

    private func refreshFeed(_ section: GHSection, repo: String, api: GitHubAPI,
                             session token: UUID, append: Bool, allPages: Bool) async throws {
        let previous = feeds[repo]?[section] ?? GHFeed()
        let lastPage = append ? (previous.next ?? 1) : max(1, previous.pages)
        var page = append ? lastPage : 1
        var feed = append ? previous : GHFeed()
        var seen = Set(feed.items.map(\.id))
        var firstPage = [GHItem]()
        repeat {
            let batch = try await api.list(section, repo: repo, page: page)
            try Task.checkCancellation()
            guard token == session else { throw CancellationError() }
            // The dashboard can close while an older page is in flight.
            if !append && page > 1 && !showingDashboard { break }
            feed.items += batch.items.filter { seen.insert($0.id).inserted }
            if page == 1 {
                firstPage = feed.items
                feed.firstPageCount = firstPage.count
            }
            feed.pages = page
            feed.updated = now()
            feed.error = nil
            feed.incompleteReviews = feed.incompleteReviews || batch.incompleteReviews
            feed.next = batch.more ? page + 1 : nil
            // Explicit pagination remains incremental. Scheduled refreshes replace the
            // loaded range together, so a list never briefly collapses to page one.
            if append { feeds[repo, default: [:]][section] = feed }
            page += 1
        } while feed.next != nil && (allPages || (showingDashboard && page <= lastPage))

        feeds[repo, default: [:]][section] = feed
        if let selected, selected.repo == repo, selected.section == section,
           let item = feed.items.first(where: { $0.id == selected.id }) {
            self.selected = item
        }
        if !append { await notify(firstPage, repo: repo, section: section) }
    }

    private func notify(_ items: [GHItem], repo: String, section: GHSection) async {
        guard settings.notifications, let local = repositories.first(where: { name($0) == repo }) else { return }
        let scope = GitHubID.digest(account + repo + section.rawValue)
        let events = baseline.observe(items, scope: scope, login: login, enabled: settings.types)
        save(baseline, key: "github.activity." + account)
        let token = session
        for (item, kind) in events.prefix(5) {
            guard session == token, settings.notifications, !settings.muted.contains(local.notificationID) else { return }
            await notifications.sendGitHub(kind.rawValue, local: local.notificationID,
                                           route: GHRoute(item, account: account).encoded)
        }
    }

    func resolveRoute() {
        guard let route, let repo = names.first(where: { GitHubID.digest(account + "/" + $0) == route.repoHash }),
              let api, !busy else { return }
        self.route = nil
        open(repo, route.section)
        if let found = feeds[repo]?[route.section]?.items.first(where: { ($0.number ?? $0.id) == route.id }) {
            selected = found
            return
        }
        let token = session
        Task {
            let endpoint: String
            switch route.section {
            case .issues: endpoint = "issues"
            case .pulls: endpoint = "pulls"
            case .runs: endpoint = "actions/runs"
            case .releases: endpoint = "releases"
            case .milestones: endpoint = "milestones"
            default: return
            }
            do {
                var item: GHItem = try await api.get("/repos/\(repo)/\(endpoint)/\(route.id)")
                guard session == token, self.section == route.section, self.settings.scope == GitHubID.digest(repo) else { return }
                item.repo = repo
                item.section = route.section
                selected = item
            } catch { if session == token { message = GitHubError.safe(error).rawValue } }
        }
    }

    func open(_ repo: String? = nil, _ section: GHSection? = nil, item: GHItem? = nil) {
        if let section {
            cancelPages()
            settings.section = section
            settings.scope = repo.map(GitHubID.digest) ?? "All"
            query = ""
            selected = item
        }
        present()
    }

    func canWrite(_ repo: String, _ section: GHSection) -> Bool {
        api != nil && !writing && information[repo]?.archived == false && errors[repo] == nil &&
        feeds[repo]?[section]?.error == nil && ![GitHubError.offline, .limited, .service].contains(where: { error in
            errors.values.contains(error) || feeds.values.contains(where: { $0.values.contains { $0.error == error } })
        })
    }

    func compose(_ action: GHAction, repo: String, item: GHItem? = nil, local: Repository? = nil,
                 comment: GHComment? = nil) {
        var edit = GHMutation(action, repo: repo, item: item, comment: comment)
        if action == .issue && settings.assignIssues || action == .pull && settings.assignPulls {
            edit.assignees = [login]
        }
        if action == .pull {
            let source = local ?? repositories.first { name($0) == repo }
            edit.source = source?.githubTracking?.repo ?? repo
            edit.localID = source?.notificationID
            edit.branch = source?.githubTracking?.branch ?? ""
            edit.base = information[repo]?.default_branch ?? ""
            edit.draft = settings.draft
            edit.title = edit.branch.split(separator: "/").last.map { String($0).replacingOccurrences(of: "-", with: " ").capitalizedFirst } ?? ""
            if let source, let issue = preferences.issue(for: source, branch: edit.branch), let url = issue.url {
                edit.body = "Refs " + url.absoluteString
            }
        }
        editor = action == .issue ? drafts[repo] ?? edit : edit
    }

    func submit(_ edit: GHMutation) async -> String? {
        let section: GHSection = edit.original?.section ?? (edit.action == .pull ? .pulls : edit.action.isMilestone ? .milestones : .issues)
        guard names.contains(edit.repo), let api, canWrite(edit.repo, section), !busy else { return "Wait for a successful refresh." }
        if edit.action == .pull {
            guard let local = repositories.first(where: { $0.notificationID == edit.localID }),
                  local.githubTracking?.repo == edit.source, local.githubTracking?.branch == edit.branch else {
                return "The checked-out branch or upstream changed. Reopen the form."
            }
        }
        writing = true
        defer { writing = false }
        let token = session
        var record = GHRecord(repo: edit.repo, action: edit.action.rawValue, start: Date(), number: edit.original?.number)
        records.insert(record, at: 0)
        prune()
        defer {
            if session == token {
                record.end = Date()
                records = [record] + records.filter { $0.id != record.id }
                prune()
            }
        }
        do {
            let result = try await api.execute(edit, login: login)
            guard token == session else { return nil }
            record.number = result.number
            record.result = result.partial ?? (result.existing ? "Already open" : "Succeeded")
            message = "\(edit.repo) #\(result.number ?? 0) · " + record.result
            if edit.action == .issue { drafts[edit.repo] = nil }
            editor = nil
            settings.section = section
            settings.scope = GitHubID.digest(edit.repo)
            if let number = result.number {
                route = GHRoute(GHItem(id: number, number: number, repo: edit.repo, section: section), account: account)
            }
            writing = false
            refresh()
            return nil
        } catch {
            let problem = GitHubError.safe(error)
            record.result = problem.rawValue
            if [.uncertain, .offline, .authentication, .limited].contains(problem) {
                message = record.result
                editor = nil
                handle(problem, repo: edit.repo)
                writing = false
                refresh()
            }
            return record.result
        }
    }
}
