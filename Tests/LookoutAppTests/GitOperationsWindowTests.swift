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
                text = LookoutNativeCapture.text(window).replacingOccurrences(of: "AlI", with: "All")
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
        guard let image = composite(window) ?? bitmap(window)?.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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

    static func write(_ window: NSWindow, named name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["LOOKOUT_SCREENSHOT_DIR"] else { return }
        let pixels = try #require(composite(window))
        let data = try #require(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]))
        let path = URL(fileURLWithPath: directory).appendingPathComponent("0.3.0-\(name).png")
        try data.write(to: path, options: .atomic)
    }
}
