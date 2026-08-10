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
    @Published var groceryItems: [GroceryItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    var pendingCount: Int { orders.filter { $0.status == "pending" && $0.isTest != true }.count }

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

    func updatePaymentStatus(orderId: UUID, method: String = "cash") async throws {
        struct PayUpdate: Encodable { let payment_status: String; let payment_method: String }
        try await client
            .from("orders")
            .update(PayUpdate(payment_status: "paid", payment_method: method))
            .eq("id", value: orderId.uuidString)
            .execute()
        if let idx = orders.firstIndex(where: { $0.id == orderId }) {
            orders[idx].paymentStatus = "paid"
            orders[idx].paymentMethod = method
        }
    }

    func reversePayment(orderId: UUID) async throws {
        struct PayRevert: Encodable { let payment_status: String?; let payment_method: String? }
        try await client
            .from("orders")
            .update(PayRevert(payment_status: nil, payment_method: nil))
            .eq("id", value: orderId.uuidString)
            .execute()
        if let idx = orders.firstIndex(where: { $0.id == orderId }) {
            orders[idx].paymentStatus = nil
            orders[idx].paymentMethod = nil
        }
    }

    func updateStatus(orderId: UUID, status: String) async throws {
        try await client
            .from("orders")
            .update(["status": status])
            .eq("id", value: orderId.uuidString)
            .execute()

        if let idx = orders.firstIndex(where: { $0.id == orderId }) {
            orders[idx].status = status
            if status == "ready" {
                await notifyOrderReady(orders[idx])
            }
        }
    }

    private func notifyOrderReady(_ order: Order) async {
        guard let email = order.customerEmail, !email.isEmpty else { return }

        // Fill in your EmailJS credentials from emailjs.com dashboard
        let serviceID  = "YOUR_SERVICE_ID"   // Email Services tab
        let templateID = "YOUR_TEMPLATE_ID"  // Email Templates tab
        let publicKey  = "YOUR_PUBLIC_KEY"   // Account → General → API Keys

        struct EmailJSBody: Encodable {
            let service_id: String
            let template_id: String
            let user_id: String
            let template_params: Params
            struct Params: Encodable {
                let to_email: String
                let to_name: String
                let order_number: String
                let pickup_date: String
                let pickup_time: String
                let order_total: String
            }
        }

        let body = EmailJSBody(
            service_id: serviceID,
            template_id: templateID,
            user_id: publicKey,
            template_params: .init(
                to_email: email,
                to_name: order.customerName,
                order_number: order.orderNumber,
                pickup_date: order.pickupDate ?? "TBD",
                pickup_time: order.pickupTime ?? "",
                order_total: String(format: "$%.2f", order.total)
            )
        )

        guard let url = URL(string: "https://api.emailjs.com/api/v1.0/email/send"),
              let data = try? JSONEncoder().encode(body) else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = data

        _ = try? await URLSession.shared.data(for: request)
        // Non-critical — order status is already saved whether or not email sends
    }

    func updateOrderFlags(orderId: UUID, isTest: Bool, isVip: Bool) async throws {
        struct Flags: Encodable { let is_test: Bool; let is_vip: Bool }
        try await client
            .from("orders")
            .update(Flags(is_test: isTest, is_vip: isVip))
            .eq("id", value: orderId.uuidString)
            .execute()
        if let idx = orders.firstIndex(where: { $0.id == orderId }) {
            orders[idx].isTest = isTest
            orders[idx].isVip = isVip
        }
    }

    func startListening() {
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.fetchOrders() }
        }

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
                    case .insert(let action):
                        var customerName = "New customer"
                        var total = 0.0
                        if case .string(let n) = action.record["customer_name"] { customerName = n }
                        if case .double(let t) = action.record["total"] { total = t }
                        else if case .integer(let t) = action.record["total"] { total = Double(t) }
                        await fetchOrders()
                        NotificationManager.shared.scheduleNewOrderNotification(
                            customerName: customerName, total: total
                        )

                    case .update(let action):
                        var orderNumber = ""
                        var newStatus = ""
                        var oldStatus = ""
                        if case .string(let n) = action.record["order_number"] { orderNumber = n }
                        if case .string(let s) = action.record["status"] { newStatus = s }
                        if case .string(let s) = action.oldRecord["status"] { oldStatus = s }
                        await fetchOrders()
                        if !newStatus.isEmpty && newStatus != oldStatus {
                            NotificationManager.shared.scheduleStatusChangeNotification(
                                orderNumber: orderNumber, newStatus: newStatus
                            )
                        }

                    case .delete:
                        await fetchOrders()
                    }
                }
            } catch {
                // Periodic refresh covers this case
            }
        }
    }

    func deleteOrder(_ orderId: UUID) async throws {
        try await client
            .from("orders")
            .delete()
            .eq("id", value: orderId.uuidString)
            .execute()
        orders.removeAll { $0.id == orderId }
    }

    // MARK: - Grocery Items

    func fetchGroceryItems() async {
        do {
            let result: [GroceryItem] = try await client
                .from("grocery_items")
                .select()
                .order("is_checked")
                .order("created_at", ascending: false)
                .execute()
                .value
            groceryItems = result
        } catch {
            // silently ignore
        }
    }

    func addGroceryItem(name: String, quantity: String?) async throws {
        struct NewItem: Encodable { let name: String; let quantity: String? }
        let item: GroceryItem = try await client
            .from("grocery_items")
            .insert(NewItem(name: name, quantity: quantity))
            .select()
            .single()
            .execute()
            .value
        groceryItems.insert(item, at: 0)
    }

    func toggleGroceryItem(_ item: GroceryItem) async throws {
        try await client
            .from("grocery_items")
            .update(["is_checked": !item.is_checked])
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = groceryItems.firstIndex(where: { $0.id == item.id }) {
            groceryItems[idx].is_checked = !item.is_checked
        }
    }

    func deleteGroceryItem(_ item: GroceryItem) async throws {
        try await client
            .from("grocery_items")
            .delete()
            .eq("id", value: item.id.uuidString)
            .execute()
        groceryItems.removeAll { $0.id == item.id }
    }

    func updateGroceryItemPrice(_ item: GroceryItem, price: Double?) async throws {
        struct PriceUpdate: Encodable { let price: Double? }
        try await client
            .from("grocery_items")
            .update(PriceUpdate(price: price))
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = groceryItems.firstIndex(where: { $0.id == item.id }) {
            groceryItems[idx].price = price
        }
    }

    func clearCheckedItems() async throws {
        try await client
            .from("grocery_items")
            .delete()
            .eq("is_checked", value: true)
            .execute()
        groceryItems.removeAll { $0.is_checked }
    }

    func stopListening() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        realtimeTask?.cancel()
        realtimeTask = nil
    }
}
