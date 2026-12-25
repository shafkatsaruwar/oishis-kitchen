import Foundation
import UserNotifications

class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private override init() {}

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // Show banners even when the app is in the foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    func scheduleNewOrderNotification(customerName: String, total: Double) {
        send(
            title: "🛍️ New Order!",
            body: "\(customerName) placed an order for $\(String(format: "%.2f", total))"
        )
    }

    func scheduleStatusChangeNotification(orderNumber: String, newStatus: String) {
        let emoji: String
        switch newStatus {
        case "confirmed":  emoji = "✅"
        case "preparing":  emoji = "👨‍🍳"
        case "ready":      emoji = "🍛"
        case "completed":  emoji = "✔️"
        case "cancelled":  emoji = "❌"
        default:           emoji = "📦"
        }
        send(
            title: "\(emoji) Order \(newStatus.capitalized)",
            body: "Order #\(orderNumber) is now \(newStatus)"
        )
    }

    private func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
