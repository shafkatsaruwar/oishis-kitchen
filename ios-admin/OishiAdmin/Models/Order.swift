import Foundation

struct Order: Codable, Identifiable {
    let id: UUID
    let orderNumber: String
    let customerName: String
    let customerEmail: String?
    let customerPhone: String?
    let pickupDate: String?
    let pickupTime: String?
    let items: [OrderItem]
    let specialRequests: String?
    var status: String
    /// Optional: orders written before these columns were populated omit them,
    /// so the subtotal falls back to summing the line items.
    var subtotal: Double?
    var tax: Double?
    let total: Double
    var paymentStatus: String?
    var paymentMethod: String?
    let createdAt: String
    var isTest: Bool?
    var isVip: Bool?
    /// What the customer added on top, already inside `total`. Nil when none, and
    /// on every row written before tips existed.
    var tip: Double?
    /// "pos" or "online". Nil on rows written before the column existed, or by
    /// a build that does not know about it — see `isWalkIn`.
    var source: String?

    /// Prefers the column, falling back to the name check that was the only
    /// rule before it. A counter sale from an older build still reads as one.
    var isWalkIn: Bool {
        if let source { return source == "pos" }
        return customerName == "Walk-in"
    }

    enum CodingKeys: String, CodingKey {
        case id
        case orderNumber = "order_number"
        case customerName = "customer_name"
        case customerEmail = "customer_email"
        case customerPhone = "customer_phone"
        case pickupDate = "pickup_date"
        case pickupTime = "pickup_time"
        case items
        case specialRequests = "special_requests"
        case status
        case subtotal
        case tax
        case total
        case paymentStatus = "payment_status"
        case paymentMethod = "payment_method"
        case createdAt = "created_at"
        case isTest = "is_test"
        case tip
        case source
        case isVip = "is_vip"
    }
}

struct OrderItem: Codable {
    let name: String
    let quantity: Int?
    let price: Double?
    let specialInstructions: String?

    enum CodingKeys: String, CodingKey {
        case name
        case quantity
        case price
        case specialInstructions = "special_instructions"
    }
}

extension Order {
    var statusColor: String {
        switch status {
        case "pending":    return "orange"
        case "confirmed":  return "blue"
        case "preparing":  return "purple"
        case "ready":      return "green"
        case "completed":  return "gray"
        case "cancelled":  return "red"
        default:           return "gray"
        }
    }

    var formattedPickupDate: String {
        guard let date = pickupDate else { return "—" }
        return date
    }

    var formattedCreatedAt: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: createdAt) else { return createdAt }
        let display = DateFormatter()
        display.dateStyle = .medium
        display.timeStyle = .short
        return display.string(from: date)
    }

    var itemCount: Int { items.count }
}
