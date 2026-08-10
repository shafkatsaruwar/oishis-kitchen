import Foundation

struct GroceryItem: Codable, Identifiable {
    let id: UUID
    var name: String
    var quantity: String?
    var price: Double?
    var is_checked: Bool
    let created_at: String

    enum CodingKeys: String, CodingKey {
        case id, name, quantity, price, is_checked, created_at
    }
}
