import Foundation

enum DocumentComparison {
    enum Kind: Sendable { case unchanged, removed, added }
    struct Row: Sendable {
        let kind: Kind
        let text: String
    }

    static func compare(_ original: [String], _ revised: [String]) throws -> [Row] {
        func lines(_ pages: [String]) -> [String] {
            pages.flatMap { $0.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) }
        }
        let old = lines(original), new = lines(revised)
        try Task.checkCancellation()
        // Trim common ends before the potentially quadratic edit script.
        var prefix = 0, suffix = 0
        let shared = min(old.count, new.count)
        while prefix < shared && old[prefix] == new[prefix] { prefix += 1 }
        while suffix < shared - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let before = Array(old[prefix..<(old.count - suffix)])
        let after = Array(new[prefix..<(new.count - suffix)])
        guard before.count * after.count <= 4_000_000 else {
            throw LocalFailure("Too many changed lines to compare at once. Import smaller excerpts.")
        }
        let changes = after.difference(from: before)
        var removed = Set<Int>(), added = Set<Int>()
        for change in changes {
            switch change {
            case .insert(let offset, _, _): added.insert(offset)
            case .remove(let offset, _, _): removed.insert(offset)
            }
        }
        var rows = old.prefix(prefix).map { Row(kind: .unchanged, text: $0) }
        var i = 0, j = 0
        while i < before.count || j < after.count {
            try Task.checkCancellation()
            if removed.contains(i) {
                rows.append(Row(kind: .removed, text: before[i])); i += 1
            } else if added.contains(j) {
                rows.append(Row(kind: .added, text: after[j])); j += 1
            } else {
                rows.append(Row(kind: .unchanged, text: before[i])); i += 1; j += 1
            }
        }
        rows += old.suffix(suffix).map { Row(kind: .unchanged, text: $0) }
        return rows
    }
}
