import SwiftUI

/// The register is the app; everything else is a stop on the rail.
///
/// This mirrors the web console deliberately — same order, same icons — so the
/// muscle memory built on the iPad carries to a laptop and back. Sections open
/// over the register and return to it, because at a counter the till is home
/// and a tab bar that lands you on Orders is a tab bar you fight every service.
struct AdminShellView: View {
    @EnvironmentObject private var service: SupabaseService
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// What is on screen instead of home. nil means home itself, whatever the
    /// user chose that to be.
    @State private var presented: Screen?
    @State private var showSections = false
    @State private var devBusy = false
    /// Whether the register offers tip buttons. The register reads the same key.
    @AppStorage("posAskTips") private var askTips = true
    /// How big dish names and prices are on the register. The register reads the same key.
    @AppStorage("posItemTextSize") private var itemTextSize: RegisterTextSize = .normal
    @State private var devToast: String?
    @State private var showSettings = false
    /// Which screen the app opens on. Empty means the register, which stays the
    /// default — a till that lands on Orders is a till you fight every service.
    @AppStorage("homeSection") private var homeSectionRaw: String = ""


    enum Section: String, Identifiable, CaseIterable {
        case orders, walkIns, calendar, menu, ingredients, grocery, todo, reviews, payments

        var id: String { rawValue }

        var label: String {
            switch self {
            case .orders: return "Orders"
            case .walkIns: return "Walk-ins"
            case .calendar: return "Calendar"
            case .menu: return "Menu"
            case .ingredients: return "Pantry"
            case .grocery: return "Grocery"
            case .todo: return "To-Do"
            case .reviews: return "Reviews"
            case .payments: return "Payments"
            }
        }

        var icon: String {
            switch self {
            case .orders: return "list.clipboard.fill"
            case .walkIns: return "storefront.fill"
            case .calendar: return "calendar"
            case .menu: return "fork.knife"
            case .ingredients: return "shippingbox.fill"
            case .grocery: return "cart.fill"
            case .todo: return "checklist"
            case .reviews: return "text.bubble.fill"
            case .payments: return "qrcode"
            }
        }
    }

    /// The register is a destination like any other now. It used to be the root
    /// with everything else layered over it, which is why every section had a
    /// back arrow to it even when the user had chosen a different home.
    enum Screen: Hashable, Identifiable {
        case register
        case section(Section)

        var id: String {
            switch self {
            case .register: return "register"
            case .section(let s): return s.rawValue
            }
        }
        var label: String {
            switch self {
            case .register: return "Register"
            case .section(let s): return s.label
            }
        }
        var icon: String {
            switch self {
            case .register: return "square.grid.2x2.fill"
            case .section(let s): return s.icon
            }
        }
        /// nil for the register, which is the root view rather than an overlay.
        var overlay: Section? {
            if case .section(let s) = self { return s }
            return nil
        }
    }

    private var home: Screen {
        guard let s = Section(rawValue: homeSectionRaw) else { return .register }
        return .section(s)
    }

    private var current: Screen { presented ?? home }

    private let gold = Color(red: 0.85, green: 0.65, blue: 0.13)

    var body: some View {
        Group {
            if sizeClass == .compact {
                // No room for a rail on a phone — one button, one list, and a
                // section arrives as a cover with its own way back.
                POSView(onMenu: { showSections = true })
                    // Presented here, not on the enclosing Group: the sheet has
                    // to come from the same subtree as the button that asks for
                    // it, or the toolbar tap goes nowhere.
                    .sheet(isPresented: $showSections) { sectionList }
                    .fullScreenCover(item: overlayBinding) { chosen in
                        destination(for: chosen)
                            // Only somewhere that is not home gets a way back,
                            // and it goes to home rather than to the register.
                            .environment(\.adminBack, current == home ? nil
                                : AdminBackAction(title: home.label) { presented = nil })
                            .environment(\.adminMenu, { showSections = true })
                            .environmentObject(service)
                    }
            } else {
                HStack(spacing: 0) {
                    rail
                    Divider()
                    // The rail is the navigation here, same as the web console:
                    // the pane swaps and the rail stays lit, so a section needs
                    // no back bar of its own. It used to arrive as a cover over
                    // the whole screen, which stacked that bar on top of the
                    // section's own toolbar and hid it.
                    //
                    // POSView stays in the tree behind the pane rather than
                    // being swapped out — its @State holds the open ticket, and
                    // a trip to Orders must not throw away a half-rung sale.
                    ZStack {
                        POSView(onSettings: { showSettings = true })
                        if let overlay = current.overlay {
                            destination(for: overlay)
                                .environmentObject(service)
                                .id(overlay)
                                .background(Color(.systemBackground))
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .overlay(alignment: .bottom) {
            if let devToast {
                Text(devToast)
                    .font(.subheadline).fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Capsule().fill(Color.green))
                    .padding(.bottom, 40)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Dev tools

    /// Test mode, then seed and remove as two plain buttons. Seed and remove are
    /// not one button that toggles: a control that deletes on the second tap is a
    /// control that deletes by accident. Test mode is the one toggle, because
    /// switching it off must be as easy as switching it on. Debug and TestFlight
    /// only — never an App Store build.
    @ViewBuilder
    private var devButtons: some View {
        VStack(spacing: 2) {
            Button {
                service.testMode.toggle()
            } label: {
                VStack(spacing: 0) {
                    Image(systemName: "stopwatch.fill")
                        .font(.system(size: 16, weight: .medium))
                    Text("TEST")
                        .font(.system(size: 8, weight: .heavy))
                }
                .foregroundColor(service.testMode ? .white : gold)
                .frame(width: 46, height: 38)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(service.testMode ? Color(red: 0.80, green: 0.36, blue: 0.0) : .clear))
                .contentShape(Rectangle())
            }
            .accessibilityLabel(service.testMode ? "Exit test mode" : "Start test mode")

            Button {
                runDev { try await service.seedTestData() }
            } label: {
                Image(systemName: "hammer.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(devBusy ? .secondary : gold)
                    .frame(width: 46, height: 34)
                    .contentShape(Rectangle())
            }
            .disabled(devBusy)
            .accessibilityLabel("Seed test data")

            Button {
                runDev { try await service.removeTestData() }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(devBusy ? .secondary : .red.opacity(0.8))
                    .frame(width: 46, height: 28)
                    .contentShape(Rectangle())
            }
            .disabled(devBusy)
            .accessibilityLabel("Remove test data")
        }
    }

    private func runDev(_ work: @escaping () async throws -> String) {
        devBusy = true
        Task {
            let message: String
            do { message = try await work() }
            catch { message = error.localizedDescription }
            devBusy = false
            withAnimation { devToast = message }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation { devToast = nil }
        }
    }

    // MARK: - Rail

    private var rail: some View {
        VStack(spacing: 6) {
            Image("OishiLogo")
                .resizable().scaledToFit()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 6)

            railButton(nil)
            ForEach(Section.allCases) { railButton($0) }

            Spacer(minLength: 0)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 46, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Settings")

            if SupabaseService.showsDevTools {
                devButtons
            }

            Button {
                Task { await service.signOut() }
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.red)
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Log out")
        }
        .padding(.vertical, 12)
        .frame(width: 72)
        .background(Color(.secondarySystemGroupedBackground))
    }

    /// `nil` is the register itself — always the first stop, always highlighted.
    @ViewBuilder
    private func railButton(_ target: Section?) -> some View {
        let screen: Screen = target.map(Screen.section) ?? .register
        let isCurrent = current == screen
        Button {
            presented = screen
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: target?.icon ?? "square.grid.2x2.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(isCurrent ? .white : .secondary)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(isCurrent ? gold : Color.clear)
                    )
                    .contentShape(Rectangle())

                if target == .orders, service.pendingCount > 0 {
                    Text("\(service.pendingCount)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange))
                        .offset(x: 4, y: -2)
                }
            }
        }
        .accessibilityLabel(target?.label ?? "Register")
    }

    // MARK: - Settings

    private var homeSection: Section? { Section(rawValue: homeSectionRaw) }

    /// The cover shows whichever section is current. Home being a section means
    /// the cover is up from launch with no way back, which is the point: it is
    /// the home screen, not a page on top of one.
    private var overlayBinding: Binding<Section?> {
        Binding(
            get: { current.overlay },
            set: { presented = $0.map(Screen.section) ?? .register }
        )
    }

    /// Choosing where to start. Everything stays reachable afterwards — this
    /// changes the first screen, not the navigation.
    private var settingsSheet: some View {
        NavigationStack {
            List {
                // The switches people reach for at the till come first; the long
                // "Opens on" list is set once and then left alone.
                SwiftUI.Section {
                    Toggle("Ask customers for a tip", isOn: $askTips).tint(gold)
                } header: {
                    Text("Register")
                } footer: {
                    Text("Shows $1, $2, $5 and Other tip buttons above the payment buttons. Ignore them and the sale rings up as before, with no extra taps. Turn this off to hide them.")
                }

                SwiftUI.Section {
                    Picker("Item text size", selection: $itemTextSize) {
                        ForEach(RegisterTextSize.allCases) { size in
                            Text(size.label).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)

                    // What the choice looks like, so there is no going back and forth.
                    HStack(alignment: .firstTextBaseline) {
                        Text("Chicken Biryani")
                            .font(.subheadline).fontWeight(.semibold)
                        Spacer()
                        Text("$9.99")
                            .font(.subheadline).fontWeight(.bold)
                            .foregroundColor(gold)
                    }
                    .registerTextSize(itemTextSize)
                    .padding(.vertical, 4)
                } header: {
                    Text("Item text size")
                } footer: {
                    Text("How big dish names and prices are on the Register. The order on the right grows too, up to a point. Normal follows the iPad's own text size.")
                }

                // The same switch as the stopwatch on the rail, for when that is missed.
                if SupabaseService.showsDevTools {
                    SwiftUI.Section {
                        Toggle("Test mode", isOn: $service.testMode).tint(gold)
                    } header: {
                        Text("Practice")
                    } footer: {
                        Text("Times each sale from the first item to paid. Practice sales are marked as tests and left out of your totals. Turns itself off when the app is closed.")
                    }
                }

                SwiftUI.Section {
                    Button {
                        homeSectionRaw = ""
                        presented = nil
                    } label: {
                        homeRow(label: "Register", icon: "square.grid.2x2.fill", isOn: homeSection == nil)
                    }
                    ForEach(Section.allCases) { target in
                        Button {
                            homeSectionRaw = target.rawValue
                            presented = nil
                        } label: {
                            homeRow(label: target.label, icon: target.icon, isOn: homeSection == target)
                        }
                    }
                } header: {
                    Text("Opens on")
                } footer: {
                    Text("Applies straight away. Everything stays reachable from the menu, and the register is in that list like anywhere else.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func homeRow(label: String, icon: String, isOn: Bool) -> some View {
        HStack {
            Label(label, systemImage: icon).foregroundColor(.primary)
            Spacer()
            if isOn {
                Image(systemName: "checkmark").foregroundColor(gold).fontWeight(.semibold)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Compact (iPhone)

    /// The rail's contents as a sheet, for a phone that has no room for a rail.
    /// Picking a section dismisses it; Register is the way back.
    private var sectionList: some View {
        NavigationStack {
            List {
                Button {
                    presented = .register
                    showSections = false
                } label: {
                    HStack {
                        Label("Register", systemImage: "square.grid.2x2.fill")
                            .foregroundColor(.primary)
                        if home == .register {
                            Spacer()
                            Image(systemName: "house.fill")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                ForEach(Section.allCases) { target in
                    Button {
                        presented = .section(target)
                        showSections = false
                    } label: {
                        HStack {
                            Label(target.label, systemImage: target.icon)
                                .foregroundColor(.primary)
                            if home == .section(target) {
                                Image(systemName: "house.fill")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            if target == .orders, service.pendingCount > 0 {
                                Spacer()
                                Text("\(service.pendingCount)")
                                    .font(.caption).fontWeight(.bold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange))
                            }
                        }
                    }
                }

                SwiftUI.Section {
                    Button {
                        showSections = false
                        // The sheets are siblings; let the first finish closing
                        // before the second opens or neither appears.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showSettings = true
                        }
                    } label: {
                        HStack {
                            Label("Settings", systemImage: "gearshape")
                                .foregroundColor(.primary)
                            Spacer()
                            Text(homeSection?.label ?? "Register")
                                .font(.subheadline).foregroundColor(.secondary)
                        }
                    }
                } footer: {
                    Text("Opens on \(homeSection?.label ?? "Register").")
                }
            }
            .navigationTitle("Go to")
            .safeAreaInset(edge: .bottom) {
                if SupabaseService.showsDevTools {
                    HStack(spacing: 10) {
                        Button {
                            service.testMode.toggle()
                            showSections = false
                        } label: {
                            Label(service.testMode ? "Exit test mode" : "Test mode", systemImage: "stopwatch.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(service.testMode ? Color(red: 0.80, green: 0.36, blue: 0.0) : gold)
                        }
                        Spacer()
                        Button {
                            showSections = false
                            runDev { try await service.seedTestData() }
                        } label: {
                            Label("Seed test data", systemImage: "hammer.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Button(role: .destructive) {
                            showSections = false
                            runDev { try await service.removeTestData() }
                        } label: {
                            Label("Remove", systemImage: "trash").font(.subheadline)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(.bar)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSections = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Sections

    @ViewBuilder
    private func destination(for section: Section) -> some View {
        switch section {
        case .orders: OrderListView()
        case .walkIns: WalkInsView()
        case .calendar: CalendarView()
        case .menu: MenuView()
        case .ingredients: IngredientsView()
        case .grocery: GroceryListView()
        case .todo: TodoListView()
        case .reviews: ReviewsView()
        case .payments: PaymentsView()
        }
    }
}

// MARK: - Back to the register

/// The way back out of a section, carried in the environment so each section
/// can put it in its *own* navigation bar.
///
/// The shell used to stack a separate bar above the section instead. That bar
/// sat on top of the section's own navigation bar and hid whatever was in its
/// toolbar — the Add Item button on Menu, the phone-order button on Orders.
/// One bar per screen, and no overlap to get wrong.
struct AdminBackAction {
    let title: String
    let perform: () -> Void
}

private struct AdminBackKey: EnvironmentKey {
    static let defaultValue: AdminBackAction? = nil
}

/// Opens the Go to sheet. Provided on a phone only — the iPad has the rail.
private struct AdminMenuKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var adminBack: AdminBackAction? {
        get { self[AdminBackKey.self] }
        set { self[AdminBackKey.self] = newValue }
    }
    var adminMenu: (() -> Void)? {
        get { self[AdminMenuKey.self] }
        set { self[AdminMenuKey.self] = newValue }
    }
}

struct AdminNavButtons: ViewModifier {
    @Environment(\.adminBack) private var back
    @Environment(\.adminMenu) private var menu

    func body(content: Content) -> some View {
        content.toolbar {
            // Separate items, never one wrapping both: iOS wraps each toolbar
            // item in its own control and a wrapper swallows the tap.
            if let menu {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: menu) {
                        Label("Menu", systemImage: "line.3.horizontal")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("Menu")
                }
            }
            if let back {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: back.perform) {
                        Label(back.title, systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }
}

extension View {
    /// Adds whichever navigation the shell provided: the menu on a phone, and a
    /// way back when this screen is not home. The iPad has the rail and gets
    /// neither. A home screen has no back button, which is why it needs the
    /// menu — otherwise it is a screen with no way off it.
    func adminNavButtons() -> some View { modifier(AdminNavButtons()) }
}
