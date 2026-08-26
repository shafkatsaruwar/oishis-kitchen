import Foundation
import Supabase

@MainActor
class MenuService: ObservableObject {
    static let shared = MenuService()

    private let client = SupabaseClient(
        supabaseURL: URL(string: "https://alzrmaspikviqevjrwjh.supabase.co")!,
        supabaseKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImFsenJtYXNwaWt2aXFldmpyd2poIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIzMzYwMTUsImV4cCI6MjA5NzkxMjAxNX0.gLf_VVGZaRU_EFJictlDGxy4GSM6hvGoZirnc-GMWpo"
    )

    @Published var items: [MenuItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private init() {}

    struct CategoryGroup: Identifiable {
        var id: String { name }
        let name: String
        let icon: String
        var items: [MenuItem]
    }

    var categories: [CategoryGroup] {
        var map: [String: CategoryGroup] = [:]
        for item in items {
            if map[item.category] == nil {
                map[item.category] = CategoryGroup(name: item.category, icon: item.categoryIcon, items: [])
            }
            map[item.category]!.items.append(item)
        }
        return map.values
            .sorted { (map[$0.name]?.items.first?.categoryOrder ?? 0) < (map[$1.name]?.items.first?.categoryOrder ?? 0) }
            .map { grp in
                var g = grp
                g.items = g.items.sorted { $0.displayOrder < $1.displayOrder }
                return g
            }
    }

    func fetchItems() async {
        isLoading = true
        errorMessage = nil
        do {
            let result: [MenuItem] = try await client
                .from("menu_items")
                .select()
                .order("category_order")
                .order("display_order")
                .execute()
                .value
            items = result
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func updateItem(_ item: MenuItem) async throws {
        struct ItemUpdate: Encodable {
            let name: String
            let description: String
            let price: Double
            let spice_level: Int
            let is_available: Bool
            let min_qty: Int
            let options: [MenuItemOption]?
            let tray_options: [MenuItemTrayOption]?
        }
        let body = ItemUpdate(
            name: item.name,
            description: item.description,
            price: item.price,
            spice_level: item.spiceLevel,
            is_available: item.isAvailable,
            min_qty: item.minQty,
            options: item.options,
            tray_options: item.trayOptions
        )
        try await client
            .from("menu_items")
            .update(body)
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
        }
    }

    /// Add a dish. Mirrors the web's create in src/pages/AdminMenu.jsx: a new
    /// category inherits the next order number and the icon typed on the draft,
    /// an existing one adopts whatever its siblings already use, so the two
    /// registers keep the same section order.
    func createItem(_ draft: MenuItem) async throws -> MenuItem {
        struct NewItem: Encodable {
            let name: String
            let description: String
            let price: Double
            let spice_level: Int
            let is_available: Bool
            let min_qty: Int
            let category: String
            let category_icon: String
            let category_order: Int
            let display_order: Int
            let options: [MenuItemOption]?
            let tray_options: [MenuItemTrayOption]?
        }

        let category = draft.category.trimmingCharacters(in: .whitespaces)
        let siblings = items.filter { $0.category == category }
        let categoryOrder = siblings.first?.categoryOrder
            ?? ((items.map(\.categoryOrder).max() ?? 0) + 1)
        let categoryIcon = siblings.first?.categoryIcon
            ?? (draft.categoryIcon.trimmingCharacters(in: .whitespaces).isEmpty
                ? "🍽️" : draft.categoryIcon)
        let displayOrder = (siblings.map(\.displayOrder).max() ?? 0) + 1

        let body = NewItem(
            name: draft.name.trimmingCharacters(in: .whitespaces),
            description: draft.description,
            price: draft.price,
            spice_level: draft.spiceLevel,
            is_available: true,
            min_qty: draft.minQty,
            category: category,
            category_icon: categoryIcon,
            category_order: categoryOrder,
            display_order: displayOrder,
            options: (draft.options?.isEmpty ?? true) ? nil : draft.options,
            tray_options: (draft.trayOptions?.isEmpty ?? true) ? nil : draft.trayOptions
        )

        let rows: [MenuItem] = try await client
            .from("menu_items")
            .insert(body)
            .select()
            .execute()
            .value
        guard let created = rows.first else { throw SupabaseService.ServiceError.noRowsAffected }
        items.append(created)
        items.sort { ($0.categoryOrder, $0.displayOrder) < ($1.categoryOrder, $1.displayOrder) }
        return created
    }

    func toggleAvailability(item: MenuItem) async throws {
        let newValue = !item.isAvailable
        try await client
            .from("menu_items")
            .update(["is_available": newValue])
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].isAvailable = newValue
        }
    }
}
