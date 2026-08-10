import Foundation

struct MenuItem: Codable, Identifiable {
    let id: UUID
    var category: String
    var categoryIcon: String
    var categoryOrder: Int
    var name: String
    var description: String
    var price: Double
    var spiceLevel: Int
    var options: [MenuItemOption]?
    var trayOptions: [MenuItemTrayOption]?
    var minQty: Int
    var isAvailable: Bool
    var displayOrder: Int

    enum CodingKeys: String, CodingKey {
        case id, category, name, description, price, options
        case categoryIcon   = "category_icon"
        case categoryOrder  = "category_order"
        case spiceLevel     = "spice_level"
        case trayOptions    = "tray_options"
        case minQty         = "min_qty"
        case isAvailable    = "is_available"
        case displayOrder   = "display_order"
    }
}

struct MenuItemOption: Codable {
    var name: String
    var price: Double
}

struct MenuItemTrayOption: Codable {
    var name: String
    var label: String
    var price: Double
}
