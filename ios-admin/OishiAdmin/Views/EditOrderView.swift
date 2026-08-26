import SwiftUI

/// Edits an order after it exists — quantities, removals, dishes off the menu,
/// or a custom amount (negative prices act as discounts). Totals recompute on
/// save. Mirrors EditOrderDialog in the web admin.
struct EditOrderView: View {
    @EnvironmentObject var service: SupabaseService
    @ObservedObject private var menu = MenuService.shared
    @Environment(\.dismiss) private var dismiss

    let order: Order

    struct Line: Identifiable {
        let id = UUID()
        var name: String
        var price: Double
        var quantity: Int
        var note: String?
    }

    @State private var lines: [Line]
    @State private var searchText = ""
    @State private var customName = ""
    @State private var customPrice = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    init(order: Order) {
        self.order = order
        _lines = State(initialValue: order.items.map {
            Line(name: $0.name, price: $0.price ?? 0, quantity: $0.quantity ?? 1,
                 note: $0.specialInstructions.flatMap { n in n.isEmpty ? nil : n })
        })
    }

    private var subtotal: Double {
        ((lines.reduce(0) { $0 + $1.price * Double($1.quantity) }) * 100).rounded() / 100
    }
    private var tax: Double { ((subtotal * SupabaseService.taxRate) * 100).rounded() / 100 }
    private var total: Double { ((subtotal + tax) * 100).rounded() / 100 }

    /// Every orderable variant, flat, for search — base, options, trays.
    private var matches: [(label: String, price: Double)] {
        guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var out: [(String, Double)] = []
        for item in menu.items {
            for opt in item.options ?? [] { out.append(("\(item.name) - \(opt.name)", opt.price)) }
            for tray in item.trayOptions ?? [] { out.append(("\(tray.name) (\(tray.label))", tray.price)) }
            if (item.options ?? []).isEmpty && (item.trayOptions ?? []).isEmpty {
                out.append((item.name, item.price))
            }
        }
        return out.filter { $0.0.localizedCaseInsensitiveContains(searchText) }
            .prefix(8).map { $0 }
    }

    private var customPriceValue: Double? { Double(customPrice) }

    var body: some View {
        NavigationStack {
            Form {
                Section("ITEMS") {
                    ForEach($lines) { $line in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name).font(.subheadline)
                                Text(String(format: "$%.2f ea", line.price))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button {
                                if line.quantity > 1 { line.quantity -= 1 }
                                else { lines.removeAll { $0.id == line.id } }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(gold)
                            }
                            .buttonStyle(.plain)
                            Text("\(line.quantity)")
                                .font(.subheadline).fontWeight(.bold)
                                .monospacedDigit().frame(minWidth: 22)
                            Button { line.quantity += 1 } label: {
                                Image(systemName: "plus.circle.fill").foregroundColor(gold)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { lines.remove(atOffsets: $0) }
                }

                Section("ADD FROM MENU") {
                    TextField("Search dishes", text: $searchText)
                    ForEach(matches, id: \.label) { match in
                        Button {
                            addLine(name: match.label, price: match.price)
                            searchText = ""
                        } label: {
                            HStack {
                                Text(match.label).foregroundColor(.primary).font(.subheadline)
                                Spacer()
                                Text(String(format: "$%.2f", match.price))
                                    .foregroundColor(gold).font(.subheadline)
                            }
                        }
                    }
                }

                Section("CUSTOM AMOUNT") {
                    TextField("e.g. Delivery, Extra spicy, Discount", text: $customName)
                    HStack {
                        TextField("Price (negative = discount)", text: $customPrice)
                            .keyboardType(.numbersAndPunctuation)
                        Button("Add") {
                            guard let price = customPriceValue,
                                  !customName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                            lines.append(Line(name: customName.trimmingCharacters(in: .whitespaces),
                                              price: (price * 100).rounded() / 100,
                                              quantity: 1, note: nil))
                            customName = ""
                            customPrice = ""
                        }
                        .fontWeight(.semibold)
                        .foregroundColor(customPriceValue == nil || customName.trimmingCharacters(in: .whitespaces).isEmpty
                                         ? Color(.tertiaryLabel) : gold)
                        .disabled(customPriceValue == nil || customName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section {
                    HStack { Text("Subtotal"); Spacer()
                        Text(String(format: "$%.2f", subtotal)).monospacedDigit() }
                        .foregroundColor(.secondary)
                    if tax > 0 {
                        HStack { Text("Tax"); Spacer()
                            Text(String(format: "$%.2f", tax)).monospacedDigit() }
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("New total").fontWeight(.bold)
                        Spacer()
                        Text(String(format: "$%.2f", total))
                            .fontWeight(.bold).foregroundColor(gold).monospacedDigit()
                    }
                    if abs(total - order.total) > 0.004 {
                        Text(order.paymentStatus == "paid"
                             ? String(format: "Was $%.2f — already paid; settle the difference in person.", order.total)
                             : String(format: "Was $%.2f", order.total))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Edit Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .foregroundColor(lines.isEmpty ? Color(.tertiaryLabel) : gold)
                            .disabled(lines.isEmpty)
                    }
                }
            }
            .alert("Couldn't Save", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unknown error")
            }
            .task {
                if menu.items.isEmpty { await menu.fetchItems() }
            }
        }
    }

    private func addLine(name: String, price: Double) {
        if let idx = lines.firstIndex(where: { $0.name == name && $0.price == price }) {
            lines[idx].quantity += 1
        } else {
            lines.append(Line(name: name, price: price, quantity: 1, note: nil))
        }
    }

    private func save() {
        isSaving = true
        let items = lines.map {
            OrderItem(name: $0.name, quantity: $0.quantity, price: $0.price,
                      specialInstructions: $0.note)
        }
        Task {
            do {
                try await service.updateOrderItems(order: order, items: items)
                isSaving = false
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }
}
