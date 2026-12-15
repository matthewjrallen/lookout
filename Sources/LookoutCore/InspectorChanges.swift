import Darwin
import Foundation
import UniformTypeIdentifiers

public struct InspectionPath: Hashable, Sendable {
    let bytes: Data
    public var text: String { String(decoding: bytes, as: UTF8.self) }
    public var name: String { text.split(separator: "/").last.map(String.init) ?? text }

    init?(_ bytes: Data) {
        let components = bytes.split(separator: 47, omittingEmptySubsequences: false)
        guard !bytes.contains(0), components.allSatisfy({
            !$0.isEmpty && $0 != Data([46]) && $0 != Data([46, 46])
        }) else { return nil }
        self.bytes = bytes
    }

    public func absolutePath(in repository: String) -> String { repository + "/" + text }

    public func fileURL(in repository: String) -> URL {
        let path = Array(repository.utf8) + [47] + Array(bytes) + [0]
        return path.withUnsafeBytes {
            URL(fileURLWithFileSystemRepresentation: $0.baseAddress!.assumingMemoryBound(to: CChar.self),
                isDirectory: false, relativeTo: nil)
        }
    }
}

public struct InspectedFile: Identifiable, Equatable, Sendable {
    public enum Section: String, CaseIterable, Identifiable, Sendable {
        case staged = "Staged", unstaged = "Unstaged", untracked = "Untracked", conflicted = "Conflicts"
        public var id: Self { self }
    }

    public struct ID: Hashable, Sendable {
        public let section: Section
        public let path: InspectionPath
    }

    public let path: InspectionPath
    public let original: InspectionPath?
    public let section: Section
    public let code: String
    public let submodule: Bool
    public var symbolicLink = false

    public var id: ID { ID(section: section, path: path) }

    public var change: String {
        if section == .conflicted { return "Conflicted" }
        switch code.first {
        case "A": return "Added"
        case "D": return "Deleted"
        case "R": return "Renamed"
        case "C": return "Copied"
        case "T": return "Type changed"
        case "?": return "Untracked"
        default: return "Modified"
        }
    }

    public var symbol: String {
        if submodule { return "shippingbox" }
        if symbolicLink { return "link" }
        let ext = (path.name as NSString).pathExtension
        guard let type = UTType(filenameExtension: ext) else { return "doc" }
        if type.conforms(to: .sourceCode) { return "doc.text" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .archive) { return "archivebox" }
        if type.conforms(to: .audiovisualContent) { return "play.rectangle" }
        if type.conforms(to: .folder) { return "folder" }
        return "doc"
    }
}

enum InspectorStatus {
    static func files(_ data: Data) -> [InspectedFile] {
        var files: [InspectedFile] = []
        var records = data.split(separator: 0).makeIterator()
        while let record = records.next() {
            let kind = record.first
            if kind == 63 { // ?
                if let path = InspectionPath(record.dropFirst(2)) {
                    files.append(InspectedFile(path: path, original: nil, section: .untracked, code: "?", submodule: false))
                }
                continue
            }
            let fields: Int
            let original: InspectionPath?
            switch kind {
            case 49: fields = 8; original = nil // 1
            case 50: fields = 9; original = records.next().flatMap(InspectionPath.init) // 2
            case 117: fields = 10; original = nil // u
            default: continue
            }
            let parts = record.split(separator: 32, maxSplits: fields, omittingEmptySubsequences: false)
            guard parts.count == fields + 1, let path = InspectionPath(parts[fields]), parts[1].count == 2 else { continue }
            let submodule = parts[2].first == 83 // S
            let flags = Array(parts[1])
            if kind == 117 {
                files.append(InspectedFile(path: path, original: nil, section: .conflicted,
                                           code: String(decoding: flags, as: UTF8.self), submodule: submodule))
            } else {
                for (flag, section) in zip(flags, [InspectedFile.Section.staged, .unstaged]) where flag != 46 {
                    let source = [82, 67].contains(flag) ? original : nil
                    let modes = section == .staged ? parts[3...4] : parts[4...5]
                    let symlink = modes.contains { $0.elementsEqual("120000".utf8) }
                    files.append(InspectedFile(path: path, original: source, section: section,
                                               code: String(decoding: [flag], as: UTF8.self), submodule: submodule,
                                               symbolicLink: symlink))
                }
            }
        }
        return files
    }
}

public struct DiffOptions: Equatable, Codable, Sendable {
    public var fontSize = 12
    public var wraps = false
    public var context = 3
    public var ignoresWhitespace = false
    public init() {}
}

public struct InspectionDiff: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case metadata, hunk, context, addition, deletion }
        public let text: String
        public let kind: Kind
        public let old: Int?
        public let new: Int?
    }

    public let lines: [Line]
    public let text: String
    public let isTruncated: Bool
    public let containsBinary: Bool
    public let isPreview: Bool

    static let lineLimit = 8_000

    public init(_ data: Data, truncated: Bool = false, preview: Bool = false, binaryPreview: Bool = false) {
        if data.contains(0) {
            lines = []
            text = ""
            isTruncated = truncated
            containsBinary = true
            isPreview = preview
            return
        }
        var entries: [Line] = []
        var shown: [Substring] = []
        var old: Int?
        var new: Int?
        var binary = binaryPreview
        var wasTruncated = truncated
        let text = String(decoding: data, as: UTF8.self)
        let rows = text.utf8.split(separator: 10, omittingEmptySubsequences: false)
        for (index, row) in rows.enumerated() {
            if index == rows.count - 1 && row.isEmpty { break }
            if entries.count == Self.lineLimit || row.count > 16_384 || (truncated && index == rows.count - 1) {
                wasTruncated = true
                break
            }
            let value = String(decoding: row, as: UTF8.self)
            let kind: Line.Kind
            var previous: Int?
            var next: Int?
            if value.hasPrefix("@@ "), let hunk = Self.hunk(value) {
                (old, new) = hunk
                kind = .hunk
            } else if let before = old, let after = new, row.first == 32 {
                (previous, next) = (before, after)
                (old, new) = (before + 1, after + 1)
                kind = .context
            } else if let after = new, row.first == 43 {
                next = after
                new = after + 1
                kind = .addition
            } else if let before = old, row.first == 45 {
                previous = before
                old = before + 1
                kind = .deletion
            } else {
                if value.hasPrefix("diff ") { (old, new) = (nil, nil) }
                if value.hasPrefix("Binary files ") || value.hasPrefix("GIT binary patch") { binary = true }
                kind = .metadata
            }
            entries.append(Line(text: value, kind: kind, old: previous, new: next))
            shown.append(value[...])
        }
        lines = entries
        self.text = shown.joined(separator: "\n") + (shown.isEmpty || (!wasTruncated && data.last != 10) ? "" : "\n")
        isTruncated = wasTruncated
        containsBinary = binary
        isPreview = preview
    }

    private static func hunk(_ value: String) -> (Int, Int)? {
        let parts = value.split(separator: " ", maxSplits: 4)
        guard parts.count >= 4, parts[1].hasPrefix("-"), parts[2].hasPrefix("+"),
              let old = Int(parts[1].dropFirst().prefix { $0 != "," }),
              let new = Int(parts[2].dropFirst().prefix { $0 != "," }),
              (0..<Int.max - lineLimit).contains(old), (0..<Int.max - lineLimit).contains(new) else { return nil }
        return (old, new)
    }
}
