import Foundation
import UserNotifications

/// Thin wrapper around UNUserNotificationCenter.
///
/// The center can only be used from a bundled app; when the binary is started
/// directly (swift run, tests, --probe) every call degrades to a no-op instead
/// of trapping.
@MainActor
final class UserNotifier {
    static let shared = UserNotifier()

    private init() {}

    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        return UNUserNotificationCenter.current()
    }

    func requestAuthorization(completion: @escaping (Bool, String?) -> Void) {
        guard let center else {
            completion(false, "通知需要以 Pulse.app 形式运行。")
            return
        }

        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            DispatchQueue.main.async {
                completion(granted, error?.localizedDescription)
            }
        }
    }

    func notify(title: String, body: String, identifier: String) {
        guard let center else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        center.add(request)
    }
}
