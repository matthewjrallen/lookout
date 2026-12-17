import AppKit
import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

struct RepositoryIconPicker: View {
    let repository: Repository
    let appearance: RepositoryPersonalisation
    let websites: RepositoryWebsites
    let display: RepositoryDisplayPreferences
    let initial: RepositoryIconChoice?
    let choose: (RepositoryIconChoice) -> Void
    let cancel: () -> Void
    var library = RepositoryIconLibrary.shared

    @ViewState<RepositoryIconChoice?> private var selection = nil
    @ViewState<RepositoryIconDiscovery?> private var discovery = nil
    @ViewState<Data?> private var currentImage = nil
    @ViewState<UUID?> private var scanID = nil
    @ViewState<Bool> private var scanning = true
    @ViewState<Bool> private var importing = false
    @ViewState<Bool> private var processingImport = false
    @ViewState<Bool> private var showsSymbols = false
    @ViewState<String?> private var error = nil
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    automatic
                    ForEach(sections, id: \.self) { source in section(source) }
                }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            actions
        }
        .padding(20)
        .frame(minWidth: 635, idealWidth: 790, minHeight: 475, idealHeight: 650)
        .task(id: scanID) {
            if scanID == nil {
                selection = initial
                currentImage = await library.displayData(appearance.icon, path: repository.path, websites: websites)
                let result = await library.discovery(path: repository.path, websites: websites)
                if !Task.isCancelled { discovery = result }
            } else {
                let result = await library.rescan(path: repository.path, websites: websites)
                guard !Task.isCancelled else { return }
                discovery = result
                if appearance.icon == .automatic { currentImage = result.recommended?.png }
                NotificationCenter.default.post(name: .repositoryIconRescanned, object: repository.path)
            }
            if !Task.isCancelled { scanning = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [
            .png, .jpeg, .webP, UTType("com.apple.icns") ?? .image, UTType("com.microsoft.ico") ?? .image
        ], onCompletion: importImage)
    }

    private var sections: [RepositoryIconSource] {
        [.localFile, .applicationAsset, .wordPressTheme, .localWebsite, .productionWebsite]
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 9) {
                RepositoryIconArtwork(bitmap: currentImage, icon: appearance.icon, colour: appearance.colour, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose Repository Icon").font(.title2.bold())
                    Text(repository.name).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(appearance.icon == .automatic ? "Current icon · Automatic" : "Current icon · Manual")
                        .font(.subheadline.weight(.medium))
                    Text(currentOrigin).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(currentOrigin)
                }.accessibilityElement(children: .combine)
            }
            Text("Repository Row Preview").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            RepositoryIconRowPreview(repository: repository, appearance: appearance, display: display) { size in
                RepositoryIconArtwork(bitmap: previewImage, icon: selection?.icon ?? appearance.icon,
                                      colour: display.showsColours ? appearance.colour : nil, size: size)
            }
            if let selection {
                Text(selectionLabel(selection)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(selectionLabel(selection))
            }
        }
    }

    private var previewImage: Data? {
        switch selection {
        case .automatic: discovery?.recommended?.png
        case .image(let candidate): candidate.png
        case .symbol: nil
        case nil: currentImage
        }
    }

    private var currentOrigin: String {
        switch appearance.icon {
        case .automatic: discovery?.recommended?.origin.location ?? (discovery == nil ? "Loading…" : "Folder symbol")
        case .image: appearance.iconOrigin?.location ?? "Saved image"
        case .symbol(let name): name
        }
    }

    private func selectionLabel(_ selection: RepositoryIconChoice) -> String {
        switch selection {
        case .automatic: "Automatic · " + (discovery?.recommended?.origin.location ?? "Folder symbol")
        case .image(let candidate): "Manual · " + candidate.origin.source.title + " · " + candidate.origin.location
        case .symbol(let name): "Manual · System symbol · " + name
        }
    }

    private var automatic: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recommended").font(.headline)
            if discovery == nil {
                Text("Searching local project files…").font(.caption).foregroundStyle(.secondary)
            } else {
                let recommended = discovery?.recommended
                card(bitmap: recommended?.png, title: recommended?.origin.source.title ?? "Folder Symbol",
                     location: recommended?.origin.location ?? "Default repository icon",
                     detail: recommended.map { metadata($0.origin) } ?? "System symbol",
                     choice: .automatic, accessibilityTitle: "Automatic recommendation")
                    .frame(maxWidth: 365)
                if discovery?.candidates.isEmpty == true {
                    Text("No image icons found. You can import an image or choose a system symbol.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func section(_ source: RepositoryIconSource) -> some View {
        let candidates = discovery?.candidates.filter { $0.origin.source == source } ?? []
        if !candidates.isEmpty || source == .localWebsite || source == .productionWebsite {
            VStack(alignment: .leading, spacing: 6) {
                Text(source.title).font(.headline)
                if let status = websiteMessage(source, hasCandidates: !candidates.isEmpty) {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if !candidates.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 265), spacing: 8)], spacing: 8) {
                        ForEach(candidates, id: \.origin.location) { candidate in
                            let origin = candidate.origin
                            card(bitmap: candidate.png, title: origin.location, location: origin.themeDirectory,
                                 detail: metadata(origin), choice: .image(candidate), accessibilityTitle: source.title)
                        }
                    }
                }
            }
        }
    }

    private func websiteMessage(_ source: RepositoryIconSource, hasCandidates: Bool) -> String? {
        switch discovery?.websiteStatus[source] {
        case .notConfigured: "Set a URL in Project Websites to search this source."
        case .readyToScan: "Select Rescan Icons to check this website."
        case .found: nil
        case .noIcons: hasCandidates ? "No supported images found this time. Showing previously discovered icons."
            : "The website returned no supported icon images."
        case .unavailable: hasCandidates ? "Website unavailable. Showing previously discovered icons." : "Website unavailable."
        case nil: scanning ? "Waiting for discovery…" : nil
        }
    }

    private func metadata(_ origin: RepositoryIconOrigin) -> String {
        "\(origin.width) × \(origin.height) · \(origin.format)"
    }

    private func card(bitmap: Data?, title: String, location: String?, detail: String,
                      choice: RepositoryIconChoice, accessibilityTitle: String) -> some View {
        let selected = selection == choice
        return Button { selection = choice } label: {
            HStack(spacing: 8) {
                RepositoryIconArtwork(bitmap: bitmap, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if let location { Text(location).font(.caption).lineLimit(1).truncationMode(.middle) }
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? palette.accent.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? palette.accent : Color.primary.opacity(0.14)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([title, location, detail].compactMap { $0 }.joined(separator: " · "))
        .accessibilityLabel([accessibilityTitle, title, location, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Rescan Icons", systemImage: "arrow.clockwise") { scanning = true; scanID = UUID() }
                    .disabled(scanning)
                if scanning {
                    ProgressView().controlSize(.small)
                    Text(scanID == nil ? "Finding local icons…" : "Rescanning local files and configured websites…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore Automatic") { selection = .automatic }
            }
            HStack {
                Button("Import Image…") { importing = true }.disabled(processingImport)
                Button("Choose System Symbol…") { showsSymbols = true }
                    .popover(isPresented: $showsSymbols) {
                        RepositorySymbolPicker { selection = .symbol($0); showsSymbols = false }
                    }
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Use Selected Icon") { if let selection { choose(selection) } }
                    .keyboardShortcut(.defaultAction).disabled(selection == nil || processingImport)
            }
            if processingImport { ProgressView("Preparing image…").controlSize(.small) }
        }
    }

    private func importImage(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        processingImport = true
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
                processingImport = false
            }
            do {
                selection = .image(try await library.importCandidate(url))
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
