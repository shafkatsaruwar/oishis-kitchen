import SwiftUI

/// Takes an order over the phone. Browsing-first: the whole menu is on screen and
/// every dish adds with one tap, the way the customer-facing menu works. Customer
/// details come after, once the food is down.
///
/// Writes the same shape the web checkout writes (src/pages/Checkout.jsx +
/// ItemCustomizationModal.jsx), so phone orders are indistinguishable from web
/// orders everywhere downstream — labels, invoices, receipts, tracking.
struct PhoneOrderView: View {
    @EnvironmentObject var service: SupabaseService
    @ObservedObject private var menu = MenuService.shared
    @Environment(\.dismiss) private var dismiss

    /// One orderable choice of a dish — a serving option, a tray, or the dish itself.
    struct Variant: Identifiable, Hashable {
        let key: String          // stable id within a dish
        let chip: String         // short label for the picker chip
        let lineName: String     // what lands in the order
        let price: Double
        let isTray: Bool
        var id: String { key }
    }

    struct Line: Identifiable {
        let id = UUID()
        let itemID: UUID
        let variantKey: String
        var name: String
        var unitPrice: Double
        var quantity: Int
        var spiceLabel: String?
    }

    @State private var lines: [Line] = []
    @State private var chosenVariant: [UUID: String] = [:]
    @State private var chosenSpice: [UUID: Int] = [:]
    @State private var selectedCategory: String? = nil
    @State private var searchText = ""
    @State private var showDetails = false

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    private let spiceLabels = ["No Spice", "Mild", "Medium", "Spicy", "Extra Hot"]

    /// Servings are sold in minimums of 8. Trays are sold as whole trays, so they
    /// start at 1. A dish whose own `min_qty` is higher than 8 still wins.
    private let minServings = 8

    private var itemCount: Int { lines.reduce(0) { $0 + $1.quantity } }
    private var subtotal: Double { lines.reduce(0) { $0 + $1.unitPrice * Double($1.quantity) } }

    private var visibleGroups: [MenuService.CategoryGroup] {
        menu.categories.compactMap { group in
            guard selectedCategory == nil || group.name == selectedCategory else { return nil }
            let items = group.items.filter {
                $0.isAvailable && (searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText))
            }
            guard !items.isEmpty else { return nil }
            var g = group
            g.items = items
            return g
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                categoryBar
                menuList
                if itemCount > 0 { cartBar }
            }
            .navigationTitle("New Order")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search dishes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showDetails) {
                PhoneOrderDetailsView(lines: $lines, onSaved: { dismiss() })
                    .environmentObject(service)
            }
            .task {
                if menu.items.isEmpty { await menu.fetchItems() }
            }
        }
    }

    // MARK: - Category chips

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", isSelected: selectedCategory == nil) { selectedCategory = nil }
                ForEach(menu.categories) { group in
                    chip(title: "\(group.icon) \(group.name)",
                         isSelected: selectedCategory == group.name) {
                        selectedCategory = group.name
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        .background(Color(.secondarySystemBackground))
    }

    private func chip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .fontWeight(isSelected ? .bold : .regular)
                .lineLimit(1)
                .foregroundColor(isSelected ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? gold : gold.opacity(0.12))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Menu

    private var menuList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if menu.isLoading && menu.items.isEmpty {
                    HStack { Spacer(); ProgressView("Loading menu…"); Spacer() }
                        .padding(.top, 60)
                }
                ForEach(visibleGroups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(group.icon).font(.title3)
                            Text(group.name)
                                .font(.headline).fontWeight(.heavy)
                            Spacer()
                            Text("\(group.items.count)")
                                .font(.caption2).fontWeight(.bold)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 4)

                        ForEach(group.items) { item in
                            dishRow(item)
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private func dishRow(_ item: MenuItem) -> some View {
        let options = variants(for: item)
        let variant = currentVariant(for: item, options: options)
        let qty = quantity(for: item, variantKey: variant.key)
        let accent: Color = variant.isTray ? .purple : gold
        let inCart = qty > 0

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.body).fontWeight(.semibold)
                    HStack(spacing: 6) {
                        Text(String(format: "$%.2f", variant.price))
                            .font(.subheadline).fontWeight(.bold)
                            .foregroundColor(accent)
                            .contentTransition(.numericText())
                        if variant.isTray {
                            Text("TRAY")
                                .font(.system(size: 9, weight: .black))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.purple)
                                .clipShape(Capsule())
                        } else {
                            Text("min \(minimumQuantity(for: item, variant: variant))")
                                .font(.caption2).fontWeight(.medium)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(Capsule())
                        }
                    }
                }

                Spacer()

                if inCart {
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(.spring(duration: 0.3)) {
                                removeOne(item: item, variant: variant)
                            }
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)

                        Text("\(qty)")
                            .font(.subheadline).fontWeight(.heavy)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .frame(minWidth: 26)

                        Button {
                            withAnimation(.spring(duration: 0.3)) {
                                addOne(item: item, variant: variant)
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundColor(.white)
                    .background(accent)
                    .clipShape(Capsule())
                    .shadow(color: accent.opacity(0.35), radius: 5, y: 2)
                } else {
                    Button {
                        withAnimation(.spring(duration: 0.3)) {
                            addOne(item: item, variant: variant)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(accent))
                            .shadow(color: accent.opacity(0.35), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Serving / tray choices — only when there's more than one
            if options.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(options) { opt in
                            Button {
                                withAnimation(.spring(duration: 0.25)) {
                                    chosenVariant[item.id] = opt.key
                                }
                            } label: {
                                Text(opt.chip)
                                    .font(.caption)
                                    .fontWeight(opt.key == variant.key ? .bold : .medium)
                                    .foregroundColor(opt.key == variant.key
                                                     ? .white
                                                     : (opt.isTray ? .purple : Color.primary.opacity(0.7)))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        opt.key == variant.key
                                            ? (opt.isTray ? Color.purple : gold)
                                            : (opt.isTray ? Color.purple.opacity(0.1) : Color(.tertiarySystemFill))
                                    )
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Spice — servings only, matching the web
            if !variant.isTray {
                Menu {
                    ForEach(spiceLabels.indices, id: \.self) { i in
                        Button(spiceLabels[i]) { setSpice(i, for: item, variant: variant) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("🌶 \(spiceLabels[safe: spiceIndex(for: item)] ?? "Medium")")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(Capsule())
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(inCart ? accent.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .shadow(color: inCart ? accent.opacity(0.18) : Color.black.opacity(0.05),
                radius: inCart ? 8 : 5, y: 3)
        .animation(.spring(duration: 0.3), value: qty)
    }

    // MARK: - Cart bar

    private var cartBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(itemCount) item\(itemCount == 1 ? "" : "s")")
                    .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
                    .contentTransition(.numericText())
                Text(String(format: "$%.2f", subtotal))
                    .font(.title2).fontWeight(.heavy).foregroundColor(gold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                // What's in the cart, at a glance
                Text(lines.map { "\($0.quantity)× \($0.name)" }.joined(separator: " · "))
                    .font(.caption2).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            .animation(.spring(duration: 0.3), value: subtotal)

            Spacer()

            Button { showDetails = true } label: {
                HStack(spacing: 6) {
                    Text("Next").fontWeight(.bold)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 24).padding(.vertical, 13)
                .background(
                    Capsule().fill(
                        LinearGradient(colors: [gold, gold.opacity(0.8)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                )
                .shadow(color: gold.opacity(0.4), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.regularMaterial)
        .sensoryFeedback(.impact(weight: .light), trigger: itemCount)
    }

    // MARK: - Variants

    private func variants(for item: MenuItem) -> [Variant] {
        var result: [Variant] = []

        for option in item.options ?? [] {
            result.append(Variant(
                key: "opt:\(option.name)",
                chip: option.name,
                lineName: "\(item.name) - \(option.name)",
                price: option.price,
                // Trays hide in three places: `tray_options`, an option name
                // (Pulao's "Per Large Aluminum Tray"), and the dish name itself
                // ("Jorda (Half Tray)"). None may inherit the 8-serving minimum.
                isTray: Self.looksLikeTray(option.name, item.name)
            ))
        }

        for tray in item.trayOptions ?? [] {
            result.append(Variant(
                key: "tray:\(tray.name):\(tray.label)",
                // Biryani's trays differ by name, everything else by label
                chip: tray.name == item.name ? tray.label : "\(tray.name) · \(tray.label)",
                lineName: "\(tray.name) (\(tray.label))",
                price: tray.price,
                isTray: true
            ))
        }

        if result.isEmpty {
            result.append(Variant(key: "base", chip: "", lineName: item.name,
                                  price: item.price, isTray: Self.looksLikeTray(item.name)))
        }
        return result
    }

    private static func looksLikeTray(_ names: String?...) -> Bool {
        names.contains { ($0 ?? "").localizedCaseInsensitiveContains("tray") }
    }

    private func currentVariant(for item: MenuItem, options: [Variant]) -> Variant {
        if let key = chosenVariant[item.id], let match = options.first(where: { $0.key == key }) {
            return match
        }
        return options[0]
    }

    private func spiceIndex(for item: MenuItem) -> Int {
        chosenSpice[item.id] ?? min(max(item.spiceLevel, 0), 4)
    }

    // MARK: - Cart edits

    private func minimumQuantity(for item: MenuItem, variant: Variant) -> Int {
        variant.isTray ? 1 : max(minServings, item.minQty)
    }

    private func quantity(for item: MenuItem, variantKey: String) -> Int {
        lines.first { $0.itemID == item.id && $0.variantKey == variantKey }?.quantity ?? 0
    }

    private func addOne(item: MenuItem, variant: Variant) {
        if let idx = lines.firstIndex(where: { $0.itemID == item.id && $0.variantKey == variant.key }) {
            lines[idx].quantity += 1
        } else {
            // First tap jumps straight to the minimum — 8 servings, or 1 tray
            lines.append(Line(
                itemID: item.id,
                variantKey: variant.key,
                name: variant.lineName,
                unitPrice: variant.price,
                quantity: minimumQuantity(for: item, variant: variant),
                spiceLabel: variant.isTray ? nil : spiceLabels[safe: spiceIndex(for: item)]
            ))
        }
    }

    private func removeOne(item: MenuItem, variant: Variant) {
        guard let idx = lines.firstIndex(where: { $0.itemID == item.id && $0.variantKey == variant.key })
        else { return }
        // Dropping below the minimum removes the dish rather than saving an
        // order that couldn't be fulfilled
        if lines[idx].quantity - 1 < minimumQuantity(for: item, variant: variant) {
            lines.remove(at: idx)
        } else {
            lines[idx].quantity -= 1
        }
    }

    private func setSpice(_ index: Int, for item: MenuItem, variant: Variant) {
        chosenSpice[item.id] = index
        if let idx = lines.firstIndex(where: { $0.itemID == item.id && $0.variantKey == variant.key }) {
            lines[idx].spiceLabel = spiceLabels[safe: index]
        }
    }
}

// MARK: - Step 2: customer, pickup, payment

private struct PhoneOrderDetailsView: View {
    @EnvironmentObject var service: SupabaseService
    @Binding var lines: [PhoneOrderView.Line]
    let onSaved: () -> Void

    @State private var customerName = ""
    @State private var customerPhone = ""
    @State private var customerEmail = ""
    @State private var pickupDate = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var pickupTime = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var specialRequests = ""
    @State private var markPaid = false
    @State private var paymentMethod = "cash"
    @State private var noTax = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var savedOrderNumber: String?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    private let taxRate = 0.0  // taxes removed 2026-08-16, matches the web
    private let methods = [("cash", "💵 Cash"), ("venmo", "💙 Venmo"), ("zelle", "💜 Zelle")]

    private var subtotal: Double { lines.reduce(0) { $0 + $1.unitPrice * Double($1.quantity) } }
    private var tax: Double { noTax ? 0 : ((subtotal * taxRate) * 100).rounded() / 100 }
    private var total: Double { ((subtotal + tax) * 100).rounded() / 100 }

    private var canSave: Bool {
        !customerName.trimmingCharacters(in: .whitespaces).isEmpty
            && !customerPhone.trimmingCharacters(in: .whitespaces).isEmpty
            && !lines.isEmpty
            && !isSaving
    }

    var body: some View {
        Form {
            Section("CUSTOMER") {
                TextField("Name", text: $customerName)
                    .textContentType(.name)
                TextField("Phone", text: $customerPhone)
                    .textContentType(.telephoneNumber)
                    .keyboardType(.phonePad)
                TextField("Email (optional)", text: $customerEmail)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
            }

            Section("PICKUP") {
                DatePicker("Date", selection: $pickupDate, displayedComponents: .date)
                DatePicker("Time", selection: $pickupTime, displayedComponents: .hourAndMinute)
            }

            Section("NOTES") {
                TextField("Special requests", text: $specialRequests, axis: .vertical)
                    .lineLimit(2...5)
            }

            Section("PAYMENT") {
                Toggle("Paid now", isOn: $markPaid).tint(gold)
                if markPaid {
                    Picker("Method", selection: $paymentMethod) {
                        ForEach(methods, id: \.0) { id, label in Text(label).tag(id) }
                    }
                    .pickerStyle(.segmented)
                } else {
                    Text("Pay on pickup").font(.caption).foregroundColor(.secondary)
                }

                if taxRate > 0 {
                    Toggle("No tax on this order", isOn: $noTax).tint(gold)
                }
            }

            Section("ORDER") {
                ForEach($lines) { $line in
                    HStack {
                        Text("\(line.quantity)×  \(line.name)").font(.subheadline)
                        Spacer()
                        Text(String(format: "$%.2f", line.unitPrice * Double(line.quantity)))
                            .font(.subheadline).monospacedDigit().foregroundColor(.secondary)
                    }
                }
                .onDelete { lines.remove(atOffsets: $0) }

                totalRow("Subtotal", subtotal, bold: false)
                if tax > 0 {
                    totalRow("Tax", tax, bold: false)
                }
                totalRow("Total", total, bold: true)
            }
        }
        .navigationTitle("Order Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .foregroundColor(canSave ? gold : Color(.tertiaryLabel))
                        .disabled(!canSave)
                }
            }
        }
        .alert("Couldn't Save Order", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
        .alert("Order Created", isPresented: Binding(
            get: { savedOrderNumber != nil },
            set: { if !$0 { savedOrderNumber = nil; onSaved() } }
        )) {
            Button("Done") {}   // dismissal is handled by the binding's setter
        } message: {
            Text("Order #\(savedOrderNumber ?? "") saved for \(customerName).")
        }
    }

    private func totalRow(_ label: String, _ value: Double, bold: Bool) -> some View {
        HStack {
            Text(label)
                .fontWeight(bold ? .bold : .regular)
                .foregroundColor(bold ? .primary : .secondary)
            Spacer()
            Text(String(format: "$%.2f", value))
                .fontWeight(bold ? .bold : .regular)
                .foregroundColor(bold ? gold : .secondary)
        }
    }

    private func save() {
        isSaving = true
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "en_US_POSIX")
        timeFmt.dateFormat = "HH:mm"

        let items = lines.map { line in
            OrderItem(
                name: line.name,
                quantity: line.quantity,
                price: line.unitPrice,
                specialInstructions: line.spiceLabel.map { "Spice Level: \($0)" }
            )
        }
        let notes = specialRequests.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let created = try await service.createOrder(
                    customerName: customerName.trimmingCharacters(in: .whitespaces),
                    customerPhone: customerPhone.trimmingCharacters(in: .whitespaces),
                    customerEmail: customerEmail.trimmingCharacters(in: .whitespaces),
                    items: items,
                    subtotal: (subtotal * 100).rounded() / 100,
                    tax: tax,
                    total: total,
                    pickupDate: dateFmt.string(from: pickupDate),
                    pickupTime: timeFmt.string(from: pickupTime),
                    specialRequests: notes.isEmpty ? nil : notes,
                    status: "confirmed",
                    paymentMethod: markPaid ? paymentMethod : "pay_on_pickup",
                    paymentStatus: markPaid ? "paid" : "pending"
                )
                isSaving = false
                savedOrderNumber = created.orderNumber
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
