import SwiftUI
import UserNotifications

/// The app cancels a render at the background/lock boundary. Allow a generic
/// system banner while the user works elsewhere in the foreground instead.
final class ImageStudioNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let preferenceKey = "notifications.imageCompletion"
    static let openGallery = Notification.Name("PermuseOpenImageGallery")
    private static let prefix = "image-ready-"
    private static let shared = ImageStudioNotifications()

    static func request(for id: UUID, enabled: Bool) -> UNNotificationRequest? {
        guard enabled else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Image ready"
        content.body = "Your image is saved in Permuse."
        content.sound = .default
        return UNNotificationRequest(identifier: prefix + id.uuidString, content: content, trigger: nil)
    }

    @MainActor static func notify(_ id: UUID) {
        guard let request = request(for: id, enabled: UserDefaults.standard.bool(forKey: preferenceKey)) else { return }
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = shared }
        center.add(request) { _ in }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let image = notification.request.identifier.hasPrefix(Self.prefix)
        completionHandler(image ? [.banner, .sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           response.notification.request.identifier.hasPrefix(Self.prefix) {
            DispatchQueue.main.async { NotificationCenter.default.post(name: ImageStudioNotifications.openGallery, object: nil) }
        }
        completionHandler()
    }
}

struct ImageStudioNoticeToggle: View {
    @AppStorage(ImageStudioNotifications.preferenceKey) private var enabled = false
    @State private var requesting = false
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Notify when saved", isOn: Binding(get: { enabled }, set: { value in
                guard value else { enabled = false; denied = false; return }
                requesting = true
                Task { @MainActor in
                    let center = UNUserNotificationCenter.current()
                    let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
                    enabled = granted
                    denied = !granted
                    requesting = false
                }
            }))
            .font(.subheadline).disabled(requesting)
            .accessibilityIdentifier("image-notifications")
            if denied {
                Text("Allow notifications for Permuse in iPhone Settings.").font(.footnote).foregroundStyle(Ink.muted)
            } else if enabled {
                Text("You can switch tabs. Keep Permuse open until the image finishes.")
                    .font(.footnote).foregroundStyle(Ink.muted)
            }
        }
    }
}
