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
    @State private var section: Section?
    @State private var showSections = false
    @State private var devBusy = false
    @State private var devToast: String?
    @State private var showSettings = false
    /// Which screen the app opens on. Empty means the register, which stays the
    /// default — a till that lands on Orders is a till you fight every service.
    @AppStorage("homeSection") private var homeSectionRaw: String = ""
    /// Applied once per launch. Without this, going back to the register would
    /// bounce straight forward again on the next redraw.
    @State private var didOpenOnHome = false

    enum Section: String, Identifiable, CaseIterable {
        case orders, calendar, menu, ingredients, grocery, todo, reviews, payments

        var id: String { rawValue }

        var label: String {
            switch self {
            case .orders: return "Orders"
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
                    .fullScreenCover(item: $section) { chosen in
                        destination(for: chosen)
                            .environment(\.adminBack, { section = nil })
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
                        POSView()
                        if let section {
                            destination(for: section)
                                .environmentObject(service)
                                .id(section)
                                .background(Color(.systemBackground))
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
        .task { openOnHomeSection() }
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

    /// Seed and remove, as two plain buttons. Not one button that toggles: a
    /// control that deletes on the second tap is a control that deletes by
    /// accident. Debug and TestFlight only — never an App Store build.
    @ViewBuilder
    private var devButtons: some View {
        VStack(spacing: 2) {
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
        let isRegister = target == nil
        Button {
            section = target
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: target?.icon ?? "square.grid.2x2.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(isRegister ? .white : .secondary)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(isRegister ? gold : Color.clear)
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

    private func openOnHomeSection() {
        guard !didOpenOnHome else { return }
        didOpenOnHome = true
        guard let homeSection else { return }
        section = homeSection
    }

    /// Choosing where to start. Everything stays reachable afterwards — this
    /// changes the first screen, not the navigation.
    private var settingsSheet: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    Button {
                        homeSectionRaw = ""
                    } label: {
                        homeRow(label: "Register", icon: "square.grid.2x2.fill", isOn: homeSection == nil)
                    }
                    ForEach(Section.allCases) { target in
                        Button {
                            homeSectionRaw = target.rawValue
                        } label: {
                            homeRow(label: target.label, icon: target.icon, isOn: homeSection == target)
                        }
                    }
                } header: {
                    Text("Opens on")
                } footer: {
                    Text("Takes effect next time the app starts. Everything stays reachable from the menu either way.")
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
                    section = nil
                    showSections = false
                } label: {
                    Label("Register", systemImage: "square.grid.2x2.fill")
                        .foregroundColor(.primary)
                }
                ForEach(Section.allCases) { target in
                    Button {
                        section = target
                        showSections = false
                    } label: {
                        HStack {
                            Label(target.label, systemImage: target.icon)
                                .foregroundColor(.primary)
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
private struct AdminBackKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var adminBack: (() -> Void)? {
        get { self[AdminBackKey.self] }
        set { self[AdminBackKey.self] = newValue }
    }
}

struct AdminBackButton: ViewModifier {
    @Environment(\.adminBack) private var back

    func body(content: Content) -> some View {
        content.toolbar {
            if let back {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: back) {
                        Label("Register", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }
}

extension View {
    /// Adds the back-to-register button when the shell provided one — which it
    /// does on a phone, where a section arrives as a cover. On iPad the rail is
    /// the way back and nothing is provided, so nothing is added.
    func adminBackButton() -> some View { modifier(AdminBackButton()) }
}
