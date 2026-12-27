import SwiftUI
import LocalAuthentication
import AppIntents
import UserNotifications

struct PrivacyControls: View {
    @AppStorage("lockLibrary") var enabled = false
    @AppStorage("privacy.hideReplyTextInNotifications") private var hideReplyTextInNotifications = true
    @AppStorage("notifications.replyCompletion") private var notifyOnCompletion = false
    @State private var message = ""
    @State private var notificationMessage = ""
    var body: some View { Form { Section("Protect the entire app") {
        Toggle("Require Face ID or device passcode",isOn:Binding(get:{enabled},set:{value in Task { let la = LAContext(); do { if try await la.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Change Permuse privacy settings") { enabled = value } } catch {message=error.localizedDescription} } }));Text(message).font(.footnote)
    }
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-PermuseBackupLab") {
        Section("Internal verification") { NavigationLink("Encrypted backup lab") { BackupPanel() } }
    }
    #endif
    Section("Notifications") {
        Toggle("Notify when a reply finishes", isOn: Binding(get: { notifyOnCompletion }, set: { value in
            guard value else { notifyOnCompletion = false; notificationMessage = ""; return }
            Task {
                do {
                    let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    await MainActor.run {
                        notifyOnCompletion = granted
                        notificationMessage = granted ? "Reply notifications are enabled." : "Notifications were not allowed. Change this in iPhone Settings."
                    }
                } catch { await MainActor.run { notifyOnCompletion = false; notificationMessage = error.localizedDescription } }
            }
        }))
        if notifyOnCompletion { Toggle("Hide reply text on Lock Screen", isOn: $hideReplyTextInNotifications) }
        if !notificationMessage.isEmpty { Text(notificationMessage).font(.footnote) }
        Text("Notifications are optional. Reply text is hidden by default. The selected provider still receives your message directly.").font(.footnote)
    }; Section("Shortcuts and Action Button") {Text("Add Prepare Permuse Draft in Shortcuts. Pass selected text or the output of Dictate Text, and optionally enter a preset name. Assign that shortcut to the Action Button in Settings. Review the draft before sending.") } }.folioForm().navigationTitle("Privacy and shortcuts") }
}
struct PrivacyGate: View {
    @EnvironmentObject var studio: Studio
    @AppStorage("lockLibrary") var enabled = false
    @Environment(\.scenePhase) var phase
    @State private var unlocked = false
    @State private var message = ""
    @State private var attempt: UUID?

    var body: some View {
        Group {
            if enabled && !unlocked {
                ScrollView {
                    VStack(spacing: 18) {
                        PermuseEmblem(width: 180)
                        Text("Permuse is locked").font(.title2.weight(.semibold)).tracking(-0.5)
                            .accessibilityAddTraits(.isHeader)
                        Button(action: unlock) {
                            Label(attempt == nil ? "Unlock" : "Unlocking…", systemImage: "lock.open")
                                .font(.headline).foregroundStyle(Ink.canvas)
                                .padding(.horizontal, 26).padding(.vertical, 10).frame(minHeight: 50)
                                .background(Ink.paper, in: Capsule())
                        }.buttonStyle(Press()).disabled(attempt != nil)
                        if !message.isEmpty {
                            Text(verbatim: message).font(.footnote).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                        }
                    }.frame(maxWidth: 430).padding(24).containerRelativeFrame(.vertical, alignment: .center)
                        .frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize).canvas()
            } else {
                RootView().id(studio.privacyEpoch)
            }
        }
        .overlay { if (enabled || studio.hasProtectedProjects) && phase != .active { Color.black.ignoresSafeArea() } }
        .onChange(of: phase) { _, next in
            if next == .background { unlocked = false; attempt = nil; message = "" }
            if next == .active && (!enabled || unlocked) { studio.takeShortcut() }
        }
        .onChange(of: enabled) { _, value in unlocked = value }
    }

    private func unlock() {
        guard attempt == nil, enabled else { return }
        let token = UUID()
        attempt = token; message = ""
        Task { @MainActor in
            defer { if attempt == token { attempt = nil } }
            do {
                let accepted = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Permuse")
                guard attempt == token, phase != .background else { return }
                unlocked = accepted
            } catch {
                if attempt == token { message = error.localizedDescription }
            }
        }
    }
}

struct PreparePermuseDraft: AppIntent {
    static var title: LocalizedStringResource = "Prepare Permuse Draft"
    static var openAppWhenRun = true
    @Parameter(title:"Text") var text: String
    @Parameter(title:"Preset name") var preset: String?
    @MainActor func perform() async throws -> some IntentResult {
        guard !text.isEmpty,text.utf8.count <= 100_000 else {throw LocalFailure("Enter up to 100 KB of text.")}
        try FileManager.default.createDirectory(at:ShortcutDraft.url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        let data = try JSONEncoder().encode(ShortcutDraft(text:text,preset:preset));try data.write(to:ShortcutDraft.url,options:[.atomic,.completeFileProtection]);NotificationCenter.default.post(name:.init("ShortcutDraftReady"),object:nil);return .result()
    }
}
struct ShortcutDraft: Codable { let text:String; let preset:String?; static var url:URL { FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("PermuseShortcut.json") } }
struct PermuseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] { AppShortcut(intent:PreparePermuseDraft(),phrases:["Prepare a draft in \(.applicationName)"],shortTitle:"Prepare draft",systemImageName:"square.and.pencil") }
}
