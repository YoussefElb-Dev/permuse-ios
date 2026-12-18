import Foundation

enum ImageStudioTree {
    struct Row: Identifiable {
        let item: ImageStudioItem
        let depth: Int
        let path: String
        var id: UUID { item.id }
    }

    /// Order siblings as in the gallery. Deleted parents make their children
    /// roots. A malformed cycle must neither hide items nor recurse forever.
    static func rows(_ items: [ImageStudioItem]) -> [Row] {
        let ids = Set(items.map(\.id))
        let children = Dictionary(grouping: items, by: \.parentID)
        var result: [Row] = [], visited: Set<UUID> = []
        func visit(_ item: ImageStudioItem, depth: Int, path: String) {
            guard visited.insert(item.id).inserted else { return }
            result.append(Row(item: item, depth: depth, path: path))
            for (i, child) in (children[item.id] ?? []).enumerated() {
                visit(child, depth: depth + 1, path: "\(path).\(i + 1)")
            }
        }
        let roots = items.filter { item in item.parentID.map { !ids.contains($0) } ?? true }
        var branch = 0
        for item in roots + items where !visited.contains(item.id) {
            branch += 1
            visit(item, depth: 0, path: String(branch))
        }
        return result
    }
}
