import Combine
import Foundation

extension AssistantSkillsScope {
    @MainActor init(studio: Studio) {
        let thread = studio.thread
        self.init(threadID: thread?.id, projectID: thread?.project, isTemporary: studio.ephemeral,
                  isLocked: studio.locked || (studio.library.lastThread != nil && thread == nil) || !studio.canAccess(thread?.project))
    }
}

@MainActor final class AssistantSkillsStore: ObservableObject {
    @Published private var state = AssistantSkillsState()
    @Published private var draftSkill: AssistantSkillSelection?
    @Published private(set) var loadError: String?
    let folder: URL
    private var file: URL { folder.appendingPathComponent("AssistantSkills-v1.json") }

    init(folder: URL = ShelfDisk.standard().folder.appendingPathComponent("AssistantSkills", isDirectory: true)) {
        self.folder = folder
        reload()
    }

    func reload() {
        do {
            let data = try AssistantSkillsFiles.read(file, limit: 4 * 1024 * 1024)
            let loaded = try JSONDecoder().decode(AssistantSkillsState.self, from: data)
            try loaded.validate()
            state = loaded
            loadError = nil
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            state = AssistantSkillsState()
            loadError = nil
        } catch {
            state = AssistantSkillsState()
            draftSkill = nil
            loadError = "Couldn’t read the skills library. Unlock your iPhone and try again. Your saved file has not been replaced."
        }
    }

    func turnInstructions(threadID: UUID?, projectID: UUID?, isTemporary: Bool, isLocked: Bool) -> String {
        guard loadError == nil else { return "" }
        let scope = AssistantSkillsScope(threadID: threadID, projectID: projectID, isTemporary: isTemporary, isLocked: isLocked)
        return state.turnInstructions(in: scope, draft: draftSkill)
    }

    func turnInstructions(for studio: Studio) -> String {
        let scope = AssistantSkillsScope(studio: studio)
        return turnInstructions(threadID: scope.threadID, projectID: scope.projectID, isTemporary: scope.isTemporary, isLocked: scope.isLocked)
    }

    func skills(in scope: AssistantSkillsScope) -> [AssistantSkill] { readable(scope) ? state.skills : [] }
    func selectedSkill(in scope: AssistantSkillsScope) -> AssistantSkill? {
        readable(scope) ? state.selectedSkill(in: scope, draft: draftSkill) : nil
    }
    func memories(in scope: AssistantSkillsScope) -> [AssistantMemory] {
        readable(scope) ? state.memories.filter { scope.includes($0) } : []
    }
    func usesMemory(in scope: AssistantSkillsScope) -> Bool { readable(scope) && state.memoryEnabled }

    func saveSkill(_ item: AssistantSkill, in scope: AssistantSkillsScope) throws {
        try update(in: scope) { copy in
            guard UUID(uuidString: item.id) != nil else { throw AssistantSkillsError("Make a copy to customize a built-in skill.") }
            let skill = try item.normalized()
            if let i = copy.customSkills.firstIndex(where: { $0.id == skill.id }) { copy.customSkills[i] = skill }
            else { copy.customSkills.append(skill) }
        }
    }

    func deleteSkill(_ id: String, in scope: AssistantSkillsScope) throws {
        try update(in: scope) { copy in
            guard let i = copy.customSkills.firstIndex(where: { $0.id == id }) else { throw AssistantSkillsError("Only custom skills can be deleted.") }
            copy.customSkills.remove(at: i)
            copy.selections = copy.selections.filter { $0.value.skillID != id }
        }
        if draftSkill?.skillID == id { discardDraftSkill() }
    }

    func selectSkill(_ id: String?, in scope: AssistantSkillsScope) throws {
        try requireAccess(scope)
        if let id, !state.skills.contains(where: { $0.id == id }) { throw AssistantSkillsError("This skill no longer exists.") }
        let selection = id.map { AssistantSkillSelection(skillID: $0, projectID: scope.projectID) }
        if let thread = scope.threadID {
            try update(in: scope) { $0.selections[thread] = selection }
        } else {
            draftSkill = selection // Unsaved drafts and their selections are never persisted.
        }
    }

    func discardDraftSkill() { draftSkill = nil }

    func bindDraftSkill(to threadID: UUID, projectID: UUID?, isTemporary: Bool, isLocked: Bool) throws {
        let scope = AssistantSkillsScope(threadID: threadID, projectID: projectID, isTemporary: isTemporary, isLocked: isLocked)
        guard scope.available, let selection = draftSkill else { return }
        defer { discardDraftSkill() } // A failed write must not attach it to a later, unrelated draft.
        guard selection.projectID == projectID else { return }
        try update(in: scope) { $0.selections[threadID] = selection }
    }

    func setMemoryEnabled(_ enabled: Bool, in scope: AssistantSkillsScope) throws {
        try update(in: scope) { $0.memoryEnabled = enabled }
    }

    func saveMemory(_ item: AssistantMemory, in scope: AssistantSkillsScope) throws {
        try update(in: scope) { copy in
            guard scope.includes(item) else { throw AssistantSkillsError("Open this memory’s project to change it.") }
            if let old = copy.memories.first(where: { $0.id == item.id }) {
                guard old.projectID == item.projectID else { throw AssistantSkillsError("A saved memory’s scope cannot change.") }
            } else if !copy.memoryEnabled { throw AssistantSkillsError("Turn on memory before adding a note.") }
            let memory = try item.normalized()
            copy.memories.removeAll { $0.id == memory.id }
            copy.memories.insert(memory, at: 0)
        }
    }

    func deleteMemory(_ id: UUID, in scope: AssistantSkillsScope) throws {
        try update(in: scope) { copy in
            guard let i = copy.memories.firstIndex(where: { $0.id == id && scope.includes($0) }) else {
                throw AssistantSkillsError("This memory is unavailable here.")
            }
            copy.memories.remove(at: i)
        }
    }

    private func readable(_ scope: AssistantSkillsScope) -> Bool { scope.available && loadError == nil }
    private func requireAccess(_ scope: AssistantSkillsScope) throws {
        guard scope.available else { throw AssistantSkillsError("Open an unlocked, regular chat to use skills and memory.") }
        if let loadError { throw AssistantSkillsError(loadError) }
    }

    private func update(in scope: AssistantSkillsScope, _ edit: (inout AssistantSkillsState) throws -> Void) throws {
        try requireAccess(scope)
        var next = state
        try edit(&next)
        try next.validate()
        let data = try JSONEncoder().encode(next)
        guard data.count <= 4 * 1024 * 1024 else { throw AssistantSkillsError("The skills library is full.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var dir = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        state = next
    }
}

enum AssistantSkillsFiles {
    static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw AssistantSkillsError("Choose a local file.") }
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (info[.type] as? FileAttributeType) == .typeRegular, let size = info[.size] as? NSNumber, size.uint64Value <= UInt64(limit) else {
            throw AssistantSkillsError("This file is too large or is not a regular file.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !part.isEmpty {
            data.append(part)
            guard data.count <= limit else { throw AssistantSkillsError("This file exceeds the size limit.") }
        }
        return data
    }

    static func importSkill(_ url: URL) throws -> AssistantSkill {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinatorError: NSError?, result: Result<AssistantSkill, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readable in
            result = Result { try AssistantSkillsMarkdown.parse(read(readable, limit: AssistantSkillsMarkdown.maxBytes), filename: url.lastPathComponent) }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
