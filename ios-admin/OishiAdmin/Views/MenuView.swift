import SwiftUI

struct MenuView: View {
    @ObservedObject private var menuService = MenuService.shared
    @State private var editingItem: MenuItem?
    @State private var expanded: Set<String> = []
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    var body: some View {
        NavigationStack {
            Group {
                if menuService.isLoading && menuService.items.isEmpty {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Loading menu…").foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = menuService.errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 40)).foregroundColor(.orange)
                        Text("Couldn't load menu").font(.headline)
                        Text(err).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                        Button("Retry") { Task { await menuService.fetchItems() } }
                            .buttonStyle(.borderedProminent).tint(gold)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(menuService.categories) { cat in
                            Section {
                                if expanded.contains(cat.name) {
                                    ForEach(cat.items) { item in
                                        MenuItemRow(item: item) { editingItem = item }
                                    }
                                }
                            } header: {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        if expanded.contains(cat.name) {
                                            expanded.remove(cat.name)
                                        } else {
                                            expanded.insert(cat.name)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(cat.icon)
                                        Text(cat.name)
                                            .font(.subheadline).bold()
                                            .foregroundColor(.primary)
                                        Spacer()
                                        let unavailable = cat.items.filter { !$0.isAvailable }.count
                                        if unavailable > 0 {
                                            Text("\(unavailable) off")
                                                .font(.caption2).fontWeight(.semibold)
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Color.red.opacity(0.8))
                                                .clipShape(Capsule())
                                        }
                                        Text("\(cat.items.count)")
                                            .font(.caption).foregroundColor(.secondary)
                                        Image(systemName: expanded.contains(cat.name) ? "chevron.up" : "chevron.down")
                                            .font(.caption2).foregroundColor(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Menu")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await menuService.fetchItems() }
                    } label: {
                        Image(systemName: "arrow.clockwise").foregroundColor(gold)
                    }
                }
            }
            .task {
                if menuService.items.isEmpty {
                    await menuService.fetchItems()
                    expanded = Set(menuService.categories.map { $0.name })
                }
            }
        }
        .sheet(item: $editingItem) { item in
            MenuItemEditSheet(item: item) { saved in
                Task {
                    try? await menuService.updateItem(saved)
                }
                editingItem = nil
            } onCancel: {
                editingItem = nil
            }
        }
    }
}

// MARK: - Row

struct MenuItemRow: View {
    let item: MenuItem
    let onEdit: () -> Void
    @ObservedObject private var menuService = MenuService.shared
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(item.isAvailable ? .primary : .secondary)
                    if item.spiceLevel > 0 {
                        HStack(spacing: 1) {
                            ForEach(0..<3, id: \.self) { i in
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 8))
                                    .foregroundColor(i < item.spiceLevel ? .red : Color(.systemGray5))
                            }
                        }
                    }
                }

                if let opts = item.options, !opts.isEmpty {
                    Text(opts.map { "$\(String(format: "%.2f", $0.price))" }.prefix(4).joined(separator: "  ·  "))
                        .font(.caption).foregroundColor(.secondary).lineLimit(1)
                } else {
                    Text("$\(item.price, specifier: "%.2f")")
                        .font(.caption).foregroundColor(gold)
                }
            }

            Spacer()

            if !item.isAvailable {
                Text("OFF").font(.caption2).bold()
                    .foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.red.opacity(0.8)).clipShape(Capsule())
            }

            Button {
                Task { try? await menuService.toggleAvailability(item: item) }
            } label: {
                Image(systemName: item.isAvailable ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(item.isAvailable ? .green : Color(.systemGray3))
            }
            .buttonStyle(.plain)

            Button(action: onEdit) {
                Image(systemName: "pencil.circle")
                    .font(.title3).foregroundColor(gold)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .opacity(item.isAvailable ? 1 : 0.55)
    }
}

// MARK: - Edit sheet

struct MenuItemEditSheet: View {
    @State private var draft: MenuItem
    let onSave: (MenuItem) -> Void
    let onCancel: () -> Void
    @State private var isSaving = false
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    init(item: MenuItem, onSave: @escaping (MenuItem) -> Void, onCancel: @escaping () -> Void) {
        _draft = State(initialValue: item)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Item Details") {
                    HStack {
                        Text("Name")
                        Spacer()
                        TextField("Item name", text: $draft.name)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack(alignment: .top) {
                        Text("Description")
                        Spacer()
                        TextField("Description", text: $draft.description, axis: .vertical)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2...4)
                    }
                }

                Section("Pricing & Settings") {
                    HStack {
                        Text("Base Price")
                        Spacer()
                        Text("$").foregroundColor(.secondary)
                        TextField("0.00", value: $draft.price, format: .number.precision(.fractionLength(2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }

                    Stepper("Min Qty: \(draft.minQty)", value: $draft.minQty, in: 1...100)

                    HStack {
                        Text("Spice Level")
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { i in
                                Button {
                                    draft.spiceLevel = (draft.spiceLevel == i && i > 0) ? i - 1 : i
                                } label: {
                                    Image(systemName: "flame.fill")
                                        .font(.title3)
                                        .foregroundColor(i < draft.spiceLevel ? .red : Color(.systemGray4))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Toggle("Show on website", isOn: $draft.isAvailable)
                        .tint(.green)
                }

                if let opts = draft.options, !opts.isEmpty {
                    Section {
                        ForEach(Array(opts.indices), id: \.self) { i in
                            HStack(spacing: 12) {
                                TextField("Option", text: Binding(
                                    get: { draft.options?[i].name ?? "" },
                                    set: { draft.options?[i].name = $0 }
                                ))
                                .font(.subheadline)

                                Text("$").foregroundColor(.secondary)
                                TextField("0.00", value: Binding(
                                    get: { draft.options?[i].price ?? 0 },
                                    set: { draft.options?[i].price = $0 }
                                ), format: .number.precision(.fractionLength(2)))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                            }
                        }
                    } header: {
                        Text("Options & Prices")
                    } footer: {
                        Text("Editing an option name or price updates the website instantly after saving.")
                            .font(.caption)
                    }
                }

                if let trays = draft.trayOptions, !trays.isEmpty {
                    Section("Tray Options") {
                        ForEach(Array(trays.indices), id: \.self) { i in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    TextField("Name", text: Binding(
                                        get: { draft.trayOptions?[i].name ?? "" },
                                        set: { draft.trayOptions?[i].name = $0 }
                                    ))
                                    .font(.subheadline)
                                    TextField("Label (e.g. Full Tray)", text: Binding(
                                        get: { draft.trayOptions?[i].label ?? "" },
                                        set: { draft.trayOptions?[i].label = $0 }
                                    ))
                                    .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("$").foregroundColor(.secondary)
                                TextField("0", value: Binding(
                                    get: { draft.trayOptions?[i].price ?? 0 },
                                    set: { draft.trayOptions?[i].price = $0 }
                                ), format: .number.precision(.fractionLength(0)))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 60)
                            }
                        }
                    }
                }
            }
            .navigationTitle(draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        isSaving = true
                        onSave(draft)
                    } label: {
                        if isSaving {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Text("Save").bold().foregroundColor(gold)
                        }
                    }
                    .disabled(isSaving || draft.name.isEmpty)
                }
            }
        }
    }
}
