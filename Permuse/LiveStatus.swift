import ActivityKit
import SwiftUI

/// One generic activity per app. No request content, thread IDs or provider metadata.
@MainActor final class LiveStatus {
    static let shared = LiveStatus()
    typealias Kind = PermuseActivity.Kind
    private typealias StatusActivity = Activity<PermuseActivity>
    private var activity: StatusActivity?
    private var reconciled = false
    private var voice = false
    private var image = false
    private var updateTask: Task<Void, Never>?

    static func kind(working: Bool, voice: Bool, image: Bool, blocked: Bool) -> Kind? {
        guard !blocked else { return nil }
        if voice { return .voice }
        if working { return .reply }
        return image ? .image : nil
    }

    func set(_ source: Kind, active: Bool, in studio: Studio) {
        guard !studio.ephemeral else { return }
        switch source {
        case .voice: voice = active
        case .image: image = active
        case .reply: break // The app observes Studio.working directly.
        }
        sync(studio)
    }

    func sync(_ studio: Studio) {
        if !reconciled {
            reconciled = true
            for old in StatusActivity.activities { finish(old) }
        }
        let defaults = UserDefaults.standard
        let protectedProjects = studio.projectPrivacy.protectedProjects
        func allowed(_ id: UUID?) -> Bool {
            guard let id else { return true }
            guard let thread = studio.library.threads.first(where: { $0.id == id }) else { return false }
            return !protectedProjects.contains(where: { $0 == thread.project })
        }
        let blocked = studio.locked || studio.ephemeral || studio.recoveryNeeded || defaults.bool(forKey: "lockLibrary")
            || defaults.object(forKey: "liveStatus.enabled") as? Bool == false
            || !allowed(studio.library.lastThread) || !allowed(studio.working)
            || !ActivityAuthorizationInfo().areActivitiesEnabled
        let desired = Self.kind(working: studio.working != nil, voice: voice && studio.assistantSheet == .voice,
                                image: image, blocked: blocked)
        guard let desired else {
            updateTask?.cancel()
            if let activity { finish(activity); self.activity = nil }
            return
        }
        let content = ActivityContent(state: PermuseActivity.ContentState(kind: desired),
                                      staleDate: Date().addingTimeInterval(15 * 60))
        if let activity {
            guard activity.activityState == .active || activity.activityState == .stale else { return }
            updateTask?.cancel()
            updateTask = Task {
                guard !Task.isCancelled else { return }
                await activity.update(content)
            }
        } else if UIApplication.shared.applicationState == .active {
            activity = try? StatusActivity.request(attributes: PermuseActivity(), content: content, pushType: nil)
        }
    }

    private func finish(_ item: StatusActivity) {
        Task { await item.end(nil, dismissalPolicy: .immediate) }
    }
}

/// Installed above the privacy gate, so disabling or locking also ends existing activities.
struct LiveStatusObserver: ViewModifier {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @AppStorage("lockLibrary") private var locked = false
    @AppStorage("liveStatus.enabled") private var enabled = true

    private struct Snapshot: Equatable {
        let working, selected: UUID?
        let privacy: ProjectPrivacy
        let locked, enabled, active: Bool
        let sheet: AssistantDestination?
    }

    func body(content: Content) -> some View {
        let state = Snapshot(working: studio.working, selected: studio.library.lastThread,
                             privacy: studio.projectPrivacy, locked: locked || studio.locked || studio.recoveryNeeded,
                             enabled: enabled, active: phase == .active, sheet: studio.assistantSheet)
        content.onChange(of: state, initial: true) { _, _ in LiveStatus.shared.sync(studio) }
    }
}

extension View {
    func liveStatus(_ source: PermuseActivity.Kind, active: Bool, in studio: Studio) -> some View {
        onChange(of: active, initial: true) { _, running in
            LiveStatus.shared.set(source, active: running, in: studio)
        }.onDisappear { LiveStatus.shared.set(source, active: false, in: studio) }
    }
}
