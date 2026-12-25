import Foundation

struct GroceryItem: Codable, Identifiable {
    let id: UUID
    var name: String
    var quantity: String?
    var price: Double?
    var store: String?
    var is_checked: Bool
    let created_at: String

    enum CodingKeys: String, CodingKey {
        case id, name, quantity, price, store, is_checked, created_at
    }

    /// The shop this belongs to, or nil when it hasn't been assigned one.
    var shop: String? {
        let trimmed = store?.trimmingCharacters(in: .whitespaces)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}
