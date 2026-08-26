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
            // Opens on the register, not on Orders — see AdminShellView.
            AdminShellView()
                .environmentObject(service)
            .task { await service.restoreSession() }
            .fullScreenCover(isPresented: Binding(
                get: { service.authChecked && !service.isSignedIn },
                set: { _ in }
            )) {
                AdminLoginView().environmentObject(service)
            }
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
