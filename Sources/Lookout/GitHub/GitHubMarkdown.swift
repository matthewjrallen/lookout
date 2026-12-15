import SwiftUI

/// Text-only block renderer. Inline links go through a GitHub-only openURL policy.
struct GitHubMarkdown: View {
    let source: String
    init(_ source: String) { self.source = source }
    struct Block: Identifiable {
        let id: Int
        let style: String
        let value: AttributedString
    }
    @ViewState<[Block]> private var blocks = []

    nonisolated static func parse(_ text: String) -> [Block] {
        var code = false
        var blocks = [Block]()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if Task.isCancelled { break }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { code.toggle(); continue }
            var value = line
            var style = ""
            if code || line.hasPrefix("|") { style = "code" }
            else if value.hasPrefix("#") {
                style = "heading"
                value = String(value.drop(while: { $0 == "#" })).trimmed
            } else if value.hasPrefix(">") { style = "quote" }
            else if value.hasPrefix("- [ ] ") { value = "☐ " + value.dropFirst(6) }
            else if value.lowercased().hasPrefix("- [x] ") { value = "☑ " + value.dropFirst(6) }
            else if value.hasPrefix("- ") || value.hasPrefix("* ") { value = "• " + value.dropFirst(2) }
            value = value.replacingOccurrences(of: "![", with: "Attachment [")
            let rendered = style == "code" || value.contains("<") ? nil :
                try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            blocks.append(.init(id: index, style: style, value: rendered ?? AttributedString(value)))
        }
        return blocks
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(blocks) { block in
                switch block.style {
                case "heading": Text(block.value).font(.title3.bold()).padding(.top, 6)
                case "code": Text(block.value).font(.system(.callout, design: .monospaced)).background(.quaternary)
                case "quote": Text(block.value).italic().foregroundStyle(.secondary)
                default: Text(block.value)
                }
            }
        }.textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            GitHubID.website(url.absoluteString) == nil ? .discarded : .systemAction
        })
        .task(id: source) {
            let text = source
            let work = Task.detached(priority: .userInitiated) { Self.parse(text) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { blocks = result }
        }
    }
}
