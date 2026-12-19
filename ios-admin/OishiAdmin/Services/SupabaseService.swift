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
    @Published var todos: [TodoItem] = []
    /// Sales rung while the insert could not reach Supabase. Kept on disk so a
    /// crash, a force-quit or a flat battery does not take the day's takings.
    @Published private(set) var pendingSales: [QueuedSale] = []
    /// Sales the server refused. Each stays on screen, and on disk, until the
    /// vendor says it has been written down — it is the only record of money
    /// taken that never reached the database.
    @Published private(set) var failedSales: [FailedSale] = []
    /// What each recent sale is doing, by order number. The register reads this
    /// for the small saving / saved / not-saved line under the change.
    @Published private(set) var saleStates: [String: SaleState] = [:]
    /// Set when the server refused our login while sales were waiting. They stay
    /// on the device; the register offers a way to sign in again.
    @Published private(set) var sessionNeedsSignIn = false
    /// How sales reach the server. A property only so a test can stand in for it.
    var transport: SaleTransport
    /// Set by hand at the stall. Skips the network for sales entirely rather
    /// than waiting for each one to fail — on a weak tower a failing insert can
    /// hang for the best part of a minute, per customer.
    @Published var offlineMode = UserDefaults.standard.bool(forKey: "posOfflineMode") {
        didSet { UserDefaults.standard.set(offlineMode, forKey: "posOfflineMode") }
    }
    /// Practice sales. While on, every sale rung is saved with is_test = true, so
    /// it stays out of Walk-ins, payments and the day's takings, and "Remove test
    /// data" clears it. Deliberately not remembered: a relaunch is always a real
    /// register, because a till left in test mode drops real takings out of the
    /// totals. Only reachable in Debug and TestFlight builds (see devButtons).
    @Published var testMode = false
    /// True when the tasks table is missing — an empty list and an absent table
    /// look identical otherwise, and only one of them is fixed by running SQL.
    @Published var todosUnavailable = false
    @Published var reviews: [Review] = []
    @Published var ingredients: [Ingredient] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    var pendingCount: Int { orders.filter { $0.status == "pending" && $0.isTest != true }.count }

    private var realtimeTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    private var fetchesInFlight = 0
    /// Sales being sent right now, so a retry never races the first attempt.
    private var sending: Set<String> = []
    /// Sales rung this session that have not been sent yet. Anything else going out
    /// may already have landed, so it is looked up before it is sent again.
    private var untried: Set<String> = []
    private var recentSaleIDs: [String] = []
    private var flushing = false
    private var didLoadQueue = false

    /// Sign-in state. Under RLS, writes only succeed for the signed-in admin;
    /// reads of public data work either way.
    @Published var isSignedIn = false
    @Published var authChecked = false

    private init() {
        transport = LiveSaleTransport(client: client)
    }

    // MARK: - Auth

    /// A session in the keychain is enough to open the register.
    ///
    /// The access token lasts about an hour, so almost every cold launch has to
    /// refresh it — over the network. This used to treat any failure there as
    /// "signed out", which put the login wall up on a stall with one bar of signal,
    /// and signing back in needs an email, which needs signal too. So: trust the
    /// keychain, refresh behind it, and sign out only when the server itself says
    /// the session is dead. A failed refresh leaves the stored session untouched,
    /// and it is retried on the next request.
    func restoreSession() async {
        guard client.auth.currentSession != nil else {
            isSignedIn = false
            authChecked = true
            return
        }
        isSignedIn = true
        authChecked = true
        do {
            _ = try await client.auth.session
        } catch {
            if Self.serverRefusedSession(error) { isSignedIn = false }
        }
    }

    /// True only for an answer from the server that the session is finished — a
    /// rejected refresh token. Never for a request that did not get an answer.
    private static func serverRefusedSession(_ error: Error) -> Bool {
        guard let auth = error as? AuthError else { return false }
        switch auth {
        case .sessionMissing:
            return true
        case .api(_, _, _, let response):
            let status = response.statusCode
            return (400..<500).contains(status) && status != 408 && status != 429
        default:
            return false
        }
    }

    /// Signing in clears the "login refused" flag and sends whatever waited for it.
    private func didSignIn() {
        isSignedIn = true
        sessionNeedsSignIn = false
        Task { await flushPendingSales() }
    }

    /// Emails a 6-digit code. Works for accounts created through Google on the
    /// website — Supabase matches the existing user by email, so there's no
    /// password to remember and nothing to set up.
    ///
    /// `shouldCreateUser: false` matters: a typo in the email must fail rather
    /// than quietly create a second, non-admin account.
    func sendEmailCode(email: String) async throws {
        try await client.auth.signInWithOTP(email: email, shouldCreateUser: false)
    }

    func verifyEmailCode(email: String, code: String) async throws {
        try await client.auth.verifyOTP(email: email, token: code, type: .email)
        didSignIn()
    }

    /// Kept for an account that does have a password set.
    func signIn(email: String, password: String) async throws {
        try await client.auth.signIn(email: email, password: password)
        didSignIn()
    }

    func signOut() async {
        try? await client.auth.signOut()
        isSignedIn = false
    }

    enum ServiceError: LocalizedError {
        case noRowsAffected

        var errorDescription: String? {
            switch self {
            case .noRowsAffected:
                return "The database didn't update any order. Nothing was saved — please try again."
            }
        }
    }

    /// A cancelled request is not a failure worth showing. SwiftUI cancels `.task`
    /// when a view disappears (tab switches), and `startListening()`/`stopListening()`
    /// cancel `realtimeTask` while its refresh is still in flight. Reporting those
    /// left the order list empty behind a "Swift.CancellationError" alert.
    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    private func replaceLocal(_ updated: Order) {
        if let idx = orders.firstIndex(where: { $0.id == updated.id }) {
            orders[idx] = updated
        }
    }

    func fetchOrders() async {
        fetchesInFlight += 1
        isLoading = true
        defer {
            fetchesInFlight -= 1
            if fetchesInFlight == 0 { isLoading = false }
        }
        do {
            let result: [Order] = try await client
                .from("orders")
                .select()
                .order("created_at", ascending: false)
                .execute()
                .value
            orders = result
            errorMessage = nil
        } catch {
            guard !Self.isCancellation(error) else { return }
            errorMessage = error.localizedDescription
        }
    }

    func updatePaymentStatus(orderId: UUID, method: String = "cash") async throws {
        struct PayUpdate: Encodable { let payment_status: String; let payment_method: String }
        // The write runs in its own unstructured Task so it does NOT inherit
        // cancellation — backgrounding the app or dismissing the sheet mid-request
        // must never abandon a payment write halfway.
        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(PayUpdate(payment_status: "paid", payment_method: method))
                .eq("id", value: orderId.uuidString)
                .select()
                .execute()
                .value
        }.value

        // Without `.select()` PostgREST returns 204 whether it matched one row or
        // none, so a write blocked by RLS looked identical to success — the UI
        // showed the change and the next refresh silently reverted it.
        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
    }

    func reversePayment(orderId: UUID) async throws {
        // Explicit encodeNil guarantees "null" is written in JSON, not omitted
        struct PayRevert: Encodable {
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encodeNil(forKey: .payment_status)
                try c.encodeNil(forKey: .payment_method)
            }
            enum CodingKeys: String, CodingKey { case payment_status, payment_method }
        }
        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(PayRevert())
                .eq("id", value: orderId.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
    }

    /// Creates an order taken over the phone. Mirrors the fields the web checkout
    /// writes (src/pages/Checkout.jsx) so phone and web orders are indistinguishable
    /// downstream — same item shape, same 6-character order number, same tax basis.
    func createOrder(
        customerName: String,
        customerPhone: String,
        customerEmail: String,
        items: [OrderItem],
        subtotal: Double,
        tax: Double,
        total: Double,
        pickupDate: String,
        pickupTime: String,
        specialRequests: String?,
        status: String,
        paymentMethod: String,
        paymentStatus: String
    ) async throws -> Order {
        struct NewOrder: Encodable {
            let order_number: String
            let customer_name: String
            let customer_email: String
            let customer_phone: String
            let items: [OrderItem]
            let subtotal: Double
            let tax: Double
            let total: Double
            let pickup_date: String
            let pickup_time: String
            let special_requests: String?
            let status: String
            let payment_method: String
            let payment_status: String
        }

        let payload = NewOrder(
            order_number: Self.generateOrderNumber(),
            customer_name: customerName,
            customer_email: customerEmail,
            customer_phone: customerPhone,
            items: items,
            subtotal: subtotal,
            tax: tax,
            total: total,
            pickup_date: pickupDate,
            pickup_time: pickupTime,
            special_requests: specialRequests,
            status: status,
            payment_method: paymentMethod,
            payment_status: paymentStatus
        )

        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .insert(payload)
                .select()
                .execute()
                .value
        }.value

        guard let created = rows.first else { throw ServiceError.noRowsAffected }
        orders.insert(created, at: 0)
        return created
    }

    /// Six base-36 characters, uppercased — same format the web checkout generates.
    private static func generateOrderNumber() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<6).map { _ in alphabet.randomElement()! })
    }

    /// Taxes removed 2026-08-16 — matches TAX_RATE = 0 in the web checkout.
    static let taxRate = 0.0

    /// The subtotal recomputed from the line items when the row doesn't carry one,
    /// so older orders still total correctly.
    static func subtotal(of order: Order) -> Double {
        if let stored = order.subtotal { return stored }
        return order.items.reduce(0) { $0 + ($1.price ?? 0) * Double($1.quantity ?? 0) }
    }

    /// Removes or reinstates tax on an order that already exists — a customer who
    /// turns out to be tax-exempt after ordering. Mirrors setOrderTaxExempt in
    /// the web admin (src/lib/orderMutations.js).
    func setTaxExempt(order: Order, exempt: Bool) async throws {
        struct TaxUpdate: Encodable {
            let subtotal: Double
            let tax: Double
            let total: Double
        }

        let sub = ((Self.subtotal(of: order)) * 100).rounded() / 100
        let tax = exempt ? 0 : ((sub * Self.taxRate) * 100).rounded() / 100
        let payload = TaxUpdate(subtotal: sub, tax: tax, total: ((sub + tax) * 100).rounded() / 100)

        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(payload)
                .eq("id", value: order.id.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
    }

    /// Replaces an order's line items and recomputes its totals — the app-side
    /// twin of updateOrderItems in the web admin.
    func updateOrderItems(order: Order, items: [OrderItem]) async throws {
        struct ItemsUpdate: Encodable {
            let items: [OrderItem]
            let subtotal: Double
            let tax: Double
            let total: Double
        }
        let sub = ((items.reduce(0) { $0 + ($1.price ?? 0) * Double($1.quantity ?? 0) }) * 100).rounded() / 100
        let tax = ((sub * Self.taxRate) * 100).rounded() / 100
        let payload = ItemsUpdate(items: items, subtotal: sub, tax: tax,
                                  total: ((sub + tax) * 100).rounded() / 100)

        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(payload)
                .eq("id", value: order.id.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
    }

    func updateStatus(orderId: UUID, status: String) async throws {
        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(["status": status])
                .eq("id", value: orderId.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
        if status == "ready" {
            await notifyOrderReady(updated)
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
        let rows: [Order] = try await Task {
            try await client
                .from("orders")
                .update(Flags(is_test: isTest, is_vip: isVip))
                .eq("id", value: orderId.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        replaceLocal(updated)
    }

    func startListening() {
        // Every scene `.active` calls this; without invalidating first, each
        // foreground added another 30s timer on top of the last.
        refreshTimer?.invalidate()
        Task { await flushPendingSales() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            // Sales waiting on the device go out as soon as there is signal again,
            // not only when someone taps the badge.
            Task {
                await self?.flushPendingSales()
                await self?.fetchOrders()
            }
        }

        realtimeTask?.cancel()
        realtimeTask = Task {
            do {
                let channel = client.channel("orders-admin")
                let changes = channel.postgresChange(
                    AnyAction.self,
                    schema: "public",
                    table: "orders"
                )
                try await channel.subscribeWithError()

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

    // MARK: - Reviews

    /// Customer reviews, newest first. Read-only here — moderation lives on the
    /// website, which is where the approve/hide controls are.
    func fetchReviews() async throws {
        do {
            let result: [Review] = try await client
                .from("reviews")
                .select()
                .order("created_at", ascending: false)
                .execute()
                .value
            reviews = result
        } catch {
            guard !Self.isCancellation(error) else { return }
            throw error
        }
    }

    /// Publish, hide or delete a review. Verified writes like the rest — a
    /// moderation action that silently affected nothing would be invisible.
    func setReviewStatus(id: UUID, status: String) async throws {
        struct StatusUpdate: Encodable { let status: String }
        let rows: [Review] = try await Task {
            try await client
                .from("reviews")
                .update(StatusUpdate(status: status))
                .eq("id", value: id.uuidString)
                .select()
                .execute()
                .value
        }.value

        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        if let idx = reviews.firstIndex(where: { $0.id == id }) {
            reviews[idx] = updated
        }
    }

    func deleteReview(id: UUID) async throws {
        try await Task {
            try await client
                .from("reviews")
                .delete()
                .eq("id", value: id.uuidString)
                .execute()
        }.value
        reviews.removeAll { $0.id == id }
    }

    // MARK: - Ingredients (pantry)

    func fetchIngredients() async throws {
        do {
            let result: [Ingredient] = try await client
                .from("ingredients")
                .select()
                .order("name")
                .execute()
                .value
            ingredients = result
        } catch {
            guard !Self.isCancellation(error) else { return }
            throw error
        }
    }

    func createIngredient(name: String, quantity: Double, unit: String, barcode: String?) async throws {
        struct NewIngredient: Encodable {
            let name: String
            let quantity: Double
            let unit: String
            let barcode: String?
        }
        let rows: [Ingredient] = try await Task {
            try await client
                .from("ingredients")
                .insert(NewIngredient(name: name, quantity: quantity, unit: unit, barcode: barcode))
                .select()
                .execute()
                .value
        }.value
        guard let created = rows.first else { throw ServiceError.noRowsAffected }
        ingredients.append(created)
        ingredients.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func adjustIngredient(_ ingredient: Ingredient, by delta: Double) async throws {
        struct QtyUpdate: Encodable { let quantity: Double }
        let next = max(0, ingredient.quantity + delta)
        let rows: [Ingredient] = try await Task {
            try await client
                .from("ingredients")
                .update(QtyUpdate(quantity: next))
                .eq("id", value: ingredient.id.uuidString)
                .select()
                .execute()
                .value
        }.value
        guard let updated = rows.first else { throw ServiceError.noRowsAffected }
        if let idx = ingredients.firstIndex(where: { $0.id == updated.id }) {
            ingredients[idx] = updated
        }
    }

    func deleteIngredient(_ ingredient: Ingredient) async throws {
        try await client
            .from("ingredients")
            .delete()
            .eq("id", value: ingredient.id.uuidString)
            .execute()
        ingredients.removeAll { $0.id == ingredient.id }
    }

    // MARK: - To-Do

    func fetchTodos() async {
        do {
            let result: [TodoItem] = try await client
                .from("tasks")
                .select()
                .order("is_done")
                // Nulls last: an undated task is not more urgent than a dated one.
                .order("due_date", ascending: true, nullsFirst: false)
                .order("created_at", ascending: false)
                .execute()
                .value
            todos = result
            todosUnavailable = false
        } catch {
            todos = []
            todosUnavailable = true
        }
    }

    func addTodo(title: String, due: String?) async throws {
        struct NewTodo: Encodable { let title: String; let due_date: String? }
        let item: TodoItem = try await client
            .from("tasks")
            .insert(NewTodo(title: title, due_date: due))
            .select()
            .single()
            .execute()
            .value
        todos.insert(item, at: 0)
    }

    func toggleTodo(_ item: TodoItem) async throws {
        try await client
            .from("tasks")
            .update(["is_done": !item.is_done])
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = todos.firstIndex(where: { $0.id == item.id }) {
            todos[idx].is_done = !item.is_done
        }
    }

    func updateTodo(_ item: TodoItem, title: String, due: String?) async throws {
        struct TodoUpdate: Encodable { let title: String; let due_date: String? }
        try await client
            .from("tasks")
            .update(TodoUpdate(title: title, due_date: due))
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = todos.firstIndex(where: { $0.id == item.id }) {
            todos[idx].title = title
            todos[idx].due_date = due
        }
    }

    func deleteTodo(_ item: TodoItem) async throws {
        try await client
            .from("tasks")
            .delete()
            .eq("id", value: item.id.uuidString)
            .execute()
        todos.removeAll { $0.id == item.id }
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

    func addGroceryItem(name: String, quantity: String?, store: String? = nil) async throws {
        struct NewItem: Encodable { let name: String; let quantity: String?; let store: String? }
        let item: GroceryItem = try await client
            .from("grocery_items")
            .insert(NewItem(name: name, quantity: quantity, store: store))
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

    func updateGroceryItemStore(_ item: GroceryItem, store: String?) async throws {
        struct StoreUpdate: Encodable { let store: String? }
        try await client
            .from("grocery_items")
            .update(StoreUpdate(store: store))
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = groceryItems.firstIndex(where: { $0.id == item.id }) {
            groceryItems[idx].store = store
        }
    }

    /// Name, quantity, price and shop in one write — the iPad equivalent of the
    /// web's pencil. Price and store keep their own single-field updates for
    /// the quick tap and the swipe.
    func updateGroceryItem(
        _ item: GroceryItem,
        name: String,
        quantity: String?,
        price: Double?,
        store: String?
    ) async throws {
        struct ItemUpdate: Encodable {
            let name: String
            let quantity: String?
            let price: Double?
            let store: String?
        }
        try await client
            .from("grocery_items")
            .update(ItemUpdate(name: name, quantity: quantity, price: price, store: store))
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = groceryItems.firstIndex(where: { $0.id == item.id }) {
            groceryItems[idx].name = name
            groceryItems[idx].quantity = quantity
            groceryItems[idx].price = price
            groceryItems[idx].store = store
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

    // MARK: - Offline sales

    /// A sale exactly as it will be inserted. order_number is generated on the
    /// device, so a queued sale already has the number printed on the receipt
    /// and syncing later does not change it.
    struct QueuedSale: Codable, Identifiable {
        var id: String { order_number }
        let order_number: String
        let customer_name: String
        let customer_email: String
        let customer_phone: String
        let items: [OrderItem]
        let subtotal: Double
        let tax: Double
        let total: Double
        let pickup_date: String
        let pickup_time: String
        let special_requests: String?
        let status: String
        let payment_method: String
        let payment_status: String
        /// Optional so a sale already sitting in the on-disk queue, written
        /// before this field existed, still decodes. Those are all counter
        /// sales, which is what the fallback assumes.
        let source: String?
        let rungAt: Date
        /// Set on practice sales only. Nil on a real sale, so a real sale is sent
        /// exactly as it always was, and one already in the on-disk queue, written
        /// before this field existed, still decodes.
        var is_test: Bool? = nil
        /// What the customer added on top, already counted inside `total`. Nil
        /// when there was none, so a sale without a tip is the same request it
        /// always was, and a queue entry written before tips existed still decodes.
        var tip: Double? = nil
    }

    private static var queueURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending-sales.json")
    }

    private static var failedURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("rejected-sales.json")
    }

    func loadPendingSales() {
        // Once per launch. The register's .task can run again when the view comes
        // back, and re-reading the file then would overwrite sales rung since
        // with whatever the disk held at launch.
        guard !didLoadQueue else { return }
        didLoadQueue = true
        if let data = try? Data(contentsOf: Self.queueURL),
           let queued = try? JSONDecoder().decode([QueuedSale].self, from: data) {
            pendingSales = queued
        }
        if let data = try? Data(contentsOf: Self.failedURL),
           let failed = try? JSONDecoder().decode([FailedSale].self, from: data) {
            failedSales = failed
        }
    }

    private func writeQueue() {
        guard let data = try? JSONEncoder().encode(pendingSales) else { return }
        try? data.write(to: Self.queueURL, options: .atomic)
    }

    private func writeFailed() {
        guard let data = try? JSONEncoder().encode(failedSales) else { return }
        try? data.write(to: Self.failedURL, options: .atomic)
    }

    /// Sales on the device that are not simply mid-send — what the "to sync"
    /// badge counts. Counting the one being sent would flash an orange badge
    /// after every single sale.
    var waitingToSync: [QueuedSale] {
        pendingSales.filter { saleStates[$0.id] != .saving }
    }

    // MARK: - Ringing a sale

    /// Rings a counter sale and returns at once. It never waits on the network.
    ///
    /// The sale is written to disk before anything is sent, so a crash, a flat
    /// battery or a field with no signal cannot lose it, and the customer walks
    /// away while it travels in the background. How it went arrives later, in
    /// `saleStates[orderNumber]`: saved, queued (kept on the device, sends when
    /// there is signal), or failed (the server refused it).
    @discardableResult
    func submitSale(
        customerName: String = "Walk-in",
        status: String = "completed",
        items: [OrderItem],
        subtotal: Double,
        tax: Double,
        total: Double,
        pickupDate: String,
        pickupTime: String,
        paymentMethod: String,
        tip: Double = 0
    ) -> String {
        let sale = QueuedSale(
            order_number: Self.generateOrderNumber(),
            customer_name: customerName,
            customer_email: "",
            customer_phone: "",
            items: items,
            subtotal: subtotal,
            tax: tax,
            total: total,
            pickup_date: pickupDate,
            pickup_time: pickupTime,
            special_requests: nil,
            status: status,
            payment_method: paymentMethod,
            payment_status: "paid",
            source: "pos",
            rungAt: Date(),
            is_test: testMode ? true : nil,
            tip: tip > 0 ? tip : nil
        )

        pendingSales.append(sale)
        writeQueue()
        untried.insert(sale.id)
        rememberRecent(sale.id)

        // Deliberately offline: bank it without touching the network at all.
        if offlineMode {
            saleStates[sale.id] = .queued
            return sale.order_number
        }

        saleStates[sale.id] = .saving

        // A weak tower can hold a request for a minute. The sale is already safe
        // on the device, so say so after a few seconds rather than "Saving…" for
        // as long as it takes. If the request does finish, the state moves on.
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if saleStates[sale.id] == .saving { saleStates[sale.id] = .queued }
        }
        Task {
            if await deliver(sale) == .saved { await fetchOrders() }
        }
        return sale.order_number
    }

    private func rememberRecent(_ id: String) {
        recentSaleIDs.append(id)
        guard recentSaleIDs.count > 25 else { return }
        let dropped = recentSaleIDs.removeFirst()
        if !pendingSales.contains(where: { $0.id == dropped }) { saleStates[dropped] = nil }
    }

    private enum Delivery { case saved, offline, needsSignIn, rejected, busy }

    /// Sends one sale and settles it. Never throws: every outcome is a state the
    /// register can show.
    private func deliver(_ sale: QueuedSale) async -> Delivery {
        guard !sending.contains(sale.id) else { return .busy }
        sending.insert(sale.id)
        defer { sending.remove(sale.id) }

        // The first send of a sale rung this session has nothing to check for.
        // Any later one — a retry, or a sale loaded from disk after a relaunch —
        // may already have landed with the reply lost on the way back, so ask
        // before sending again. Otherwise a flaky tower would double-count takings.
        let neverSent = untried.remove(sale.id) != nil
        do {
            if !neverSent, try await transport.exists(orderNumber: sale.order_number) {
                settleSaved(sale)
                return .saved
            }
            try await transport.insert(sale)
            settleSaved(sale)
            return .saved
        } catch {
            switch Self.classify(error) {
            case .duplicate:
                settleSaved(sale)
                return .saved
            case .offline:
                saleStates[sale.id] = .queued
                return .offline
            case .needsSignIn:
                sessionNeedsSignIn = true
                saleStates[sale.id] = .queued
                return .needsSignIn
            case .rejected(let reason):
                moveToFailed(sale, reason: reason)
                return .rejected
            }
        }
    }

    private func settleSaved(_ sale: QueuedSale) {
        pendingSales.removeAll { $0.id == sale.id }
        writeQueue()
        saleStates[sale.id] = .saved
        sessionNeedsSignIn = false
    }

    /// A sale the server refused is the only record of money taken that is not in
    /// the database. It goes to its own file *before* it leaves the queue, so there
    /// is no moment in which a crash could lose it, and it stays on screen until
    /// the vendor says it has been written down.
    private func moveToFailed(_ sale: QueuedSale, reason: String) {
        failedSales.append(FailedSale(sale: sale, reason: reason, failedAt: Date()))
        writeFailed()
        pendingSales.removeAll { $0.id == sale.id }
        writeQueue()
        saleStates[sale.id] = .failed(reason)
    }

    func dismissFailedSale(_ orderNumber: String) {
        failedSales.removeAll { $0.id == orderNumber }
        writeFailed()
    }

    /// Opens the sign-in screen again. Offered when the server has refused our
    /// login and sales are waiting — they stay on the device meanwhile.
    func requestSignIn() {
        isSignedIn = false
    }

    /// Reduces whatever the SDK threw to the few facts the rules need.
    private static func classify(_ error: Error) -> SaleSendFailure {
        var urlCode: Int?
        var status: Int?
        var pgCode: String?
        var message = error.localizedDescription

        if let pg = error as? PostgrestError {
            pgCode = pg.code
            message = [pg.message, pg.detail, pg.hint].compactMap { $0 }.joined(separator: " ")
        } else if let http = error as? HTTPError {
            status = http.response.statusCode
        } else if error is CancellationError {
            urlCode = NSURLErrorCancelled
        } else {
            let ns = error as NSError
            urlCode = ns.domain == NSURLErrorDomain ? ns.code : NSURLErrorUnknown
        }
        return SaleErrorClassifier.classify(
            urlErrorCode: urlCode,
            httpStatus: status,
            postgrestCode: pgCode,
            message: String(message.prefix(240))
        )
    }

    /// Back online and synced in one step, so there is no way to switch off and
    /// forget the takings sitting on the device.
    @discardableResult
    func goOnline() async -> Int {
        offlineMode = false
        return await flushPendingSales()
    }

    /// Retries the queue, oldest first. A dead network or a refused login stops
    /// the run — nothing behind it would get through either — but a sale the
    /// server rejects is moved aside and the rest carry on, so one bad sale can
    /// never wedge every sale behind it.
    @discardableResult
    func flushPendingSales() async -> Int {
        guard !pendingSales.isEmpty, !offlineMode, !flushing else { return 0 }
        flushing = true
        defer { flushing = false }

        var synced = 0
        run: for sale in pendingSales {
            guard pendingSales.contains(where: { $0.id == sale.id }) else { continue }
            switch await deliver(sale) {
            case .saved: synced += 1
            case .offline, .needsSignIn: break run
            case .rejected, .busy: continue
            }
        }
        if synced > 0 { await fetchOrders() }
        return synced
    }

    // MARK: - Dev test data

    /// Everything this creates carries the tag so removeTestData can find it
    /// again. Orders use the is_test column the orders list already filters on.
    static let testTag = "[TEST]"

    /// Debug builds and TestFlight, never an App Store release. TestFlight is
    /// included deliberately — that is where this app actually gets tested, and
    /// a seeder only present under ⌘R would be no use there.
    static var showsDevTools: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    /// One order, one dish, three grocery lines — enough to have something on
    /// every screen. Writes to the live database, since there is only one.
    func seedTestData() async throws -> String {
        let tag = Self.testTag
        let now = Date()
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "en_US_POSIX")
        timeFmt.dateFormat = "HH:mm"

        // 1. An order, flagged so the orders list can hide it.
        struct SeedOrder: Encodable {
            let order_number: String
            let customer_name: String
            let customer_email: String
            let customer_phone: String
            let items: [OrderItem]
            let subtotal: Double
            let tax: Double
            let total: Double
            let pickup_date: String
            let pickup_time: String
            let status: String
            let payment_method: String
            let payment_status: String
            let is_test: Bool
        }
        let orderItems = [OrderItem(name: "\(tag) Chicken Biryani", quantity: 2,
                                    price: 12.0, specialInstructions: nil)]
        try await client.from("orders").insert(SeedOrder(
            order_number: Self.generateOrderNumber(),
            customer_name: "\(tag) Test Customer",
            customer_email: "",
            customer_phone: "5550000000",
            items: orderItems,
            subtotal: 24.0, tax: 0, total: 24.0,
            pickup_date: dateFmt.string(from: now),
            pickup_time: timeFmt.string(from: now),
            status: "pending",
            payment_method: "cash",
            payment_status: "unpaid",
            is_test: true
        )).execute()

        // 2. A dish, in whatever section already exists so it does not invent one.
        if MenuService.shared.items.isEmpty { await MenuService.shared.fetchItems() }
        let category = MenuService.shared.categories.first?.name ?? "\(tag) Section"
        let draft = MenuItem(
            id: UUID(), category: category, categoryIcon: "🍽️", categoryOrder: 0,
            name: "\(tag) Sample Dish", description: "Seeded by dev tools.",
            price: 1.0, spiceLevel: 0, options: nil, trayOptions: nil,
            minQty: 1, isAvailable: true, displayOrder: 0
        )
        _ = try await MenuService.shared.createItem(draft)

        // 3. Grocery lines across two shops, priced, so the grouping and the
        //    per-shop totals actually have something to add up.
        struct SeedGrocery: Encodable {
            let name: String
            let quantity: String?
            let price: Double?
            let store: String?
        }
        try await client.from("grocery_items").insert([
            SeedGrocery(name: "\(tag) Basmati rice", quantity: "20lbs", price: 24.99, store: "Bangla Market"),
            SeedGrocery(name: "\(tag) Ginger paste", quantity: "2", price: 6.50, store: "Bangla Market"),
            SeedGrocery(name: "\(tag) Napkins", quantity: "1 box", price: 12.00, store: "Costco")
        ]).execute()

        await fetchOrders()
        await fetchGroceryItems()
        return "Seeded 1 order, 1 dish, 3 grocery items"
    }

    /// Removes exactly what seedTestData created, by tag and by is_test.
    func removeTestData() async throws -> String {
        try await client.from("orders").delete().eq("is_test", value: true).execute()
        try await client.from("menu_items").delete()
            .like("name", pattern: "\(Self.testTag)%").execute()
        try await client.from("grocery_items").delete()
            .like("name", pattern: "\(Self.testTag)%").execute()
        await fetchOrders()
        await fetchGroceryItems()
        await MenuService.shared.fetchItems()
        return "Removed the test data"
    }

    func stopListening() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        realtimeTask?.cancel()
        realtimeTask = nil
    }
}

// MARK: - Sale delivery types

/// What the register shows for a sale after it has been rung.
enum SaleState: Equatable {
    /// On its way. The sale is already safe on the device.
    case saving
    /// In the database.
    case saved
    /// Kept on the device; it goes when there is signal (or a sign-in).
    case queued
    /// The server refused it. The vendor must write it down.
    case failed(String)
}

/// A sale the server refused, kept until the vendor dismisses it.
struct FailedSale: Codable, Identifiable {
    let sale: SupabaseService.QueuedSale
    let reason: String
    let failedAt: Date
    var id: String { sale.order_number }
}

/// The two network calls a sale needs, behind a seam so a test can stand in for
/// the server without writing anything to the real database.
protocol SaleTransport {
    func insert(_ sale: SupabaseService.QueuedSale) async throws
    /// Whether a sale with this order number is already in the database.
    func exists(orderNumber: String) async throws -> Bool
}

struct LiveSaleTransport: SaleTransport {
    let client: SupabaseClient

    func insert(_ sale: SupabaseService.QueuedSale) async throws {
        // rungAt is ours, not a column — send only what orders has.
        struct Row: Encodable {
            let order_number: String
            let customer_name: String
            let customer_email: String
            let customer_phone: String
            let items: [OrderItem]
            let subtotal: Double
            let tax: Double
            let total: Double
            let pickup_date: String
            let pickup_time: String
            let special_requests: String?
            let status: String
            let payment_method: String
            let payment_status: String
            let source: String
            /// Left out of the JSON entirely when nil, so a real sale is the same
            /// request it was before test mode existed.
            let is_test: Bool?
            /// Likewise left out when nil.
            let tip: Double?
        }
        // The tip rides in its own column. If the table has no such column yet, the
        // sale is saved anyway with the tip written into the note: a missing column
        // must never be the reason takings go unrecorded.
        func row(withTipColumn: Bool) -> Row { Row(
            order_number: sale.order_number,
            customer_name: sale.customer_name,
            customer_email: sale.customer_email,
            customer_phone: sale.customer_phone,
            items: sale.items,
            subtotal: sale.subtotal,
            tax: sale.tax,
            total: sale.total,
            pickup_date: sale.pickup_date,
            pickup_time: sale.pickup_time,
            special_requests: withTipColumn ? sale.special_requests : Self.noteWithTip(sale),
            status: sale.status,
            payment_method: sale.payment_method,
            payment_status: sale.payment_status,
            source: sale.source ?? "pos",
            is_test: sale.is_test,
            tip: withTipColumn ? sale.tip : nil
        ) }
        do {
            try await client.from("orders").insert(row(withTipColumn: true)).execute()
        } catch {
            guard sale.tip != nil, Self.isMissingTipColumn(error) else { throw error }
            try await client.from("orders").insert(row(withTipColumn: false)).execute()
        }
    }

    /// PostgREST's answer when the payload names a column the table does not have.
    private static func isMissingTipColumn(_ error: Error) -> Bool {
        guard let pg = error as? PostgrestError else { return false }
        return pg.code == "PGRST204" && pg.message.contains("tip")
    }

    /// The tip, written into the note, for a table with nowhere else to put it.
    private static func noteWithTip(_ sale: SupabaseService.QueuedSale) -> String? {
        guard let tip = sale.tip else { return sale.special_requests }
        let note = "Tip \(SaleMath.money(SaleMath.cents(tip)))"
        guard let existing = sale.special_requests, !existing.isEmpty else { return note }
        return "\(existing) · \(note)"
    }

    func exists(orderNumber: String) async throws -> Bool {
        struct IDRow: Decodable { let id: UUID }
        let rows: [IDRow] = try await client.from("orders")
            .select("id")
            .eq("order_number", value: orderNumber)
            .limit(1)
            .execute()
            .value
        return !rows.isEmpty
    }
}
