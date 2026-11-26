import AppKit
import UserNotifications

/// Chimes and Mac notifications. Two sounds so you can tell "needs you" from "done" without looking.
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()

    static let needsYouSound = "Glass"
    static let doneSound = "Pop"

    var onClick: ((String, String, String?) -> Void)?

    func setup() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    func ring(_ kind: Store.Alert, folder: String, detail: String, cwd: String, source: String = "Claude", sourceID: String = "claude", hostBundleId: String? = nil) {
        let sound = kind == .done ? Alerts.doneSound : Alerts.needsYouSound
        NSSound(named: NSSound.Name(sound))?.play()

        let content = UNMutableNotificationContent()
        switch kind {
        case .needsYou: content.title = "\(source) needs your approval"
        case .question: content.title = "\(source) has a question"
        case .done: content.title = "\(source) finished"
        }
        let clipped = detail.count > 100 ? String(detail.prefix(100)) + "…" : detail
        content.body = clipped.isEmpty ? folder : "\(folder): \(clipped)"
        content.userInfo = ["cwd": cwd, "source": sourceID]
        if let hostBundleId { content.userInfo["host"] = hostBundleId }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let cwd = response.notification.request.content.userInfo["cwd"] as? String {
            DispatchQueue.main.async { self.onClick?(cwd, response.notification.request.content.userInfo["source"] as? String ?? "claude", response.notification.request.content.userInfo["host"] as? String) }
        }
        completionHandler()
    }
}
