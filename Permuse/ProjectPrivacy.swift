import Foundation

/// Local-only access policy for individual project workspaces. Authentication
/// grants exist only in memory and are discarded when the app backgrounds.
struct ProjectPrivacy: Codable, Equatable {
    static let storageKey = "Permuse.protectedProjects.v1"

    var protectedProjects: Set<UUID> = []

    init(protectedProjects: Set<UUID> = []) {
        self.protectedProjects = protectedProjects
    }

    func requiresAuthentication(for project: UUID?, unlockedProjects: Set<UUID>) -> Bool {
        guard let project, protectedProjects.contains(project) else { return false }
        return !unlockedProjects.contains(project)
    }

    func allows(_ project: UUID?, unlockedProjects: Set<UUID>) -> Bool {
        !requiresAuthentication(for: project, unlockedProjects: unlockedProjects)
    }

    func visibleThreads(_ threads: [ChatThread], unlockedProjects: Set<UUID>) -> [ChatThread] {
        threads.filter { allows($0.project, unlockedProjects: unlockedProjects) }
    }

    func visibleWorkbench(_ workbench: Workbench, threads: [ChatThread], unlockedProjects: Set<UUID>) -> Workbench {
        let visible = visibleThreads(threads, unlockedProjects: unlockedProjects)
        let visibleThreadIDs = Set(visible.map(\.id))
        return Workbench(
            desks: workbench.desks.filter { allows($0.id, unlockedProjects: unlockedProjects) },
            files: workbench.files.filter { allows($0.project, unlockedProjects: unlockedProjects) },
            clips: workbench.clips.filter { visibleThreadIDs.contains($0.thread) },
            forms: workbench.forms, events: workbench.events, rates: workbench.rates, budget: workbench.budget
        )
    }

    static func load(from defaults: UserDefaults = .standard) -> ProjectPrivacy {
        guard let data = defaults.data(forKey: storageKey),
              let privacy = try? JSONDecoder().decode(ProjectPrivacy.self, from: data) else { return ProjectPrivacy() }
        return privacy
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
