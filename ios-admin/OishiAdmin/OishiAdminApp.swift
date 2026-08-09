import SwiftUI

@main
struct OishiAdminApp: App {
    @StateObject private var service = SupabaseService.shared

    init() {
        NotificationManager.shared.requestPermission()
    }

    var body: some Scene {
        WindowGroup {
            OrderListView()
                .environmentObject(service)
        }
    }
}
