import SwiftUI

struct GroceryListView: View {
    @EnvironmentObject var service: SupabaseService

    @State private var showingAdd = false
    @State private var newName = ""
    @State private var newQty = ""
    @State private var showOrderItems = false

    // Price editing
    @State private var pricingItem: GroceryItem?
    @State private var priceInput = ""

    private var unchecked: [GroceryItem] { service.groceryItems.filter { !$0.is_checked } }
    private var checked: [GroceryItem] { service.groceryItems.filter { $0.is_checked } }

    private var totalBudget: Double {
        service.groceryItems.compactMap(\.price).reduce(0, +)
    }
    private var spentSoFar: Double {
        checked.compactMap(\.price).reduce(0, +)
    }
    private var remaining: Double { totalBudget - spentSoFar }

    private var upcomingOrders: [Order] {
        service.orders
            .filter { $0.status != "completed" && $0.status != "cancelled" && $0.isTest != true }
            .sorted { parseDate($0.pickupDate ?? "") < parseDate($1.pickupDate ?? "") }
    }

    var body: some View {
        NavigationStack {
            List {
                // Totals card
                if totalBudget > 0 {
                    Section {
                        HStack(spacing: 0) {
                            totalBox(label: "Total", amount: totalBudget, color: .primary)
                            Divider().frame(height: 44)
                            totalBox(label: "Spent", amount: spentSoFar, color: .green)
                            Divider().frame(height: 44)
                            totalBox(label: "Left", amount: remaining, color: remaining < 0 ? .red : .orange)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color(.secondarySystemBackground))
                }

                // What to cook
                if !upcomingOrders.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showOrderItems) {
                            ForEach(upcomingOrders.prefix(10)) { order in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(order.customerName)
                                            .font(.subheadline).fontWeight(.semibold)
                                        Spacer()
                                        Label(pickupLabel(order), systemImage: "calendar")
                                            .font(.caption).foregroundColor(.secondary)
                                    }
                                    ForEach(order.items, id: \.name) { item in
                                        HStack(spacing: 6) {
                                            Circle().fill(Color.orange.opacity(0.7))
                                                .frame(width: 5, height: 5)
                                            Text(item.name)
                                                .font(.caption)
                                            if let qty = item.quantity, qty > 1 {
                                                Text("×\(qty)").font(.caption).foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            Button {
                                                Task {
                                                    try? await service.addGroceryItem(
                                                        name: "Ingredients for \(item.name)", quantity: nil)
                                                }
                                            } label: {
                                                Image(systemName: "plus.circle")
                                                    .font(.caption).foregroundColor(.orange)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        } label: {
                            Label("What to Cook (\(upcomingOrders.count) orders)", systemImage: "flame.fill")
                                .font(.subheadline).fontWeight(.semibold)
                                .foregroundColor(.orange)
                        }
                    }
                }

                // Shopping list
                Section {
                    if unchecked.isEmpty && checked.isEmpty {
                        Text("Tap + to add items")
                            .foregroundColor(.secondary).font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 8)
                    }
                    ForEach(unchecked) { item in groceryRow(item) }
                        .onDelete { indices in
                            Task { for i in indices { try? await service.deleteGroceryItem(unchecked[i]) } }
                        }
                } header: { Text("Shopping List") }

                if !checked.isEmpty {
                    Section {
                        ForEach(checked) { item in groceryRow(item) }
                            .onDelete { indices in
                                Task { for i in indices { try? await service.deleteGroceryItem(checked[i]) } }
                            }
                        Button(role: .destructive) {
                            Task { try? await service.clearCheckedItems() }
                        } label: {
                            Label("Clear done items", systemImage: "trash").font(.subheadline)
                        }
                    } header: { Text("Done ✓") }
                }
            }
            .navigationTitle("Grocery List")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { newName = ""; newQty = ""; showingAdd = true } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert("Add Item", isPresented: $showingAdd) {
                TextField("Item name", text: $newName)
                TextField("Quantity (optional)", text: $newQty)
                Button("Add") {
                    let trimmed = newName.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    Task {
                        try? await service.addGroceryItem(
                            name: trimmed,
                            quantity: newQty.trimmingCharacters(in: .whitespaces).isEmpty ? nil : newQty
                        )
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Set Price", isPresented: Binding(
                get: { pricingItem != nil },
                set: { if !$0 { pricingItem = nil } }
            )) {
                TextField("0.00", text: $priceInput)
                Button("Save") {
                    if let item = pricingItem, let val = Double(priceInput.replacingOccurrences(of: "$", with: "")) {
                        Task { try? await service.updateGroceryItemPrice(item, price: val) }
                    }
                    pricingItem = nil
                }
                if pricingItem?.price != nil {
                    Button("Remove", role: .destructive) {
                        if let item = pricingItem {
                            Task { try? await service.updateGroceryItemPrice(item, price: nil) }
                        }
                        pricingItem = nil
                    }
                }
                Button("Cancel", role: .cancel) { pricingItem = nil }
            } message: {
                Text("Enter the price for \"\(pricingItem?.name ?? "")\"")
            }
            .task {
                await service.fetchGroceryItems()
                await service.fetchOrders()
            }
        }
    }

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

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body)
                    .strikethrough(item.is_checked)
                    .foregroundColor(item.is_checked ? .secondary : .primary)
                if let qty = item.quantity, !qty.isEmpty {
                    Text(qty).font(.caption).foregroundColor(.secondary)
                }
            }

            Spacer()

            Button {
                pricingItem = item
                priceInput = item.price.map { String(format: "%.2f", $0) } ?? ""
            } label: {
                if let price = item.price {
                    Text("$\(price, specifier: "%.2f")")
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(item.is_checked ? .secondary : .primary)
                        .strikethrough(item.is_checked)
                } else {
                    Text("+ price")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(Capsule())
                }
            }
            .buttonStyle(.plain)
        }
    }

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
        if cal.isDateInToday(parsed) { return "Today" }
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
