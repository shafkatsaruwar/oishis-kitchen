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
                    .fullScreenCover(item: $section) { chosen in
                        destination(for: chosen)
                            .safeAreaInset(edge: .top) { backBar }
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
        .sheet(isPresented: $showSections) { sectionList }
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
            }
            .navigationTitle("Go to")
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

    private var backBar: some View {
        HStack {
            Button {
                section = nil
            } label: {
                Label("Register", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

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
