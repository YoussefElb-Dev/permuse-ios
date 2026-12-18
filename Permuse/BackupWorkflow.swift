import Foundation

struct BackupReview {
    let scope: BackupScope
    fileprivate let project: UUID?, state: BackupState
}
struct RestoreReview {
    let scope: BackupScope
    fileprivate let project: UUID?, state: BackupState, plan: BackupRestore
    var conflictingThreads: Int {
        let visible = state.permissions.visibleThreads(plan.original.threads, unlockedProjects: state.unlocked)
        let ids = Set(visible.map(\.id)); return scope.threads.filter { ids.contains($0.id) }.count
    }
}
fileprivate struct BackupState: Equatable {
    let epoch: Int, library: Library, permissions: ProjectPrivacy, unlocked: Set<UUID>
    let draft: String, photos: [Data], upload: UploadContent?
}

extension Studio {
    private func backupState() throws -> BackupState {
        guard !locked, !ephemeral, !recoveryNeeded, working == nil, !preparingBrief, scanning.isEmpty else { throw BackupFailure.unavailable }
        return BackupState(epoch: privacyEpoch, library: library, permissions: projectPrivacy, unlocked: unlockedProjects,
                           draft: draft, photos: draftPhotos, upload: uploadDraft)
    }

    func reviewBackup(project: UUID?) throws -> BackupReview {
        let state = try backupState()
        // Only the last saved version is portable. Do not silently flush a draft as a preview side effect.
        guard try disk.read() == library, canAccess(project) else { throw BackupFailure.staleReview }
        return BackupReview(scope: try .capture(library, project: project, privacy: projectPrivacy, unlocked: unlockedProjects, disk: disk),
                            project: project, state: state)
    }
    func authorizeBackup(_ review: BackupReview, project: UUID?, protected: Bool) throws {
        guard review.project == project, (review.scope.project?.protected ?? false) == protected,
              try backupState() == review.state, canAccess(project), try disk.read() == library else {
            throw BackupFailure.staleReview
        }
    }
    func sealBackup(_ review: BackupReview, passphrase: String) throws -> Data {
        try authorizeBackup(review, project: review.project, protected: review.scope.project?.protected ?? false)
        return try BackupEnvelope.seal(JSONEncoder().encode(review.scope), passphrase: passphrase)
    }
    func reviewRestore(_ file: Data, passphrase: String, destination: UUID?) throws -> RestoreReview {
        try reviewRestore(BackupScope.open(file, passphrase: passphrase), destination: destination)
    }
    func reviewRestore(_ scope: BackupScope, destination: UUID?) throws -> RestoreReview {
        let state = try backupState()
        return RestoreReview(scope: scope, project: destination, state: state,
                             plan: try scope.plan(into: library, project: destination, privacy: projectPrivacy, unlocked: unlockedProjects))
    }
    func restoreCopies(_ review: RestoreReview, active: () -> Bool) throws {
        try review.plan.commit(to: disk) {
            guard active(), try backupState() == review.state, canAccess(review.project) else { throw BackupFailure.staleReview }
        }
        publishRestoredLibrary(review.plan.candidate)
    }
}
