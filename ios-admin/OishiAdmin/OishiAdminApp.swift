import SwiftUI

@main
struct OishiAdminApp: App {
    @StateObject private var service = SupabaseService.shared
    @StateObject private var menuService = MenuService.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        NotificationManager.shared.requestPermission()
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                OrderListView()
                    .tabItem { Label("Orders", systemImage: "list.clipboard.fill") }
                    .badge(service.pendingCount > 0 ? service.pendingCount : 0)

                CalendarView()
                    .tabItem { Label("Calendar", systemImage: "calendar") }

                GroceryListView()
                    .tabItem { Label("Grocery", systemImage: "cart.fill") }

                MenuView()
                    .tabItem { Label("Menu", systemImage: "fork.knife") }

                PaymentsView()
                    .tabItem { Label("Payments", systemImage: "qrcode") }
            }
            .environmentObject(service)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await service.fetchOrders() }
                service.startListening()
            case .background:
                service.stopListening()
            default:
                break
            }
        }
    }
}
