import Darwin
import Foundation
@testable import LookoutCore
import Testing

struct PerformanceTests {
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"))
    func benchmarkMonitoringCollections() async throws {
        for count in [10, 50, 100] {
            let fixture = try Fixture()
            let bare = fixture.root.appendingPathComponent("shared-remote.git")
            try fixture.run(fixture.root, "init", "--bare", bare.path)
            let calls = fixture.root.appendingPathComponent("commands")
            let wrapper = try fixture.script("""
            echo git >> '\(calls.path)'
            for argument in "$@"; do
                if [ "$argument" = fetch ]; then
                    echo start >> '\(calls.path)'
                    '\(fixture.git)' "$@"
                    result=$?
                    echo end >> '\(calls.path)'
                    exit "$result"
                fi
            done
            exec '\(fixture.git)' "$@"
            """)
            let client = GitClient(executable: wrapper.path)
            let collection = fixture.root.appendingPathComponent("collection")
            var sample = collection
            for index in 0..<count {
                let location = index % 5 == 1 ? "project-\(index - 1)/plugins/nested-\(index)" : "project-\(index)"
                let repo = try fixture.repository("collection/\(location)")
                if index == count - 1 { sample = repo }
                for directory in ["src/components/views", "docs/reference", "node_modules/framework/dist",
                                  "vendor/library/includes", ".ddev/.cache", "DerivedData/Build/Products"] {
                    try FileManager.default.createDirectory(at: repo.appendingPathComponent(directory),
                                                            withIntermediateDirectories: true)
                    for example in 0..<12 {
                        try fixture.write("fixture \(example)\n", "\(directory)/fixture-\(example)", in: repo)
                    }
                }
                try fixture.write("node_modules/\nvendor/\n.ddev/\nDerivedData/\nplugins/\n", ".gitignore", in: repo)
                try fixture.run(repo, "add", ".")
                try fixture.run(repo, "commit", "-m", "Add project fixture")
                try fixture.run(repo, "remote", "add", "server", bare.path)
                try fixture.run(repo, "push", "-u", "server", "trunk:refs/heads/project-\(index)")
            }

            let root = MonitoredFolder(path: RepositoryDiscovery.canonicalPath(collection))
            var start = ProcessInfo.processInfo.systemUptime
            let cold = RepositoryDiscovery.scan(root)
            let coldTime = ProcessInfo.processInfo.systemUptime - start
            start = ProcessInfo.processInfo.systemUptime
            let warm = RepositoryDiscovery.scan(cold)
            let warmTime = ProcessInfo.processInfo.systemUptime - start
            try #require(warm.repositories.count == count)

            let suite = "LookoutBenchmark." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = Preferences(defaults: defaults)
            preferences.add([collection])
            let monitor = Monitor(preferences: preferences, checker: client)
            let heartbeat = Heartbeat()
            let pulse = Task { await heartbeat.run() }
            defer { pulse.cancel() }
            start = ProcessInfo.processInfo.systemUptime
            monitor.start()
            try await wait(seconds: 60) { !monitor.isRefreshing && monitor.repositories.count == count }
            let full = ProcessInfo.processInfo.systemUptime - start
            pulse.cancel()
            var active = 0
            var peak = 0
            let commands = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
            for command in commands {
                if command == "start" { active += 1; peak = max(peak, active) }
                if command == "end" { active -= 1 }
            }

            let snapshots = monitor.repositories
            try fixture.write("", "commands", in: fixture.root)
            start = ProcessInfo.processInfo.systemUptime
            await withTaskGroup(of: Void.self) { group in
                for worker in 0..<3 {
                    group.addTask {
                        for index in stride(from: worker, to: snapshots.count, by: 3) {
                            _ = await client.check(snapshots[index], fetch: false, force: false)
                        }
                    }
                }
            }
            let local = ProcessInfo.processInfo.systemUptime - start
            let localCalls = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n").count

            var latency = "-"
            #if LOOKOUT_BASELINE
            let measureEvent = count == 10
            #else
            let measureEvent = true
            #endif
            if measureEvent {
                start = ProcessInfo.processInfo.systemUptime
                try fixture.write("changed", "initial", in: sample)
                try await wait(seconds: 45) { monitor.summary.uncommitted == 1 }
                latency = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - start)
            }
            let before = cpuSeconds()
            let idleStart = ProcessInfo.processInfo.systemUptime
            try await Task.sleep(for: .seconds(3))
            let idle = (cpuSeconds() - before) / (ProcessInfo.processInfo.systemUptime - idleStart) * 100
            print(String(format: "BENCH %d cold=%.3f warm=%.3f local=%.3f full=%.3f localGit=%d fullGit=%d peakFetch=%d event=%@ idleCPU=%.2f rssMiB=%.1f mainGapMs=%.1f",
                         count, coldTime, warmTime, local, full, localCalls, commands.count - count * 2, peak,
                         latency, idle, residentMiB(), heartbeat.longestGap * 1000))
        }
    }

    @MainActor private func wait(seconds: Double, for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    private func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private func residentMiB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return Double(info.resident_size) / 1_048_576
    }
}

@MainActor private final class Heartbeat {
    private(set) var longestGap = 0.0

    func run() async {
        var last = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            let now = ProcessInfo.processInfo.systemUptime
            longestGap = max(longestGap, now - last)
            last = now
        }
    }
}

extension PerformanceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"))
    func benchmarkDeveloperList() {
        for count in [10, 50, 100, 500] {
            let repositories = (0..<count).map { index in
                var repository = Repository(path: "/projects/workspace/Project-\(index)")
                repository.tree = WorkingTree()
                repository.tree?.branch = index.isMultiple(of: 3) ? "feature/directory" : "main"
                repository.tree?.changed = index.isMultiple(of: 4) ? 1 : 0
                repository.remote.divergence = Divergence(ahead: index % 4, behind: index % 3)
                repository.remote.checkedAt = Date()
                repository.lastActivity = Date(timeIntervalSince1970: Double(index))
                return repository
            }
            let folder = MonitoredFolder(path: "/projects/workspace", repositories: Set(repositories.map(\.path)))

            func measure(query: String = "", filter: RepositoryFilter = .all, sort: RepositorySort = .priority) -> Double {
                var samples: [Double] = []
                var observed = 0
                for _ in 0..<30 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let list = RepositoryList(repositories: repositories, folders: [folder], favourites: [],
                                              query: query, filter: filter, sort: sort, grouping: .folder,
                                              visibility: .show, separateFavourites: true)
                    observed += list.matchingCount
                    samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                }
                #expect(observed > 0)
                return samples.sorted()[samples.count / 2]
            }
            print("Developer list (\(count)) median ms, all/search/filter/sort: " +
                  [measure(), measure(query: "directory"), measure(filter: .diverged), measure(sort: .activity)]
                    .map { String(format: "%.3f", $0) }.joined(separator: " / "))
        }
    }
}
