import Foundation

enum LibraryOrder: String, CaseIterable {
    case recent = "Recently updated", oldest = "Oldest first", title = "Title"

    func precedes(_ lhs: ChatThread, _ rhs: ChatThread) -> Bool {
        let leftPinned = lhs.pinned == true, rightPinned = rhs.pinned == true
        if leftPinned != rightPinned { return leftPinned }
        if self == .title {
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        }
        if lhs.updated != rhs.updated { return self == .oldest ? lhs.updated < rhs.updated : lhs.updated > rhs.updated }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
