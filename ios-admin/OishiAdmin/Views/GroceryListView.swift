import SwiftUI

struct GroceryListView: View {
    @EnvironmentObject var service: SupabaseService

    /// Items with no shop on them still have to live somewhere.
    private static let unsorted = "Unsorted"

    @State private var inputText = ""
    @State private var inputQty = ""
    @State private var showPantry = false
    @State private var showOrderItems = false
    @State private var editingPriceId: UUID?
    @State private var priceInput = ""
    /// The shop new items land in. Sticky: a run is usually several items for one store.
    @State private var activeShop: String?
    @State private var shopTarget: ShopTarget?
    /// The row being edited in full — name, qty, price and shop, the same four
    /// fields the web's pencil opens.
    @State private var editingItem: GroceryItem?

    /// Whose shop the picker is about to set — the next new item, or an existing row.
    private enum ShopTarget: Identifiable {
        case newItems
        case item(GroceryItem)

        var id: String {
            switch self {
            case .newItems: return "new"
            case .item(let item): return item.id.uuidString
            }
        }
    }

    enum FocusField: Hashable {
        case newItem
        case price(UUID)
    }
    @FocusState private var focus: FocusField?

    private var unchecked: [GroceryItem] { service.groceryItems.filter { !$0.is_checked } }
    private var checked: [GroceryItem]   { service.groceryItems.filter {  $0.is_checked } }

    private var totalBudget: Double { service.groceryItems.compactMap(\.price).reduce(0, +) }
    private var spentSoFar:  Double { checked.compactMap(\.price).reduce(0, +) }
    private var remaining:   Double { totalBudget - spentSoFar }

    /// The still-to-buy list, split into one section per shop with Unsorted last.
    private var shopGroups: [(shop: String, items: [GroceryItem])] {
        Dictionary(grouping: unchecked) { $0.shop ?? Self.unsorted }
            .map { (shop: $0.key, items: $0.value) }
            .sorted { a, b in
                if a.shop == Self.unsorted { return false }
                if b.shop == Self.unsorted { return true }
                return a.shop.localizedCaseInsensitiveCompare(b.shop) == .orderedAscending
            }
    }

    private var knownShops: [String] {
        Array(Set(service.groceryItems.compactMap(\.shop)))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var upcomingOrders: [Order] {
        service.orders
            .filter { $0.status != "completed" && $0.status != "cancelled" && $0.isTest != true }
            .sorted { parseDate($0.pickupDate ?? "") < parseDate($1.pickupDate ?? "") }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                List {
                    // Totals card — shown when at least one price exists
                    if totalBudget > 0 {
                        Section {
                            HStack(spacing: 0) {
                                totalBox(label: "Budget", amount: totalBudget, color: .primary)
                                Divider().frame(height: 44)
                                totalBox(label: "Spent",  amount: spentSoFar,  color: .green)
                                Divider().frame(height: 44)
                                totalBox(label: "Left",   amount: remaining,   color: remaining < 0 ? .red : .orange)
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color(.secondarySystemBackground))
                    }

                    // What to Cook
                    if !upcomingOrders.isEmpty {
                        Section {
                            DisclosureGroup(isExpanded: $showOrderItems) {
                                ForEach(upcomingOrders.prefix(10)) { order in
                                    orderItemsRow(order)
                                }
                            } label: {
                                Label("What to Cook · \(upcomingOrders.count) order\(upcomingOrders.count == 1 ? "" : "s")",
                                      systemImage: "flame.fill")
                                    .font(.subheadline).fontWeight(.semibold)
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    if unchecked.isEmpty && checked.isEmpty {
                        Section {
                            VStack(spacing: 10) {
                                Image(systemName: "cart")
                                    .font(.system(size: 36))
                                    .foregroundColor(.secondary.opacity(0.4))
                                Text("Type below to add your first item")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } header: { Text("Shopping List") }
                    }

                    // Shopping list, one section per shop
                    ForEach(shopGroups, id: \.shop) { group in
                        Section {
                            ForEach(group.items) { item in groceryRow(item) }
                        } header: {
                            shopHeader(shop: group.shop, items: group.items)
                        }
                    }

                    // Done section
                    if !checked.isEmpty {
                        Section {
                            ForEach(checked) { item in groceryRow(item) }
                            Button(role: .destructive) {
                                Task { try? await service.clearCheckedItems() }
                            } label: {
                                Label("Clear all done items", systemImage: "trash")
                                    .font(.subheadline)
                            }
                        } header: { Text("Done ✓") }
                    }

                    // Spacer so last row isn't hidden by input bar
                    Section { Color.clear.frame(height: 110) }
                        .listRowBackground(Color.clear)
                        .listSectionSeparator(.hidden)
                }
                .listStyle(.insetGrouped)
                .scrollDismissesKeyboard(.immediately)

                inputBar
            }
            .navigationTitle("Grocery List")
            .adminNavButtons()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showPantry = true } label: {
                        Image(systemName: "shippingbox")
                            .foregroundColor(Color(red: 0.788, green: 0.659, blue: 0.298))
                    }
                }
            }
            .sheet(isPresented: $showPantry) {
                IngredientsView().environmentObject(service)
            }
            .sheet(item: $editingItem) { item in
                GroceryItemEditor(item: item, shops: knownShops) { name, qty, price, shop in
                    Task {
                        try? await service.updateGroceryItem(
                            item, name: name, quantity: qty, price: price, store: shop
                        )
                    }
                    editingItem = nil
                } onCancel: {
                    editingItem = nil
                }
            }
            .sheet(item: $shopTarget) { target in
                ShopPicker(
                    shops: knownShops,
                    current: currentShop(for: target),
                    onPick: { shop in apply(shop: shop, to: target) }
                )
            }
            .task {
                await service.fetchGroceryItems()
                await service.fetchOrders()
            }
        }
    }

    // MARK: - Shop Section Header

    @ViewBuilder
    private func shopHeader(shop: String, items: [GroceryItem]) -> some View {
        let subtotal = items.compactMap(\.price).reduce(0, +)
        HStack(spacing: 6) {
            Image(systemName: shop == Self.unsorted ? "questionmark.circle" : "storefront.fill")
                .foregroundColor(shop == Self.unsorted ? .secondary : .orange)
            Text(shop)
                .fontWeight(.semibold)
                .foregroundColor(shop == Self.unsorted ? .secondary : .primary)
            Text("· \(items.count) left")
                .foregroundColor(.secondary)
            Spacer()
            if subtotal > 0 {
                Text("$\(subtotal, specifier: "%.2f")")
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
        }
        .font(.subheadline)
        .textCase(nil)
    }

    // MARK: - Bottom Input Bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                HStack {
                    Button { shopTarget = .newItems } label: {
                        HStack(spacing: 5) {
                            Image(systemName: activeShop == nil ? "storefront" : "storefront.fill")
                            Text(activeShop ?? "Pick a shop")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.caption).fontWeight(.medium)
                        .foregroundColor(activeShop == nil ? .secondary : .orange)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(
                            (activeShop == nil ? Color(.secondarySystemBackground) : Color.orange.opacity(0.12))
                        )
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                HStack(spacing: 10) {
                    TextField("Add an item…", text: $inputText)
                        .focused($focus, equals: .newItem)
                        .submitLabel(.next)
                        .onSubmit(submitItem)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(20)

                    // Free text like the web's Qty box: "2 dz" and "20lbs" are
                    // both quantities, so this is never a number field.
                    TextField("Qty", text: $inputQty)
                        .submitLabel(.done)
                        .onSubmit(submitItem)
                        .frame(width: 76)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(20)

                    Button(action: submitItem) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(
                                inputText.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Color(.tertiarySystemBackground)
                                    : .orange
                            )
                    }
                    .disabled(inputText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }

    private func submitItem() {
        let name = inputText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let qty = inputQty.trimmingCharacters(in: .whitespaces)
        inputText = ""
        inputQty = ""
        // activeShop is deliberately left alone — the next item is usually the same shop.
        Task {
            try? await service.addGroceryItem(
                name: name,
                quantity: qty.isEmpty ? nil : qty,
                store: activeShop
            )
        }
    }

    // MARK: - Shop Assignment

    private func currentShop(for target: ShopTarget) -> String? {
        switch target {
        case .newItems: return activeShop
        case .item(let item): return item.shop
        }
    }

    private func apply(shop: String?, to target: ShopTarget) {
        switch target {
        case .newItems:
            activeShop = shop
        case .item(let item):
            Task { try? await service.updateGroceryItemStore(item, store: shop) }
        }
        shopTarget = nil
    }

    // MARK: - What to Cook Row

    @ViewBuilder
    private func orderItemsRow(_ order: Order) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(order.customerName)
                    .font(.subheadline).fontWeight(.semibold)
                Spacer()
                Label(pickupLabel(order), systemImage: "calendar")
                    .font(.caption).foregroundColor(.secondary)
            }

            ForEach(order.items, id: \.name) { item in
                HStack(spacing: 8) {
                    Circle().fill(Color.orange.opacity(0.6)).frame(width: 5, height: 5)
                    Text(item.name).font(.subheadline)
                    if let qty = item.quantity, qty > 1 {
                        Text("×\(qty)").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            try? await service.addGroceryItem(
                                name: item.name,
                                quantity: item.quantity.map { "\($0)" },
                                store: activeShop
                            )
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.body).foregroundColor(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                for item in order.items {
                    Task {
                        try? await service.addGroceryItem(
                            name: item.name,
                            quantity: item.quantity.map { "\($0)" },
                            store: activeShop
                        )
                    }
                }
            } label: {
                Label("Add all", systemImage: "plus")
                    .font(.caption).fontWeight(.semibold)
                    .foregroundColor(.orange)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.orange.opacity(0.1))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Grocery Row

    @ViewBuilder
    private func groceryRow(_ item: GroceryItem) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { try? await service.toggleGroceryItem(item) }
            } label: {
                Image(systemName: item.is_checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(item.is_checked ? .green : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                editingItem = item
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.body)
                        .strikethrough(item.is_checked)
                        .foregroundColor(item.is_checked ? .secondary : .primary)
                    HStack(spacing: 6) {
                        if let qty = item.quantity, !qty.isEmpty {
                            Text(qty).font(.caption).foregroundColor(.secondary)
                        } else {
                            // Without a target there is nothing to tap, and the
                            // quantity stays whatever the web last set.
                            Text("qty").font(.caption).foregroundColor(Color(.tertiaryLabel))
                        }
                        // The Done section mixes shops, so the shop has to be on the row there.
                        if item.is_checked, let shop = item.shop {
                            Text(shop).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            // Inline price editing
            if editingPriceId == item.id {
                HStack(spacing: 4) {
                    Text("$").font(.subheadline).foregroundColor(.secondary)
                    TextField("0.00", text: $priceInput)
                        .focused($focus, equals: .price(item.id))
                        .keyboardType(.decimalPad)
                        .font(.subheadline).monospacedDigit()
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                    Button { savePriceEdit(for: item) } label: {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    editingPriceId = item.id
                    priceInput = item.price.map { String(format: "%.2f", $0) } ?? ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        focus = .price(item.id)
                    }
                } label: {
                    if let price = item.price {
                        Text("$\(price, specifier: "%.2f")")
                            .font(.subheadline).fontWeight(.medium)
                            .foregroundColor(item.is_checked ? .secondary : .primary)
                            .strikethrough(item.is_checked)
                    } else {
                        Image(systemName: "dollarsign")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(Circle())
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { try? await service.deleteGroceryItem(item) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                shopTarget = .item(item)
            } label: {
                Label("Shop", systemImage: "storefront")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .leading) {
            Button {
                Task { try? await service.toggleGroceryItem(item) }
            } label: {
                Label(
                    item.is_checked ? "Uncheck" : "Done",
                    systemImage: item.is_checked ? "arrow.uturn.backward" : "checkmark"
                )
            }
            .tint(item.is_checked ? .orange : .green)
        }
    }

    private func savePriceEdit(for item: GroceryItem) {
        let cleaned = priceInput.trimmingCharacters(in: .whitespaces)
        if let val = Double(cleaned), val > 0 {
            Task { try? await service.updateGroceryItemPrice(item, price: val) }
        } else if cleaned.isEmpty {
            Task { try? await service.updateGroceryItemPrice(item, price: nil) }
        }
        editingPriceId = nil
        focus = nil
    }

    // MARK: - Helpers

    @ViewBuilder
    private func totalBox(label: String, amount: Double, color: Color) -> some View {
        VStack(spacing: 3) {
            Text("$\(amount, specifier: "%.2f")")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundColor(color)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func pickupLabel(_ order: Order) -> String {
        guard let d = order.pickupDate else { return "TBD" }
        let parsed = parseDate(d)
        let cal = Calendar.current
        if cal.isDateInToday(parsed)    { return "Today" }
        if cal.isDateInTomorrow(parsed) { return "Tomorrow" }
        let fmt = DateFormatter(); fmt.dateFormat = "MMM d"
        return fmt.string(from: parsed)
    }

    private func parseDate(_ s: String) -> Date {
        for fmt in ["yyyy-MM-dd", "MM/dd/yyyy", "MMMM d, yyyy", "MMM d, yyyy"] {
            let df = DateFormatter(); df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return .distantFuture
    }
}

// MARK: - Shop Picker

/// Pick from the shops already on the list, clear the shop, or type a new one.
private struct ShopPicker: View {
    let shops: [String]
    let current: String?
    let onPick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newShop = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("New shop…", text: $newShop)
                            .submitLabel(.done)
                            .onSubmit(commitNew)
                        Button(action: commitNew) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(
                                    newShop.trimmingCharacters(in: .whitespaces).isEmpty
                                        ? Color(.tertiaryLabel)
                                        : .orange
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(newShop.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section {
                    ForEach(shops, id: \.self) { shop in
                        Button {
                            onPick(shop)
                            dismiss()
                        } label: {
                            HStack {
                                Label(shop, systemImage: "storefront.fill")
                                    .foregroundColor(.primary)
                                Spacer()
                                if shop == current {
                                    Image(systemName: "checkmark").foregroundColor(.orange)
                                }
                            }
                        }
                    }
                    Button {
                        onPick(nil)
                        dismiss()
                    } label: {
                        HStack {
                            Label("No shop", systemImage: "questionmark.circle")
                                .foregroundColor(.secondary)
                            Spacer()
                            if current == nil {
                                Image(systemName: "checkmark").foregroundColor(.orange)
                            }
                        }
                    }
                } header: {
                    Text(shops.isEmpty ? "" : "Shops on your list")
                }
            }
            .navigationTitle("Shop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func commitNew() {
        let trimmed = newShop.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onPick(trimmed)
        dismiss()
    }
}


// MARK: - Item Editor

/// Name, quantity, price and shop — the four fields the web edits inline. On a
/// phone-sized row there is no space for four inline fields, so they get a sheet.
private struct GroceryItemEditor: View {
    let item: GroceryItem
    let shops: [String]
    let onSave: (String, String?, Double?, String?) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var quantity: String
    @State private var price: String
    @State private var shop: String

    init(item: GroceryItem, shops: [String],
         onSave: @escaping (String, String?, Double?, String?) -> Void,
         onCancel: @escaping () -> Void) {
        self.item = item
        self.shops = shops
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: item.name)
        _quantity = State(initialValue: item.quantity ?? "")
        _price = State(initialValue: item.price.map { String(format: "%.2f", $0) } ?? "")
        _shop = State(initialValue: item.shop ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Item")
                        Spacer()
                        TextField("Item", text: $name)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Quantity")
                        Spacer()
                        // Free text, not a number: "20lbs" and "2 dz" are both
                        // quantities and neither is a Double.
                        TextField("e.g. 2 dz, 20lbs", text: $quantity)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Price")
                        Spacer()
                        Text("$").foregroundColor(.secondary)
                        TextField("0.00", text: $price)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                }

                Section("Shop") {
                    Picker("Shop", selection: $shop) {
                        Text("Unsorted").tag("")
                        ForEach(shops, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        if !shop.isEmpty && !shops.contains(shop) {
                            Text(shop).tag(shop)
                        }
                    }
                    HStack {
                        Text("Or new")
                        Spacer()
                        TextField("New shop", text: $shop)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmedName = name.trimmingCharacters(in: .whitespaces)
                        let trimmedQty = quantity.trimmingCharacters(in: .whitespaces)
                        let trimmedShop = shop.trimmingCharacters(in: .whitespaces)
                        let cleanedPrice = price.trimmingCharacters(in: .whitespaces)
                        onSave(
                            trimmedName,
                            trimmedQty.isEmpty ? nil : trimmedQty,
                            cleanedPrice.isEmpty ? nil : Double(cleanedPrice),
                            trimmedShop.isEmpty ? nil : trimmedShop
                        )
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
