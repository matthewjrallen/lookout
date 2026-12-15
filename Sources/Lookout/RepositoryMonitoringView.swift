import LookoutCore
import SwiftUI

struct RepositoryMonitoringView: View {
    let monitor: Monitor
    let preferences: Preferences
    let repository: Repository

    private enum Preset: String, CaseIterable, Identifiable {
        case global = "Global Defaults"
        case frequent = "Frequent"
        case standard = "Standard"
        case reduced = "Reduced"
        case custom = "Custom"
        var id: Self { self }
        var intervals: RepositoryMonitoring? {
            switch self {
            case .global: .init()
            case .frequent: .init(local: 15, remote: 120)
            case .standard: .init(local: 30, remote: 300)
            case .reduced: .init(local: 120, remote: 900)
            case .custom: nil
            }
        }
    }

    var body: some View {
        let value = preferences.monitoring(for: repository)
        let intervals = value.effective(global: preferences.intervals)
        VStack(alignment: .leading, spacing: 8) {
            Picker("Schedule", selection: Binding(
                get: { Preset.allCases.first { $0.intervals == value } ?? .custom },
                set: { newValue in update(newValue.intervals ?? .init(local: value.local ?? intervals.local, remote: nil)) }
            )) {
                ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
            }
            interval("Local fallback", value: value.local, options: [15, 30, 60, 120, 300]) {
                update(.init(local: $0, remote: value.remote))
            }
            interval("Git fetch", value: value.remote, options: [60, 120, 300, 600, 900, 1800]) {
                update(.init(local: value.local, remote: $0))
            }
            Text("Local fallback every \(duration(intervals.local)) · Git fetch every \(duration(intervals.remote))")
                .font(.caption).foregroundStyle(.secondary)
            if preferences.filesystemMonitoring { Text("Filesystem events also trigger local checks.").font(.caption).foregroundStyle(.secondary) }
            if repository.isPaused { Label("Monitoring paused", systemImage: "pause.circle").font(.caption) }
        }
    }

    private func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }

    private func interval(_ title: String, value: Int?, options: [Int], update: @escaping (Int?) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: update)) {
            Text("Use Global Interval").tag(Int?.none)
            ForEach(Array(Set(options + [value].compactMap { $0 })).sorted(), id: \.self) {
                Text(duration($0)).tag(Optional($0))
            }
        }
    }

    private func update(_ value: RepositoryMonitoring) {
        preferences.setMonitoring(value, for: repository)
        monitor.monitoringOverridesChanged()
    }
}
