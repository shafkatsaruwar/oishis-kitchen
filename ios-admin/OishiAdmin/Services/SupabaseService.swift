import Foundation
import Supabase

@MainActor
class SupabaseService: ObservableObject {
    static let shared = SupabaseService()

    private let client = SupabaseClient(
        supabaseURL: URL(string: "https://alzrmaspikviqevjrwjh.supabase.co")!,
        supabaseKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImFsenJtYXNwaWt2aXFldmpyd2poIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIzMzYwMTUsImV4cCI6MjA5NzkxMjAxNX0.gLf_VVGZaRU_EFJictlDGxy4GSM6hvGoZirnc-GMWpo"
    )

    @Published var orders: [Order] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var realtimeTask: Task<Void, Never>?
    private var refreshTimer: Timer?

    private init() {}

    func fetchOrders() async {
        isLoading = true
        errorMessage = nil
        do {
            let result: [Order] = try await client
                .from("orders")
                .select()
                .order("created_at", ascending: false)
                .execute()
                .value
            orders = result
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func updateStatus(orderId: UUID, status: String) async throws {
        try await client
            .from("orders")
            .update(["status": status])
            .eq("id", value: orderId.uuidString)
            .execute()

        if let idx = orders.firstIndex(where: { $0.id == orderId }) {
            orders[idx].status = status
        }
    }

    func startListening() {
        // Periodic refresh every 30 seconds as reliable fallback
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.fetchOrders() }
        }

        // Realtime subscription for instant updates
        realtimeTask?.cancel()
        realtimeTask = Task {
            do {
                let channel = client.channel("orders-admin")
                let changes = await channel.postgresChange(
                    AnyAction.self,
                    schema: "public",
                    table: "orders"
                )
                await channel.subscribe()

                for await change in changes {
                    guard !Task.isCancelled else { break }
                    switch change {
                    case .insert:
                        await fetchOrders()
                        NotificationManager.shared.scheduleNewOrderNotification()
                    case .update:
                        await fetchOrders()
                    default:
                        break
                    }
                }
            } catch {
                // Realtime unavailable — periodic refresh covers us
            }
        }
    }

    func stopListening() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        realtimeTask?.cancel()
        realtimeTask = nil
    }
}
