import LookoutCore
import SwiftUI

struct WorkingTreeReview: View {
    let repository: Repository
    let plan: WorkingTreePlan
    let settings: CommitSettings
    let confirm: (Set<InspectedFile.ID>) -> Void
    let cancel: () -> Void

    @ViewState<Set<InspectedFile.ID>> private var included = []
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label(plan.action.rawValue, systemImage: plan.action.symbol)
                    .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(repository.name + " · " + plan.branch).font(.headline)
                if let draft = plan.draft {
                    Text(draft.summary).font(.headline).textSelection(.enabled)
                    if settings.showsAuthor, let author = plan.author { Text(author).textSelection(.enabled) }
                    if settings.showsSigning, let signing = plan.signing {
                        Label(signing ? "Git commit signing enabled" : "Git commit signing disabled",
                              systemImage: signing ? "signature" : "info.circle")
                    }
                    Text("Git runs the repository’s configured commit hooks.").font(.caption).foregroundStyle(.secondary)
                } else if plan.files.contains(where: { $0.section == .untracked }) {
                    Text("This selection includes untracked files. Ignored files are excluded.")
                }
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let draft = plan.draft, !draft.details.isEmpty {
                        Text("Description").font(.headline)
                        Text(draft.details).textSelection(.enabled)
                    }
                    if let target = plan.pushTarget {
                        Label("Push Destination", systemImage: "arrow.up.circle").font(.headline)
                        Text(target.remote + "/" + (target.destinationBranch ?? "")).font(.callout)
                        Text(target.destination).textSelection(.enabled)
                        Text("Review the exact outgoing commits after the new commit is created. The push can include existing outgoing commits.")
                        let earlier = target.divergence?.ahead ?? 0
                        Text("\(earlier) existing outgoing \(earlier == 1 ? "commit" : "commits"), plus the proposed commit.")
                            .font(.callout)
                        ForEach(plan.outgoing) { commit in
                            Text("\(commit.shortHash)  \(commit.subject)").font(.caption)
                        }
                        if (target.divergence?.ahead ?? 0) > plan.outgoing.count {
                            Text("The remaining commits are available in the outgoing review.").font(.caption)
                        }
                    } else if plan.needsPublication {
                        Label("No upstream is configured. Git will create a local commit. Use Publish Branch to review a destination.",
                              systemImage: "arrow.up.circle")
                    }
                    HStack {
                        Text("\(included.count) of \(plan.files.count) Files").font(.headline)
                        if let stats = plan.statistics { Text("+\(stats.additions) −\(stats.deletions)").monospacedDigit() }
                    }
                    if settings.warnsAboutSensitivePaths, plan.files.contains(where: \.mayContainSecrets) {
                        Label("Review files that may contain secrets before including them. This check uses filenames.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.files) { file in
                            if plan.draft == nil {
                                Toggle(isOn: Binding(get: { included.contains(file.id) }, set: {
                                    if $0 { included.insert(file.id) } else { included.remove(file.id) }
                                })) {
                                    fileLabel(file)
                                }.toggleStyle(.checkbox)
                            } else { fileLabel(file) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            Divider()
            HStack {
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(plan.draft == nil ? plan.action.rawValue : "Create Commit") { confirm(included) }
                    .keyboardShortcut(.defaultAction).disabled(included.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 570, height: 415)
        .background { ThemeBackground(palette: palette) }
        .onAppear {
            included = Set(plan.files.filter { !$0.mayContainSecrets }.map(\.id))
        }
    }

    private func fileLabel(_ file: InspectedFile) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(file.reviewPath).lineLimit(3).truncationMode(.middle).help(file.reviewPath)
            Spacer()
            Text(file.mayContainSecrets && settings.warnsAboutSensitivePaths ? "Review for secrets" : file.change)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
