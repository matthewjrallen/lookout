import AppKit
@testable import Lookout
import LookoutCore
import SwiftUI
import Testing
import Vision

@MainActor
struct GitOperationsWindowTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func presentsQuickActionsConfirmationsProgressAndHistoryWithRealRepositories() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let previousIcon = app.applicationIconImage
        if let path = ProcessInfo.processInfo.environment["LOOKOUT_SCREENSHOT_ICON"],
           let icon = NSImage(contentsOfFile: path) { app.applicationIconImage = icon }
        defer { app.applicationIconImage = previousIcon }
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let repositories = fixture.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: repositories, withIntermediateDirectories: false)
        let remote = fixture.appendingPathComponent("server.git")
        let peer = fixture.appendingPathComponent("Peer")
        let project = repositories.appendingPathComponent("Field Notes")
        let dirtyProject = repositories.appendingPathComponent("Working Draft")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try git(fixture, "init", "--bare", "--initial-branch=main", remote.path)
        try git(project, "init", "--initial-branch=main")
        try write("Original notes", "notes.txt", in: project)
        try git(project, "add", "notes.txt")
        try git(project, "commit", "-m", "Add initial notes")
        try git(project, "remote", "add", "server", remote.path)
        try git(project, "push", "-u", "server", "main")
        try git(fixture, "clone", "--quiet", remote.path, peer.path)
        try git(fixture, "clone", "--quiet", remote.path, dirtyProject.path)
        try write("A local draft", "draft.txt", in: dirtyProject)
        try write("Incoming notes", "notes.txt", in: peer)
        try git(peer, "commit", "-am", "Update the field notes")
        try git(peer, "push")

        let gate = fixture.appendingPathComponent("allow-merge")
        let entered = fixture.appendingPathComponent("merging")
        let wrapper = fixture.appendingPathComponent("git-wrapper")
        try write("""
        #!/bin/sh
        for argument in "$@"; do
            if [ "$argument" = merge ]; then
                /usr/bin/touch '\(entered.path)'
                while [ ! -f '\(gate.path)' ]; do /bin/sleep 0.05; done
                break
            fi
        done
        exec /usr/bin/git "$@"
        """, "git-wrapper", in: fixture)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: wrapper.path)
        defer { try? write("", "allow-merge", in: fixture) }

        let suite = "LookoutGitOperationWindows." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        let preferences = Preferences(defaults: defaults)
        preferences.appearance.mode = .light
        preferences.add([repositories])
        let client = GitClient(executable: wrapper.path)
        let monitor = Monitor(preferences: preferences, checker: client)
        let operations = GitOperationQueue(monitor: monitor, service: GitOperationService(git: client),
                                           preferences: preferences, defaults: defaults)
        let applications = DeveloperApplications()
        let operationWindows = GitOperationsWindow()
        let inspectors = InspectorWindows(monitor: monitor, preferences: preferences, applications: applications,
                                          frameName: suite, gitOperations: operations)
        monitor.start()
        defer { monitor.willSleep() }
        try await waitFor {
            monitor.repositories.count == 2 && !monitor.isRefreshing &&
                monitor.repositories.allSatisfy { $0.remote.divergence?.behind == 1 }
        }
        let repo = try #require(monitor.repositories.first { $0.name == "Field Notes" })
        let popover = NSWindow(contentRect: NSRect(x: 70, y: 70, width: 460, height: 540), styleMask: [.titled],
                               backing: .buffered, defer: false)
        popover.isReleasedWhenClosed = false
        popover.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            PopoverView(monitor: monitor, updates: Updates(preferences: preferences), preferences: preferences,
                        applications: applications, keyboard: PopoverKeyboard(), dismiss: {}, addFolder: {}, settings: {},
                        about: {}, editWebsites: { _ in }, inspect: { _ in }, gitOperations: operations)
        })
        popover.makeKeyAndOrderFront(nil)
        defer { popover.close() }
        try await expectText(in: popover, ["Fetch All", "Pull All", "Push All", "Field Notes"])
        try LookoutNativeCapture.write(popover, named: "quick-actions")

        let inspector = inspectors.present(repo)
        defer { inspector.close() }
        try await expectText(in: inspector, ["Field Notes", "Incoming", "Outgoing"])
        inspector.orderOut(nil)

        operations.request(.pull)
        let window = operationWindows.present(.activity, operations: operations, preferences: preferences, monitor: monitor) {
            repository, action, target in _ = inspectors.present(repository, action: action, target: target)
        }
        defer { window.close() }
        try await expectText(in: window, ["Pull fast-forwards", "eligible", "skipped", "Field Notes", "Working Draft", "Uncommitted", "Review Commits"])
        try LookoutNativeCapture.write(window, named: "bulk-preview")
        operations.dismissPreview()

        operations.request(.pull, repository: repo)
        try await expectText(in: window, ["Pull", "Field Notes", "server/main", "incoming", "Review Commits"])
        try LookoutNativeCapture.write(window, named: "pull-confirmation")
        let reviewTarget = try #require(operations.preview?.candidates.first?.eligibility.target)
        _ = inspectors.present(repo, action: .pull, target: reviewTarget)
        try await expectText(in: inspector, ["Operation preview", "Update the field notes", "Pull Incoming Commits"])
        try LookoutNativeCapture.write(inspector, named: "inspector-actions")
        inspector.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        operations.confirm(selected: [repo.path])
        try await waitFor { FileManager.default.fileExists(atPath: entered.path) }
        try await expectText(in: window, ["Pull", "running", "Checking repository and running Git"])
        try LookoutNativeCapture.write(window, named: "operation-progress")
        window.orderOut(nil)
        popover.orderOut(nil)
        try write("", "allow-merge", in: fixture)
        try await waitFor { operations.batch?.isRunning == false }
        _ = operationWindows.present(.activity, operations: operations, preferences: preferences, monitor: monitor) { _, _, _ in }
        try await expectText(in: window, ["Pull Results", "Fast-forward pull completed", "0 incoming"])
        try LookoutNativeCapture.write(window, named: "operation-results")
        let pulled = try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8)
        #expect(pulled == "Incoming notes")
        #expect(monitor.repositories.first { $0.path == repo.path }?.isSynchronized == true)

        try write("Outgoing notes", "notes.txt", in: project)
        try git(project, "commit", "-am", "Share updated field notes")
        try await waitFor { monitor.repositories.first { $0.path == repo.path }?.remote.divergence?.ahead == 1 }
        let pushed = try #require(monitor.repositories.first { $0.path == repo.path })
        operations.request(.push, repository: pushed)
        try await expectText(in: window, ["Push", "server.git", "outgoing", "Default or commonly used default branch"])
        try LookoutNativeCapture.write(window, named: "push-confirmation")
        operations.confirm(selected: [repo.path], acceptsDefaultBranch: true)
        try await waitFor { operations.batch?.isRunning == false }
        try await expectText(in: window, ["Push Results", "Push completed"])
        try git(peer, "pull", "--ff-only")
        let received = try String(contentsOf: peer.appendingPathComponent("notes.txt"), encoding: .utf8)
        #expect(received == "Outgoing notes")

        _ = operationWindows.present(.history, operations: operations, preferences: preferences, monitor: monitor) { _, _, _ in }
        try await expectText(in: window, ["History", "Clear History", "Push completed", "Fast-forward pull completed"])
        try LookoutNativeCapture.write(window, named: "operation-history")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func repositorySummariesToggleIndependentlyOfActionsAndFollowLiveBranches() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let previousIcon = app.applicationIconImage
        if let path = ProcessInfo.processInfo.environment["LOOKOUT_SCREENSHOT_ICON"],
           let icon = NSImage(contentsOfFile: path) { app.applicationIconImage = icon }
        defer { app.applicationIconImage = previousIcon }
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projects = fixture.appendingPathComponent("Projects")
        let incoming = projects.appendingPathComponent("Field Notes")
        let current = projects.appendingPathComponent("Trail Guide")
        let peer = fixture.appendingPathComponent("Peer")
        let remote = fixture.appendingPathComponent("server.git")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        try git(fixture, "init", "--bare", "--initial-branch=main", remote.path)
        try git(incoming, "init", "--initial-branch=main")
        try write("Original notes", "notes.txt", in: incoming)
        try git(incoming, "add", "notes.txt")
        try git(incoming, "commit", "-m", "Add field notes")
        try git(incoming, "remote", "add", "origin", remote.path)
        try git(incoming, "push", "-u", "origin", "main")
        try git(fixture, "clone", "--quiet", remote.path, peer.path)
        try git(peer, "commit", "--allow-empty", "-m", "Update field notes")
        try git(peer, "push")
        try git(fixture, "clone", "--quiet", remote.path, current.path)
        // A supported web link with no upstream traffic. All monitoring fetches use the local origin.
        try git(incoming, "remote", "add", "web", "https://github.com/example/field-notes.git")
        try git(incoming, "config", "remote.web.skipDefaultUpdate", "true")

        let suite = "LookoutRepositoryRows." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.appearance.mode = .light
        preferences.repositoryGrouping = .status
        preferences.add([projects])
        let gitClient = GitClient()
        let monitor = Monitor(preferences: preferences, checker: gitClient)
        let operations = GitOperationQueue(monitor: monitor, service: GitOperationService(git: gitClient),
                                           preferences: preferences, defaults: defaults)
        let keyboard = PopoverKeyboard()
        let applications = DeveloperApplications()
        let branchWindows = BranchWindows(monitor: monitor, preferences: preferences, queue: operations,
                                          applications: applications, handoff: {}, inspect: { _ in }, activity: {})
        var inspected: [String] = []
        var requested: [GitAction] = []
        monitor.start()
        defer { monitor.willSleep() }
        try await waitFor {
            monitor.repositories.first { $0.name == "Field Notes" }?.remote.divergence?.behind == 1
                && monitor.repositories.first { $0.name == "Trail Guide" }?.isSynchronized == true
        }
        let first = try #require(monitor.repositories.first { $0.name == "Field Notes" })
        let window = NSWindow(contentRect: NSRect(x: 70, y: 70, width: 460, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            PopoverView(monitor: monitor, updates: Updates(preferences: preferences), preferences: preferences,
                        applications: applications, keyboard: keyboard, dismiss: {}, addFolder: {}, settings: {},
                        about: {}, editWebsites: { _ in }, inspect: { inspected.append($0.id) }, gitOperations: operations,
                        performGitAction: { action, _ in requested.append(action) }, branches: branchWindows)
        })
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        try await expectText(in: window, ["Field Notes", "1 to pull", "Trail Guide", "Clean and synchronised"])
        try LookoutNativeCapture.write(window, named: "collapsed-light", version: "0.3.5")

        func toolbar() -> Bool {
            LookoutNativeCapture.text(window).localizedCaseInsensitiveContains("Terminal")
        }
        func click(_ label: String) throws {
            let point = try #require(LookoutNativeCapture.point(of: label, in: window))
            try button(at: point).performClick(nil)
        }
        func button(at point: CGPoint) throws -> NSButton {
            let view = try #require(window.contentView)
            func buttons(in node: NSView) -> [NSButton] {
                (node as? NSButton).map { [$0] } ?? node.subviews.flatMap(buttons)
            }
            let controls = buttons(in: view)
            return try #require(controls.first { $0.convert($0.bounds, to: view).contains(point) }, Comment(rawValue:
                "Point \(point) | buttons \(controls.map { $0.convert($0.bounds, to: view) })"
            ))
        }
        func toolbarBelow(_ repository: String) -> Bool {
            guard let toolbar = LookoutNativeCapture.point(of: "Terminal", in: window),
                  let summary = LookoutNativeCapture.point(of: repository, in: window),
                  let view = window.contentView else { return false }
            let distance = view.isFlipped ? toolbar.y - summary.y : summary.y - toolbar.y
            return (15...80).contains(distance)
        }

        #expect(!toolbar())
        let title = try #require(LookoutNativeCapture.point(of: "Field Notes", in: window))
        let branch = try #require(LookoutNativeCapture.point(of: "main", in: window))
        #expect(branch.x > title.x)
        #expect(abs(branch.y - title.y) < 4)
        // The selector and summary must have distinct hit targets even when collapsed.
        #expect(try button(at: branch) !== button(at: title))
        try click("Field Notes")
        try await waitFor { toolbarBelow("Field Notes") }
        try LookoutNativeCapture.write(window, named: "expanded-light", version: "0.3.5")
        preferences.appearance.mode = .dark
        try await waitFor { window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
        try LookoutNativeCapture.write(window, named: "expanded-dark", version: "0.3.5")
        let status = try #require(LookoutNativeCapture.point(of: "1 to pull", in: window))
        let expandedTitle = try #require(LookoutNativeCapture.point(of: "Field Notes", in: window))
        let controlY = (expandedTitle.y + status.y) / 2
        let root = try #require(window.contentView)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let controls = descendants(root)
        let menu = try #require(controls.compactMap { $0 as? NSPopUpButton }.first {
            $0.toolTip == "Git Actions" && $0.item(withTitle: "Pull")?.isEnabled == true
        })
        let pull = try #require(menu.item(withTitle: "Pull"))
        let menuFrame = menu.convert(menu.bounds, to: root)
        let inspectorButton = try button(at: CGPoint(x: menuFrame.minX - 10, y: controlY))
        inspectorButton.performClick(nil)
        NSApp.sendAction(try #require(pull.action), to: pull.target, from: pull)
        try await waitFor { inspected == [first.id] && requested == [.pull] }
        #expect(toolbarBelow("Field Notes"))
        try click("1 to pull")
        try await waitFor { !toolbar() }
        try click("Field Notes")
        try await waitFor { toolbarBelow("Field Notes") }
        try click("Trail Guide")
        try await waitFor { toolbarBelow("Trail Guide") && !toolbarBelow("Field Notes") }
        try click("Field Notes")
        try await waitFor { toolbarBelow("Field Notes") && !toolbarBelow("Trail Guide") }

        let longBranch = "review/" + String(repeating: "long-branch-name-", count: 10) + "end"
        try git(incoming, "switch", "-c", longBranch)
        try git(incoming, "branch", "--set-upstream-to=origin/main")
        try await expectText(in: window, ["Field Notes", "review/"])
        #expect(toolbarBelow("Field Notes"))
        try LookoutNativeCapture.write(window, named: "long-branch-dark", version: "0.3.5")

        try git(incoming, "switch", "--track", "-c", "fieldwork", "origin/main")
        try await expectText(in: window, ["fieldwork", "Field Notes", "Clean and synchronised"])
        #expect(toolbarBelow("Field Notes"))
        try git(incoming, "switch", "--detach")
        try await expectText(in: window, ["Detached HEAD"])
        #expect(toolbarBelow("Field Notes"))
        keyboard.presented.send(())
        try await waitFor { !toolbar() }

        try click("Trail Guide")
        try await waitFor { toolbarBelow("Trail Guide") }
        preferences.currentVisibility = .hide
        try await expectText(in: window, ["up to date and hidden"])
        preferences.currentVisibility = .show
        try await expectText(in: window, ["Trail Guide"])
        #expect(!toolbar())

        try click("Trail Guide")
        try await waitFor { toolbarBelow("Trail Guide") }
        for theme in ColourTheme.allCases where theme != .native {
            preferences.appearance.family = theme
            try await expectText(in: window, ["Trail Guide", "Clean and synchronised", "Terminal"])
            #expect(toolbarBelow("Trail Guide"))
        }
    }

    private func git(_ directory: URL, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path, "-c", "user.name=Lookout Test", "-c",
                             "user.email=lookout@example.invalid", "-c", "commit.gpgsign=false",
                             "-c", "core.hooksPath=/dev/null"] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    private func write(_ contents: String, _ name: String, in directory: URL) throws {
        try contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func waitFor(_ predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !predicate(), clock.now < deadline { try await Task.sleep(for: .milliseconds(80)) }
        try #require(predicate())
    }

    private func expectText(in window: NSWindow, _ expected: [String]) async throws {
        var text = ""
        do {
            try await waitFor {
                text = LookoutNativeCapture.text(window)
                    .replacingOccurrences(of: "AlI", with: "All")
                    .replacingOccurrences(of: "AII", with: "All")
                return expected.allSatisfy { text.localizedCaseInsensitiveContains($0) }
            }
        } catch {
            Issue.record("Rendered text in \(window.title):\n\(text)")
            throw error
        }
    }
}

@MainActor
enum LookoutNativeCapture {
    private static func bitmap(_ window: NSWindow) -> NSBitmapImageRep? {
        guard let view = window.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    static func text(_ window: NSWindow) -> String {
        observations(window).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func point(of text: String, in window: NSWindow) -> CGPoint? {
        guard let view = window.contentView else { return nil }
        for observation in observations(window) {
            guard let candidate = observation.topCandidates(1).first,
                  let range = candidate.string.range(of: text, options: .caseInsensitive),
                  let bounds = try? candidate.boundingBox(for: range)?.boundingBox else { continue }
            let y = view.isFlipped ? 1 - bounds.midY : bounds.midY
            return CGPoint(x: bounds.midX * view.bounds.width, y: y * view.bounds.height)
        }
        return nil
    }

    private static func observations(_ window: NSWindow) -> [VNRecognizedTextObservation] {
        guard let image = composite(window) ?? bitmap(window)?.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    private static func composite(_ window: NSWindow) -> CGImage? {
        guard let native = bitmap(window)?.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: native.width, height: native.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            context.setFillColor(NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB)?.cgColor
                                 ?? CGColor(gray: 1, alpha: 1))
        }
        let frame = CGRect(x: 0, y: 0, width: native.width, height: native.height)
        context.fill(frame)
        context.draw(native, in: frame)
        return context.makeImage()
    }

    static func write(_ window: NSWindow, named name: String, version: String = "0.3.0") throws {
        guard let directory = ProcessInfo.processInfo.environment["LOOKOUT_SCREENSHOT_DIR"] else { return }
        let pixels = try #require(composite(window))
        let data = try #require(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]))
        let path = URL(fileURLWithPath: directory).appendingPathComponent("\(version)-\(name).png")
        try data.write(to: path, options: .atomic)
    }
}
