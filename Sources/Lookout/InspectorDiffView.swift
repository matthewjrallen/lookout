import AppKit
import LookoutCore
import SwiftUI

struct InspectorPatchView: View {
    enum Source: Hashable {
        case file(InspectedFile.ID, code: String, original: InspectionPath?)
        case commit(String, firstParent: String?)
    }

    private struct Request: Equatable {
        let source: Source
        let context: Int
        let ignoresWhitespace: Bool
        let reload: Int
        let checkedAt: Date?
    }

    let source: Source
    let options: DiffOptions
    let reload: Int
    var checkedAt: Date?
    var reloadsOnCheck = false
    var heading: String?
    var notice: String?
    let load: () async throws -> InspectionDiff
    let copy: (String, String) -> Void

    @ViewState<Request?> private var loadedRequest: Request?
    @ViewState<InspectionDiff?> private var patch: InspectionDiff?
    @ViewState<String?> private var error: String?
    @ViewState<Date?> private var displayedCheck: Date?
    @ViewState<Int> private var previewReload = 0

    var body: some View {
        let request = Request(source: source, context: options.context,
                              ignoresWhitespace: options.ignoresWhitespace, reload: reload,
                              checkedAt: reloadsOnCheck ? checkedAt : nil)
        VStack(spacing: 0) {
            if let heading {
                HStack {
                    Text(heading).font(.headline).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    if loadedRequest == request, let patch, !patch.text.isEmpty, patch.lines.count > 0,
                       !(patch.containsBinary && patch.isPreview) {
                        if !patch.containsBinary {
                            let added = patch.lines.lazy.filter { $0.kind == .addition }.count
                            let removed = patch.lines.lazy.filter { $0.kind == .deletion }.count
                            Text("+\(added) −\(removed)").font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("\(added) displayed additions, \(removed) displayed deletions")
                        }
                        let title = patch.isTruncated || patch.isPreview ? "Copy Displayed Preview" : "Copy Diff"
                        Button(title) { copy(patch.text, "Diff text copied") }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
            }
            if let notice { banner(notice, icon: "info.circle") }
            if loadedRequest != request {
                loading
            } else if let error {
                InspectorProblem(title: "Preview Unavailable", message: error)
            } else if let patch {
                if patch.isTruncated {
                    banner("Preview limit reached. The displayed text is truncated.", icon: "scissors")
                }
                if patch.containsBinary {
                    banner("Binary content has no text diff.", icon: "doc.questionmark")
                }
                if let checkedAt, let displayedCheck, checkedAt != displayedCheck {
                    HStack {
                        Label("The working tree was checked again. Reload to see the latest diff.", systemImage: "clock")
                        Spacer()
                        Button("Reload Diff") { previewReload += 1 }
                    }
                    .font(.callout).padding(8)
                    Divider()
                }
                if patch.lines.isEmpty || (patch.isPreview && patch.containsBinary) {
                    ContentUnavailableView(patch.containsBinary ? "Binary File" : "No Text Changes",
                                           systemImage: "doc.text.magnifyingglass",
                                           description: Text(emptyDescription(patch)))
                } else {
                    UnifiedDiffText(diff: patch, options: options)
                }
            } else {
                loading
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: LoadKey(request: request, generation: previewReload)) {
            let sampledCheck = checkedAt
            let result: Result<InspectionDiff, Error>
            do { result = .success(try await load()) }
            catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let newPatch):
                patch = newPatch
                error = nil
            case .failure(let failure):
                error = failure.localizedDescription
                patch = nil
            }
            displayedCheck = sampledCheck
            loadedRequest = request
        }
    }

    private struct LoadKey: Equatable {
        let request: Request
        let generation: Int
    }

    private var loading: some View {
        ProgressView("Loading diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyDescription(_ diff: InspectionDiff) -> String {
        if diff.containsBinary { return "Open the file in your editor to inspect it." }
        if diff.isTruncated { return "The first line exceeds the display limit." }
        if options.ignoresWhitespace && !diff.isPreview { return "Try turning off Ignore Whitespace in Diff Settings." }
        if diff.isPreview { return "This untracked file is empty." }
        return "Git reported no text changes for this selection."
    }

    private func banner(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(.quaternary.opacity(0.45))
    }
}

struct UnifiedDiffText: NSViewRepresentable {
    let diff: InspectionDiff
    let options: DiffOptions
    @Environment(\.themePalette) private var palette

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let text = NumberedDiffTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isRichText = false
        text.isSelectable = true
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.importsGraphics = false
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 7, height: 8)
        text.setAccessibilityLabel("Unified diff with original and modified line numbers")
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NumberedDiffTextView else { return }
        if text.wraps != options.wraps {
            scroll.hasHorizontalScroller = !options.wraps
            text.isHorizontallyResizable = !options.wraps
            text.autoresizingMask = options.wraps ? [.width] : []
            text.textContainer?.widthTracksTextView = options.wraps
            text.textContainer?.containerSize = NSSize(width: options.wraps ? scroll.contentSize.width : 10_000_000,
                                                       height: CGFloat.greatestFiniteMagnitude)
            if options.wraps { text.setFrameSize(NSSize(width: scroll.contentSize.width, height: text.frame.height)) }
            text.wraps = options.wraps
        }
        let size = min(24, max(9, options.fontSize))
        guard text.renderedDiff != diff || text.fontSize != size || text.statusStyle != palette.status else { return }
        let newDiff = text.renderedDiff != diff
        let selection = text.selectedRanges
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(size), weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: CGFloat(size), weight: .semibold)
        let width = diff.lines.reduce(1) { max($0, String(max($1.old ?? 0, $1.new ?? 0)).count) }
        let storage = NSMutableAttributedString()
        var gutters: [NSRange] = []
        for (index, line) in diff.lines.enumerated() {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            switch line.kind {
            case .addition, .deletion:
                let addition = line.kind == .addition
                let colour: NSColor = palette.status.palette == .standard
                    ? (addition ? .systemGreen : .systemRed)
                    : NSColor(palette.git(addition ? .clean : .conflict))
                attributes[.backgroundColor] = colour.withAlphaComponent(0.18)
                if palette.status.prominentSymbols { attributes[.font] = bold }
            case .hunk:
                attributes[.backgroundColor] = NSColor.controlAccentColor.withAlphaComponent(0.12)
                attributes[.font] = bold
            case .metadata: attributes[.foregroundColor] = NSColor.secondaryLabelColor
            case .context: break
            }
            func aligned(_ value: Int?) -> String {
                let number = value.map(String.init) ?? ""
                return String(repeating: " ", count: width - number.count) + number
            }
            let prefix = aligned(line.old) + "  " + aligned(line.new) + "   "
            gutters.append(NSRange(location: storage.length, length: prefix.utf16.count))
            storage.append(NSAttributedString(string: prefix, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor
            ]))
            let newline = index < diff.lines.count - 1 || diff.text.utf8.last == 10 ? "\n" : ""
            storage.append(NSAttributedString(string: line.text + newline, attributes: attributes))
        }
        text.textStorage?.setAttributedString(storage)
        text.gutters = gutters
        text.renderedDiff = diff
        text.fontSize = size
        text.statusStyle = palette.status
        if newDiff {
            text.setSelectedRange(NSRange(location: 0, length: 0))
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        } else {
            text.selectedRanges = selection
        }
    }
}

private final class NumberedDiffTextView: NSTextView {
    var wraps: Bool?
    var renderedDiff: InspectionDiff?
    var fontSize: Int?
    var statusStyle: StatusAccessibility?
    var gutters: [NSRange] = []

    override func copy(_ sender: Any?) {
        let value = string as NSString
        let pieces = selectedRanges.map { selection -> String in
            let range = selection.rangeValue
            let copy = NSMutableString(string: value.substring(with: range))
            for gutter in gutters.reversed() {
                if NSMaxRange(gutter) <= range.location { break }
                let overlap = NSIntersectionRange(range, gutter)
                if overlap.length > 0 {
                    copy.deleteCharacters(in: NSRange(location: overlap.location - range.location, length: overlap.length))
                }
            }
            return copy as String
        }
        if pieces.contains(where: { !$0.isEmpty }) { LookoutClipboard.copy(pieces.joined(separator: "\n")) }
    }
}
