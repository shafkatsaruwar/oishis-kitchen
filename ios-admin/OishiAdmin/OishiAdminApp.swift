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
            .task {
                #if DEBUG
                if SaleTestHarness.enabled { SaleTestHarness.install(on: service); return }
                #endif
                await service.restoreSession()
            }
            #if DEBUG
            .overlay(alignment: .bottomLeading) { if SaleTestHarness.enabled { SaleTestPanel() } }
            #endif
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

#if DEBUG
import Supabase
// ───────────────────────────────────────────────────────────────────────────────
// SIMULATOR TEST HARNESS — not committed, never in a Release archive (DEBUG only).
// Stands in for Supabase so the register can be driven without a login and without
// writing test sales into the real database.
// ───────────────────────────────────────────────────────────────────────────────
enum SaleTestHarness {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "SkipLogin") }
    @MainActor static func install(on service: SupabaseService) {
        service.transport = FakeServer.shared
        service.isSignedIn = true
        service.authChecked = true
    }
}

final class FakeServer: ObservableObject, SaleTransport {
    static let shared = FakeServer()
    enum Mode: String, CaseIterable { case ok, offline, reject, slow, auth, drop }
    @Published var mode: Mode = .ok
    /// Order numbers "in the database". Appended even when already present, like a
    /// table with no unique constraint, so a double-send shows up as a duplicate.
    @Published private(set) var rows: [String] = []
    @Published private(set) var inserts = 0

    func insert(_ sale: SupabaseService.QueuedSale) async throws {
        let mode = await MainActor.run { () -> Mode in inserts += 1; return self.mode }
        switch mode {
        case .ok: await store(sale)
        case .offline: throw URLError(.notConnectedToInternet)
        case .reject: throw PostgrestError(code: "23502", message: "null value in column \"total\" of relation \"orders\" violates not-null constraint")
        case .slow: try await Task.sleep(nanoseconds: 12_000_000_000); await store(sale)
        case .auth: throw PostgrestError(code: "42501", message: "new row violates row-level security policy for table \"orders\"")
        case .drop: await store(sale); throw URLError(.networkConnectionLost)   // landed, reply lost
        }
    }

    func exists(orderNumber: String) async throws -> Bool {
        let (mode, has) = await MainActor.run { (self.mode, self.rows.contains(orderNumber)) }
        if mode == .offline { throw URLError(.notConnectedToInternet) }
        return has
    }

    @MainActor private func store(_ sale: SupabaseService.QueuedSale) { rows.append(sale.order_number) }
}

struct SaleTestPanel: View {
    @ObservedObject private var server = FakeServer.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("FAKE SERVER  db rows \(server.rows.count)  dupes \(server.rows.count - Set(server.rows).count)  insert calls \(server.inserts)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
            HStack(spacing: 4) {
                ForEach(FakeServer.Mode.allCases, id: \.self) { m in
                    Button(m.rawValue) { server.mode = m }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(Capsule().fill(server.mode == m ? Color.yellow : Color.gray.opacity(0.4)))
                        .foregroundColor(.black)
                }
            }
        }
        .padding(6).background(Color.black.opacity(0.8)).foregroundColor(.white)
        .cornerRadius(8).padding(6)
    }
}
#endif
