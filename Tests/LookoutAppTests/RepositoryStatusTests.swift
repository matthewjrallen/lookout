import AppKit
@testable import Lookout
import LookoutCore
import SwiftUI
import Testing
import Vision

@MainActor
struct RepositoryStatusTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func rowAndInspectorUpdateWhenRepositoryMovesBetweenStatusGroups() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repo = fixture.appendingPathComponent("status-fixture")
        let neighbour = fixture.appendingPathComponent("already-modified")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: neighbour, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }

        let tracked = (1...5).map { "tracked-\($0).txt" }
        for directory in [repo, neighbour] {
            try git(directory, "init", "-b", "main")
            for file in tracked { try write(file, in: directory, contents: "original\n") }
            try git(directory, "add", ".")
            try git(directory, "commit", "-m", "Initial commit")
            try git(directory, "branch", "upstream")
            try git(directory, "branch", "--set-upstream-to=upstream")
        }
        try write("new.txt", in: neighbour)

        let suite = "LookoutRepositoryStatusTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([fixture])
        let monitor = Monitor(preferences: preferences)
        let applications = DeveloperApplications()
        let queue = GitOperationQueue(monitor: monitor, service: GitOperationService(git: GitClient()),
                                      preferences: preferences, defaults: defaults)
        let branches = BranchWindows(monitor: monitor, preferences: preferences, queue: queue,
                                    applications: applications, handoff: {}, inspect: { _ in }, activity: {})
        let inspector = InspectorWindows(monitor: monitor, preferences: preferences, applications: applications, frameName: suite)
        monitor.start()
        defer { monitor.willSleep() }
        let initial = try await waitFor {
            monitor.repositories.first { $0.name == "status-fixture" && $0.isSynchronized }
        }
        let keyboard = PopoverKeyboard()
        var keyboardSelection: String?
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 460, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            PopoverView(monitor: monitor, updates: Updates(preferences: preferences), preferences: preferences,
                        applications: applications, keyboard: keyboard, dismiss: {}, addFolder: {},
                        settings: {}, about: {}, editWebsites: { _ in }, inspect: { keyboardSelection = $0.name },
                        branches: branches)
        })
        defer { window.close() }
        let inspectorWindow = inspector.present(initial)
        defer {
            inspectorWindow.close()
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        window.makeKeyAndOrderFront(nil)

        let popoverView = try #require(window.contentView)
        let inspectorView = try #require(inspectorWindow.contentView)
        _ = try await waitForText(in: popoverView) { $0.contains("Clean and synchronised") }

        keyboard.keys.send(.next)
        keyboard.keys.send(.inspect)
        #expect(keyboardSelection == "status-fixture")

        for file in tracked { try write(file, in: repo) }
        try write("new.txt", in: repo)
        _ = try await waitFor { monitor.summary.attention == 2 ? true : nil }
        let dirty = try await waitForText(in: popoverView) {
            $0.contains("Needs Attention") && $0.contains("6 files changed") && $0.contains("0 staged")
                && $0.contains("5 unstaged") && $0.contains("1 untracked")
        }
        #expect(!dirty.contains("Clean and synchronised"))
        keyboard.keys.send(.inspect)
        #expect(keyboardSelection == "status-fixture")
        try LookoutNativeCapture.write(window, named: "corrected-status")
        _ = try await waitForText(in: inspectorView) {
            $0.range(of: #"Unstaged[^\n]*5"#, options: .regularExpression) != nil
                && $0.range(of: #"Untracked[^\n]*1"#, options: .regularExpression) != nil
        }

        try git(repo, "restore", ".")
        try FileManager.default.removeItem(at: repo.appendingPathComponent("new.txt"))
        _ = try await waitFor { monitor.summary.attention == 1 ? true : nil }
        _ = try await waitForText(in: popoverView) { $0.contains("Clean and synchronised") && !$0.contains("6 files changed") }

        let remote = fixture.appendingPathComponent("origin.git")
        try git(fixture, "init", "--bare", remote.path)
        try git(repo, "remote", "add", "origin", remote.path)
        try git(repo, "switch", "-c", "fix/local-work")
        _ = try await waitForText(in: popoverView) { $0.contains("Unpublished Branches") && $0.contains("Unpublished branch") }
        try LookoutNativeCapture.write(window, named: "unpublished-branch", version: "0.7.0")

        let current = try #require(monitor.repositories.first { $0.id == initial.id })
        let issue = try #require(BranchIssue(repository: "studio/atlas", number: 29))
        let review = branches.show(.issue(.init(issue: issue, title: "Organise local projects",
                                               labels: ["enhancement"], defaultBranch: "main")), current)
        defer { if review.isVisible { review.close() } }
        let reviewView = try #require(review.contentView)
        _ = try await waitForText(in: reviewView) {
            $0.contains("Create Branch from Issue") && $0.contains("feature/29-organise-local-projects")
                && $0.contains("refs/heads/main")
        }
        try LookoutNativeCapture.write(review, named: "create-branch-from-issue", version: "0.7.0")
        review.close()
        window.makeKeyAndOrderFront(nil)
        let group = RepositoryGroupDefinition(name: "Client Projects")
        let tag = RepositoryTag(name: "Swift")
        #expect(preferences.saveGroup(group))
        #expect(preferences.saveTag(tag))
        var appearance = RepositoryPersonalisation()
        appearance.name = "Field Notes"
        appearance.icon = .symbol("book")
        appearance.colour = "28948F"
        appearance.group = group.id
        appearance.tags = [tag.id]
        preferences.setPersonalisation(appearance, for: current)
        preferences.repositoryGrouping = .custom
        for mode in RepositoryDisplayMode.allCases {
            preferences.repositoryDisplay.mode = mode
            try await Task.sleep(for: .milliseconds(150))
            _ = try await waitForText(in: popoverView) {
                $0.contains("Field Notes") && $0.contains("Client Projects") && (mode != .expanded || $0.contains("Swift"))
            }
            try LookoutNativeCapture.write(window, named: mode.rawValue.lowercased(), version: "0.7.0")
        }
        inspector.personalise(current)
        let editor = try #require(inspectorWindow.attachedSheet)
        let editorView = try #require(editor.contentView)
        _ = try await waitForText(in: editorView) { $0.contains("Personalise Repository") && $0.contains("Field Notes") }
        try LookoutNativeCapture.write(editor, named: "personalise", version: "0.7.0")
        inspectorWindow.endSheet(editor)
    }

    private func git(_ directory: URL, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path, "-c", "user.name=Lookout Test",
                             "-c", "user.email=lookout@example.invalid", "-c", "commit.gpgsign=false",
                             "-c", "core.hooksPath=/dev/null"] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null",
                               "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    private func write(_ file: String, in directory: URL, contents: String = "changed\n") throws {
        try contents.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    private func visibleText(in view: NSView) -> String {
        // Capture only the fixture view so the test can check the actual SwiftUI row and its labels.
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return "" }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func waitForText(in view: NSView, matching predicate: (String) -> Bool,
                             sourceLocation: SourceLocation = #_sourceLocation) async throws -> String {
        var visible = ""
        do {
            return try await waitFor({
                visible = visibleText(in: view)
                return predicate(visible) ? visible : nil
            }, sourceLocation: sourceLocation)
        } catch {
            Issue.record("Rendered text:\n\(visible)", sourceLocation: sourceLocation)
            throw error
        }
    }

    private func waitFor<Value>(_ value: () -> Value?, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Value {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(6)
        while clock.now < deadline {
            if let result = value() { return result }
            try await Task.sleep(for: .milliseconds(100))
        }
        return try #require(value(), sourceLocation: sourceLocation)
    }
}
