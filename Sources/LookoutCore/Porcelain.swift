import Foundation

public enum Porcelain {
    public static func parse(_ data: Data) -> WorkingTree {
        var result = WorkingTree()
        var records = data.split(separator: 0).makeIterator()
        while let record = records.next() {
            guard let first = record.first else { continue }
            switch first {
            case 35: // #
                let header = String(decoding: record, as: UTF8.self)
                if header.hasPrefix("# stash ") {
                    result.stashCount = Int(header.dropFirst(8))
                } else if header.hasPrefix("# branch.head ") {
                    let branch = String(header.dropFirst(14))
                    result.branch = branch == "(detached)" ? nil : branch
                } else if header.hasPrefix("# branch.oid ") {
                    let oid = String(header.dropFirst(13))
                    result.head = oid == "(initial)" ? nil : oid
                } else if header.hasPrefix("# branch.upstream ") {
                    result.upstream = String(header.dropFirst(18))
                }
            case 49, 50, 117: // 1, 2 (rename/copy), u (unmerged)
                let flags = record.dropFirst(2).prefix(2)
                guard flags.count == 2 else { continue }
                result.changed += 1
                if flags.first != 46 { result.staged += 1 }
                if flags.last != 46 { result.unstaged += 1 }
                if first == 117 { result.conflicts += 1 }
                if first == 50 { _ = records.next() }
            case 63: // ?
                result.untracked += 1
                result.changed += 1
            default:
                break
            }
        }
        return result
    }
}
