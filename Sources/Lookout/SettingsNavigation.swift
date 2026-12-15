import SwiftUI

@Observable
final class SettingsNavigation {
    enum Page: String, CaseIterable, Identifiable {
        case general, appearance, folders, exclusions, tools, git, github, branches, repositories, shortcuts, notifications, transfer, updates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .folders: "Monitoring"
            case .exclusions: "Exclusions"
            case .tools: "Developer Tools"
            case .github: "GitHub"
            case .git: "Git Operations"
            case .branches: "Branches & Stashes"
            case .repositories: "Repositories"
            case .shortcuts: "Keyboard Shortcuts"
            case .notifications: "Notifications"
            case .transfer: "Import & Export"
            case .updates: "Updates"
            }
        }

        var icon: (symbol: String, colour: Color) {
            switch self {
            case .general: ("gearshape.fill", .gray)
            case .appearance: ("paintbrush.fill", .purple)
            case .folders: ("waveform.path.ecg", .green)
            case .exclusions: ("folder.badge.minus", .orange)
            case .tools: ("chevron.left.forwardslash.chevron.right", .blue)
            case .github: ("point.3.connected.trianglepath.dotted", .purple)
            case .git: ("arrow.triangle.branch", .orange)
            case .branches: ("archivebox.fill", .indigo)
            case .repositories: ("folder.fill", .teal)
            case .shortcuts: ("keyboard.fill", .gray)
            case .notifications: ("bell.badge.fill", .red)
            case .transfer: ("arrow.up.arrow.down.square.fill", .teal)
            case .updates: ("arrow.triangle.2.circlepath", .blue)
            }
        }

        private var keywords: String {
            switch self {
            case .general: "menu bar icon attention badge focus search startup dock launch login restore defaults"
            case .appearance: "theme colour color light dark system native gradient repository symbols icons contrast"
            case .folders: "monitored folders add remove scan filesystem events local status remote fetch refresh intervals discovery"
            case .exclusions: "ignore paths directory names rules excluded repositories"
            case .tools: "preferred applications editor terminal browser"
            case .github: "issues milestones pull requests actions workflows releases token CLI Codex"
            case .git: "quick actions bulk pull push publish default branch concurrent fetch operation history commits staging index draft templates signing diff"
            case .branches: "branch selector suggestions stale tip stash untracked staged index"
            case .repositories: "repository list sort group organisation manage tags compact expanded synchronised visibility favourites"
            case .shortcuts: "global shortcut hotkey hyperkey recorder popover toggle lookout"
            case .notifications: "permission alert incoming reminders unpushed uncommitted daily summary working hours quiet period history"
            case .transfer: "preferences import export transfer backup recovery snapshot paths privacy credentials"
            case .updates: "Sparkle version software automatic stable pre-release prerelease channel"
            }
        }

        func matches(_ query: String) -> Bool {
            let index = title + " " + keywords
            return query.split(whereSeparator: \.isWhitespace).allSatisfy { index.localizedStandardContains(String($0)) }
        }
    }

    private let defaults: UserDefaults
    private static let pageKey = "settingsSelectedCategory"

    var page: Page {
        didSet { defaults.set(page.rawValue, forKey: Self.pageKey) }
    }
    var query = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        page = defaults.string(forKey: Self.pageKey).flatMap(Page.init(rawValue:)) ?? .general
    }

    func select(_ page: Page) {
        query = ""
        self.page = page
    }
}
