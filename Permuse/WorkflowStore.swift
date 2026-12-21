import Foundation

struct WorkflowStore {
    let folder: URL
    var file: URL { folder.appendingPathComponent("Workflows-v1.json") }

    func load() throws -> [AIWorkflow] {
        do {
            let data = try AssistantSkillsFiles.read(file, limit: 256 * 1024)
            let plans = try JSONDecoder().decode([AIWorkflow].self, from: data)
            try validate(plans)
            return plans
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        } catch {
            throw LocalFailure("Couldn’t open saved workflows. Your file hasn’t been replaced.")
        }
    }

    func save(_ plan: AIWorkflow) throws {
        var plans = try load()
        plans.removeAll { $0.id == plan.id }
        plans.insert(plan, at: 0)
        try write(plans)
    }

    func delete(_ id: UUID) throws {
        try write(load().filter { $0.id != id })
    }

    private func validate(_ plans: [AIWorkflow]) throws {
        guard plans.count <= 50, Set(plans.map(\.id)).count == plans.count else {
            throw LocalFailure("Remove a saved workflow before adding another.")
        }
        for plan in plans {
            try plan.validate()
            guard !plan.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, plan.name.utf8.count <= 128 else {
                throw LocalFailure("Give the workflow a name of up to 128 bytes.")
            }
        }
    }

    private func write(_ plans: [AIWorkflow]) throws {
        try validate(plans)
        let data = try JSONEncoder().encode(plans)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var directory = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }
}
