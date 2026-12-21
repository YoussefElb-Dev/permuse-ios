import Foundation

/// A folder is reachable only while iOS grants the user's bookmark access. No writes to that folder.
struct DriveGrant: Identifiable, Codable, Equatable {
    var id: UUID
    var label: String
    var bookmark: Data
    var project: UUID?
}
