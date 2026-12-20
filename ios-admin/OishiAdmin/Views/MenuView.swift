import SwiftUI

struct MenuView: View {
    @State private var showLabelBatch = false
    @ObservedObject private var menuService = MenuService.shared
    @State private var editingItem: MenuItem?
    /// A dish being created. Separate from editingItem so the sheet knows
    /// whether to insert or update — the web makes the same distinction.
    @State private var newItem: MenuItem?
    @State private var createError: String?
    /// A dish swiped to delete, waiting on the "are you sure". Nothing is deleted
    /// until that is answered.
    @State private var pendingDelete: MenuItem?
    @State private var deleteError: String?
    @State private var expanded: Set<String> = []
    @State private var sectionError: String?
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    /// Applies a section-wide switch. A refused change is shown, not swallowed.
    private func sectionUpdate(_ category: String, website: Bool? = nil, register: Bool? = nil) {
        Task {
            do {
                try await menuService.setSectionVisibility(category: category, website: website, register: register)
            } catch {
                sectionError = "Couldn't update \(category): \(error.localizedDescription)"
            }
        }
    }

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
                        // In the body, not only the toolbar: on a phone a section
                        // opens as a cover whose back bar sits over its navigation
                        // bar, so a toolbar-only Add is unreachable there. The web
                        // puts Add Item in the page body for the same reason.
                        Section {
                            Button {
                                newItem = MenuView.blankDraft()
                            } label: {
                                Label("Add Item", systemImage: "plus.circle.fill")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(gold)
                            }
                        }

                        ForEach(menuService.categories) { cat in
                            Section {
                                if expanded.contains(cat.name) {
                                    // One switch for the whole section, so a whole section can be
                                    // taken off the website or the counter in one go.
                                    Menu {
                                        Section("Website") {
                                            Button("Show whole section on website") {
                                                sectionUpdate(cat.name, website: true)
                                            }
                                            Button("Hide whole section from website", role: .destructive) {
                                                sectionUpdate(cat.name, website: false)
                                            }
                                        }
                                        Section("Register") {
                                            Button("Show whole section on Register") {
                                                sectionUpdate(cat.name, register: true)
                                            }
                                            Button("Hide whole section from Register", role: .destructive) {
                                                sectionUpdate(cat.name, register: false)
                                            }
                                        }
                                    } label: {
                                        Label("Section settings: \(cat.name)", systemImage: "slider.horizontal.3")
                                            .font(.subheadline).foregroundColor(gold)
                                    }
                                    ForEach(cat.items) { item in
                                        MenuItemRow(item: item) { editingItem = item }
                                            // Not a full swipe: a delete should take two
                                            // deliberate taps, then the question.
                                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                                Button(role: .destructive) {
                                                    pendingDelete = item
                                                } label: {
                                                    Label("Delete", systemImage: "trash")
                                                }
                                            }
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
            .adminNavButtons()
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button { newItem = MenuView.blankDraft() } label: {
                            Image(systemName: "plus").foregroundColor(gold)
                        }
                        .accessibilityLabel("Add item")
                        // Label batches live here rather than on Orders: they're
                        // about dishes, not a customer's order.
                        Button { showLabelBatch = true } label: {
                            Image(systemName: "tag").foregroundColor(gold)
                        }
                        Button {
                            Task { await menuService.fetchItems() }
                        } label: {
                            Image(systemName: "arrow.clockwise").foregroundColor(gold)
                        }
                    }
                }
            }
            .sheet(isPresented: $showLabelBatch) {
                LabelPrintView()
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
            } onDelete: {
                // The sheet stays up, with a spinner, until the server has said yes. If it
                // says no the sheet shows why and the dish is still there to try again.
                try await menuService.deleteItem(item)
                editingItem = nil
            }
        }
        .sheet(item: $newItem) { draft in
            MenuItemEditSheet(item: draft, isCreating: true) { created in
                Task {
                    do {
                        _ = try await menuService.createItem(created)
                    } catch {
                        createError = error.localizedDescription
                    }
                }
                newItem = nil
            } onCancel: {
                newItem = nil
            }
        }
        .alert("Couldn't add the dish", isPresented: Binding(
            get: { createError != nil },
            set: { if !$0 { createError = nil } }
        )) {
            Button("OK", role: .cancel) { createError = nil }
        } message: {
            Text(createError ?? "")
        }
        .alert("Delete this dish?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { item in
            Button("Delete “\(item.name)”", role: .destructive) {
                Task {
                    do { try await menuService.deleteItem(item) }
                    catch { deleteError = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(MenuItemEditSheet.deleteWarning(for: item.name))
        }
        .alert("Couldn't delete the dish", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("OK", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { sectionError != nil },
            set: { if !$0 { sectionError = nil } }
        )) {
            Button("OK", role: .cancel) { sectionError = nil }
        } message: {
            Text(sectionError ?? "")
        }
    }

    /// An empty dish for the create sheet. The id is a placeholder — the insert
    /// omits it and the database issues the real one.
    private static func blankDraft() -> MenuItem {
        MenuItem(
            id: UUID(),
            category: "",
            categoryIcon: "",
            categoryOrder: 0,
            name: "",
            description: "",
            price: 0,
            spiceLevel: 0,
            options: nil,
            trayOptions: nil,
            minQty: 8,
            isAvailable: true,
            displayOrder: 0
        )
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
    let isCreating: Bool
    let onSave: (MenuItem) -> Void
    let onCancel: () -> Void
    /// Deletes the dish and throws if the server did not. Nil on the create sheet,
    /// where there is nothing yet to delete.
    let onDelete: (() async throws -> Void)?
    /// The name as it was when the sheet opened, so the question says which dish
    /// even after the name field has been typed over.
    private let originalName: String
    @State private var isSaving = false
    @State private var newCategory = false
    @State private var confirmingDelete = false
    @State private var isDeleting = false
    @State private var deleteError: String?
    @ObservedObject private var menuService = MenuService.shared
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    init(item: MenuItem, isCreating: Bool = false,
         onSave: @escaping (MenuItem) -> Void, onCancel: @escaping () -> Void,
         onDelete: (() async throws -> Void)? = nil) {
        _draft = State(initialValue: item)
        self.isCreating = isCreating
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.originalName = item.name
    }

    /// What the delete question says. One wording for the swipe and the button, so
    /// the same dish is never described two ways.
    static func deleteWarning(for name: String) -> String {
        "“\(name)” comes off the menu, the website and the register for good, and this can't be undone. Past orders keep it. To hide it for a while instead, turn it off."
    }

    private func deleteNow() async {
        guard let onDelete else { return }
        isDeleting = true
        do {
            try await onDelete()
        } catch {
            deleteError = error.localizedDescription
        }
        isDeleting = false
    }

    private var existingCategories: [String] { menuService.categories.map(\.name) }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
            && (!isCreating || !draft.category.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                if isCreating {
                    Section("Category") {
                        Picker("Section", selection: Binding(
                            get: { newCategory ? "" : draft.category },
                            set: { picked in
                                if picked.isEmpty {
                                    newCategory = true
                                    draft.category = ""
                                } else {
                                    newCategory = false
                                    draft.category = picked
                                }
                            }
                        )) {
                            ForEach(existingCategories, id: \.self) { name in
                                Text(name).tag(name)
                            }
                            Text("New section…").tag("")
                        }
                        if newCategory {
                            HStack {
                                Text("Name")
                                Spacer()
                                TextField("Section name", text: $draft.category)
                                    .multilineTextAlignment(.trailing)
                            }
                            HStack {
                                Text("Icon")
                                Spacer()
                                TextField("🍽️", text: $draft.categoryIcon)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 60)
                            }
                        }
                    }
                }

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
                    // Its own switch: a dish can be on the counter and off the website, or the reverse.
                    Toggle("Show on Register", isOn: Binding(
                        get: { draft.onRegister },
                        set: { draft.showOnRegister = $0 }
                    ))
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

                // Last, and red, and away from Save: turning a dish off is a switch
                // above; this is the one that cannot be taken back.
                if !isCreating, onDelete != nil {
                    Section {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            HStack {
                                Spacer()
                                if isDeleting {
                                    ProgressView()
                                } else {
                                    Label("Delete dish", systemImage: "trash")
                                        .fontWeight(.semibold)
                                        .foregroundColor(.red)
                                }
                                Spacer()
                            }
                        }
                        .disabled(isDeleting || isSaving)
                    } footer: {
                        Text("Only want it hidden for now? Turn off “Show on website” above and save. Delete removes it for good.")
                    }
                }
            }
            .alert("Delete this dish?", isPresented: $confirmingDelete) {
                Button("Delete “\(originalName)”", role: .destructive) {
                    Task { await deleteNow() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(Self.deleteWarning(for: originalName))
            }
            .alert("Couldn't delete the dish", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK", role: .cancel) { deleteError = nil }
            } message: {
                Text(deleteError ?? "")
            }
            .navigationTitle(isCreating && draft.name.isEmpty ? "Add Item" : draft.name)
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
                            Text(isCreating ? "Add" : "Save").bold()
                                .foregroundColor(canSave ? gold : Color(.tertiaryLabel))
                        }
                    }
                    .disabled(!canSave)
                    .disabled(isSaving || draft.name.isEmpty)
                }
            }
        }
    }
}
