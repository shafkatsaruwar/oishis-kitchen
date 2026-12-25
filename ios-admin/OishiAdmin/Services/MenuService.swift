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

    /// Where the last good menu is kept. A stall with no signal used to open to
    /// an empty register — the menu was fetched on every launch and cached
    /// nowhere, so no network meant no dishes and no till at all.
    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("menu-cache.json")
    }

    /// True when what is on screen came off the disk rather than the server, so
    /// the register can say the prices might be stale.
    @Published private(set) var isFromCache = false

    /// Loads the cached menu straight away, before any network call. The fetch
    /// still runs and overwrites this the moment it lands.
    func loadCachedItems() {
        guard items.isEmpty,
              let data = try? Data(contentsOf: Self.cacheURL),
              let cached = try? JSONDecoder().decode([MenuItem].self, from: data),
              !cached.isEmpty
        else { return }
        items = cached
        isFromCache = true
    }

    private func writeCache(_ items: [MenuItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    func fetchItems() async {
        isLoading = true
        errorMessage = nil
        // Something to sell while the network is still being waited on.
        loadCachedItems()
        do {
            let result: [MenuItem] = try await client
                .from("menu_items")
                .select()
                .order("category_order")
                .order("display_order")
                .execute()
                .value
            items = result
            isFromCache = false
            writeCache(result)
        } catch {
            // Keep whatever the cache gave us rather than blanking the register.
            errorMessage = items.isEmpty ? error.localizedDescription : nil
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
            let show_on_register: Bool
        }
        let body = ItemUpdate(
            name: item.name,
            description: item.description,
            price: item.price,
            spice_level: item.spiceLevel,
            is_available: item.isAvailable,
            min_qty: item.minQty,
            options: item.options,
            tray_options: item.trayOptions,
            show_on_register: item.onRegister
        )
        try await client
            .from("menu_items")
            .update(body)
            .eq("id", value: item.id.uuidString)
            .execute()
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
        }
        writeCache(items)
    }

    /// Sets the website and/or counter switch on every dish in one section. A nil
    /// argument leaves that switch alone. Only dishes in the section are touched.
    func setSectionVisibility(category: String, website: Bool? = nil, register: Bool? = nil) async throws {
        var patch: [String: Bool] = [:]
        if let website { patch["is_available"] = website }
        if let register { patch["show_on_register"] = register }
        guard !patch.isEmpty else { return }
        try await client
            .from("menu_items")
            .update(patch)
            .eq("category", value: category)
            .execute()
        for idx in items.indices where items[idx].category == category {
            if let website { items[idx].isAvailable = website }
            if let register { items[idx].showOnRegister = register }
        }
        writeCache(items)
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
        writeCache(items)
        return created
    }

    enum MenuError: LocalizedError {
        case notDeleted

        var errorDescription: String? {
            switch self {
            case .notDeleted:
                return "The menu didn't remove that dish, so it is still there. Check you are online and signed in, then try again."
            }
        }
    }

    /// Remove a dish for good. `toggleAvailability` is the other one: it hides a dish
    /// and keeps it. Mirrors the web's delete in src/pages/AdminMenu.jsx. Past orders
    /// carry their own copy of what was sold, so they are not touched.
    func deleteItem(_ item: MenuItem) async throws {
        struct Removed: Decodable { let id: UUID }
        // The row comes back so a refused delete is caught. A policy that says no
        // answers with nothing deleted and no error, which looks like success.
        let removed: [Removed] = try await client
            .from("menu_items")
            .delete()
            .eq("id", value: item.id.uuidString)
            .select("id")
            .execute()
            .value
        guard !removed.isEmpty else { throw MenuError.notDeleted }
        items.removeAll { $0.id == item.id }
        writeCache(items)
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
