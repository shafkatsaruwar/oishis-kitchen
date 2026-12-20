import SwiftUI

/// How big the dishes read on the Register. Settings picks it; the tiles and the
/// ticket follow. It moves Dynamic Type a few steps up or down from wherever the
/// iPad's own text size already is, so "Normal" changes nothing for anyone.
enum RegisterTextSize: String, CaseIterable, Identifiable {
    case small, normal, large, extraLarge

    var id: String { rawValue }

    var label: String {
        switch self {
        case .small: return "Small"
        case .normal: return "Normal"
        case .large: return "Large"
        case .extraLarge: return "Extra large"
        }
    }

    /// Dynamic Type steps from the system size (a dish name goes 13 / 15 / 19 / 25 pt).
    var steps: Int {
        switch self {
        case .small: return -2
        case .normal: return 0
        case .large: return 2
        case .extraLarge: return 4
        }
    }

    /// Narrowest a dish tile may get. The same width with bigger text wraps every name.
    var tileMinWidth: CGFloat {
        switch self {
        case .small: return 170
        case .normal: return 190
        case .large: return 240
        case .extraLarge: return 300
        }
    }

    /// Lines a dish name gets before it is cut off.
    var nameLines: Int { steps > 0 ? 3 : 2 }
}

private struct RegisterTextSizing: ViewModifier {
    let size: RegisterTextSize
    let cap: Int?
    @Environment(\.dynamicTypeSize) private var system

    func body(content: Content) -> some View {
        content.dynamicTypeSize(stepped)
    }

    private var stepped: DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let here = all.firstIndex(of: system) else { return system }
        let steps = min(size.steps, cap ?? size.steps)
        return all[min(max(here + steps, 0), all.count - 1)]
    }
}

extension View {
    /// `cap` keeps a narrow panel from being pushed past what fits in it.
    func registerTextSize(_ size: RegisterTextSize, cap: Int? = nil) -> some View {
        modifier(RegisterTextSizing(size: size, cap: cap))
    }
}

/// The register: build a ticket, hit Charge, done. Walk-in counter sales, so no
/// 8-serving minimum — two samosas at the counter is a sale, not a catering
/// order. Mirrors the web admin's Register page.
struct POSView: View {
    /// Set on a phone, where there is no rail. It puts Menu in the navigation
    /// bar next to the title — at the bottom it collided with the search field,
    /// which iOS now parks down there too.
    var onMenu: (() -> Void)?
    /// Opens Settings. The rail has a gear for it, but a small unlabeled gear at the
    /// bottom of a column is easy to miss, and the register is where the till lives.
    var onSettings: (() -> Void)?

    @EnvironmentObject var service: SupabaseService
    @ObservedObject private var menu = MenuService.shared

    struct Line: Identifiable {
        let id = UUID()
        let key: String
        var name: String
        var price: Double
        var quantity: Int
    }

    struct Variant: Identifiable, Hashable {
        let key: String
        let chip: String
        let lineName: String
        let price: Double
        let isTray: Bool
        var id: String { key }
    }

    @State private var lines: [Line] = []
    /// The dish whose sizes are being chosen. Sizes live in a sheet, not on the
    /// tile: chips packed into a card are a mis-tap waiting to happen, and here
    /// their .onTapGesture sat inside the card's Button, which SwiftUI often
    /// swallows — so a tap could ring the current size instead of switching.
    @State private var pickerItem: MenuItem?
    @State private var searchText = ""
    @State private var customName = ""
    @State private var customPrice = ""
    /// How many of the custom item, so ten of something is one add. Starts at 1.
    @State private var customQty = "1"
    /// nil = All, "favorites" = the starred chip, otherwise a category name.
    @State private var category: String?
    /// The opening section is chosen once per launch. After that the chips are
    /// yours — tapping All has to stick, not get overridden on the next refresh.
    @State private var didPickOpeningCategory = false
    @State private var showCustomAmount = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    // The same QR screenshots the Payments tab manages
    /// Favourite dish ids, comma separated — the high-runners you tap all day.
    @AppStorage("posFavorites") private var favoritesRaw: String = ""
    /// Starred sections, pinned to the front of the chip row. The row runs off
    /// the screen on a phone, so the sections rung all day should not be a scroll away.
    @AppStorage("posFavoriteCategories") private var favoriteCategoriesRaw: String = ""
    @State private var confirmClear = false

    @AppStorage("venmoQRData") private var venmoQRData: Data = Data()
    @AppStorage("zelleQRData") private var zelleQRData: Data = Data()

    @State private var showCharge = false
    @State private var showEOD = false
    @State private var isScanning = false
    @State private var scanToast: String?
    @State private var method = "cash"
    @State private var tenderedText = ""
    /// Optional customer name for this sale. Blank means "Walk-in".
    @State private var saleName = ""
    /// Paid now, collected later. The sale is saved as "confirmed" rather than "completed".
    @State private var pickUpLater = false
    /// The sale just rung, kept until the next one replaces it. It drives the big
    /// GIVE CHANGE card; whether it was saved is read live from the service.
    @State private var lastSale: LastSale?
    @State private var errorMessage: String?
    /// When the ticket in front of the customer got its first item. Test mode's
    /// stopwatch runs from here to the payment tap.
    @State private var ticketStartedAt: Date?
    /// Seconds from first item to payment for each practice sale this session.
    @State private var testTimes: [Double] = []
    /// Whether the register offers tip buttons at all. Off hides them and adds
    /// nothing to any sale. Switched in Settings, and one tap away on the register.
    @AppStorage("posAskTips") private var askTips = true
    /// How big dish names and prices are drawn. Switched in Settings.
    @AppStorage("posItemTextSize") private var textSize: RegisterTextSize = .normal
    /// The tip chosen for the ticket in front of the customer, in cents.
    @State private var tipCents = 0
    @State private var showOtherTip = false
    @State private var otherTipText = ""

    /// What the counter needs to see after a sale, to settle up with the customer.
    struct LastSale: Equatable {
        let orderNumber: String
        let method: String
        let totalCents: Int
        let changeCents: Int
        /// Practice sales only: how long the customer took to check out.
        var isTest = false
        var seconds: Double? = nil
        /// How much of `totalCents` was a tip, for the line under the change.
        var tipCents = 0
    }

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    // Deep tones for text and fills: the system green and orange are too pale
    // for white-on-colour or large figures read at arm's length in daylight.
    private let deepGreen = Color(red: 0.10, green: 0.50, blue: 0.24)
    private let deepOrange = Color(red: 0.80, green: 0.36, blue: 0.0)
    private let deepRed = Color(red: 0.75, green: 0.10, blue: 0.10)
    private let venmoBlue = Color(red: 0.0, green: 0.45, blue: 0.80)
    private let zellePurple = Color(red: 0.42, green: 0.19, blue: 0.69)
    private let methods = [("cash", "💵 Cash"), ("venmo", "💙 Venmo"), ("zelle", "💜 Zelle")]

    private var subtotal: Double {
        ((lines.reduce(0) { $0 + $1.price * Double($1.quantity) }) * 100).rounded() / 100
    }
    private var tax: Double { ((subtotal * SupabaseService.taxRate) * 100).rounded() / 100 }
    /// The sale before any tip: what the dishes come to, plus tax.
    private var saleBeforeTip: Double { ((subtotal + tax) * 100).rounded() / 100 }
    /// The tip chosen for this ticket. Zero whenever tip asking is switched off, so
    /// turning it off mid-ticket cannot leave a tip behind in the total.
    private var tip: Double { askTips ? Double(tipCents) / 100 : 0 }
    /// What the customer pays. Everything that takes or counts money reads this, so
    /// a tip reaches the exact-cash button, the bills, the change, the QR amount and
    /// the saved sale without each of them having to know about tips.
    private var total: Double { ((saleBeforeTip + tip) * 100).rounded() / 100 }
    private var itemCount: Int { lines.reduce(0) { $0 + $1.quantity } }

    private var tendered: Double? { Double(tenderedText) }
    private var change: Double? {
        guard let tendered else { return nil }
        return ((tendered - total) * 100).rounded() / 100
    }
    private var canCharge: Bool {
        !lines.isEmpty && (method != "cash" || (change ?? -1) >= 0)
    }

    var body: some View {
        NavigationStack {
            // No "done" screen: a sale finishes on the tap that pays for it, and
            // the order panel shows the change until the next customer's first item.
            registerView
            .navigationTitle("Register")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onMenu {
                    // A bare Button, not a Button inside an HStack: iOS 26 wraps
                    // each toolbar item in its own control, and the wrapper took
                    // the tap instead of the button. The pending count rides on
                    // the label so there is still only one tappable thing.
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: onMenu) {
                            Label("Menu", systemImage: "line.3.horizontal")
                                .font(.subheadline.weight(.semibold))
                                .overlay(alignment: .topTrailing) {
                                    if service.pendingCount > 0 {
                                        Text("\(service.pendingCount)")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 4)
                                            .background(Capsule().fill(Color.orange))
                                            .offset(x: 10, y: -8)
                                    }
                                }
                        }
                        .accessibilityLabel("Menu")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 16) {
                        Button { isScanning = true } label: {
                            Image(systemName: "barcode.viewfinder")
                                .foregroundColor(gold)
                        }
                        Button { showEOD = true } label: {
                            Image(systemName: "chart.bar.doc.horizontal")
                                .foregroundColor(gold)
                        }
                    }
                }
            }
            .sheet(isPresented: $showEOD) { endOfDaySheet }
            .fullScreenCover(isPresented: $isScanning) {
                BarcodeScannerView { code in
                    isScanning = false
                    ringUpScanned(code)
                } onCancel: {
                    isScanning = false
                }
            }
            .overlay(alignment: .bottom) {
                if let scanToast {
                    Text(scanToast)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Capsule().fill(Color.green))
                        .padding(.bottom, 90)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .alert("Sale Not Recorded", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unknown error")
            }
            .alert("Tip amount", isPresented: $showOtherTip) {
                TextField("0.00", text: $otherTipText).keyboardType(.decimalPad)
                Button("Add tip") {
                    // Capped so a stray extra zero cannot become a $500 tip.
                    tipCents = min(max(0, SaleMath.cents(Double(otherTipText) ?? 0)), 50_000)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Added to this sale's total.")
            }
            .task {
                menu.loadCachedItems()
                service.loadPendingSales()
                if menu.items.isEmpty { await menu.fetchItems() }
                await service.flushPendingSales()
                openOnStarredSection()
            }
        }
    }

    // MARK: - Register

    private var registerView: some View {
        Group {
            if sizeClass == .compact {
                // No room for a side panel on a phone — the ticket stays a bar.
                VStack(spacing: 0) {
                    dishArea
                    if let sale = lastSale {
                        Group {
                            if lines.isEmpty {
                                lastSaleCard(sale, big: false)
                            } else {
                                lastSaleStrip(sale)
                            }
                        }
                        .padding(.horizontal).padding(.vertical, 8)
                    }
                    chargeBar
                }
            } else {
                HStack(spacing: 0) {
                    dishArea
                    Divider()
                    orderPanel.frame(width: 340)
                }
            }
        }
        // A sale the server refused stays here, pushing the register down rather
        // than covering it, until it has been written down. Test mode's banner
        // rides above it for the same reason: it must not be possible to miss.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                testModeBanner
                failedSaleBanner
            }
        }
        .sheet(isPresented: $showCharge) { chargeSheet }
        // The size list is the same dishes, so it reads at the same size. Capped a
        // notch lower: "Hard Chicken (per 2 pieces)" and a price share a row.
        .sheet(item: $pickerItem) { variantSheet($0).registerTextSize(isPhone ? .normal : textSize, cap: 3) }
        .onChange(of: lines.isEmpty) { _, isEmpty in
            // A customer's clock starts at their first item and is dropped when
            // the ticket empties, whether by payment or by clearing it.
            ticketStartedAt = isEmpty ? nil : Date()
            // A tip belongs to one customer's ticket. It must not carry to the next.
            if isEmpty { tipCents = 0 }
        }
        .onChange(of: service.testMode) { _, on in
            // Each test session starts with a clean set of times.
            if on { testTimes = [] }
        }
    }

    // MARK: - Dish area

    private var dishArea: some View {
        VStack(spacing: 0) {
            categoryChips
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    let shown = splitShown
                    if !shown.starred.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("FAVOURITES", systemImage: "star.fill")
                                .font(.caption).fontWeight(.heavy)
                                .foregroundColor(gold)
                            tileGrid(shown.starred.flatMap(starredEntries))
                        }
                    }
                    if !shown.rest.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if !shown.starred.isEmpty {
                                Text("EVERYTHING ELSE")
                                    .font(.caption).fontWeight(.heavy)
                                    .foregroundColor(.secondary)
                            }
                            tileGrid(shown.rest.map { DishEntry(item: $0, only: nil) })
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 14)
            }
            .background(Color(.systemGroupedBackground))
            .searchable(text: $searchText, prompt: "Search dishes")
        }
    }

    /// One tile on the grid: a whole dish, or a single size of a starred dish.
    private struct DishEntry: Identifiable {
        let item: MenuItem
        let only: Variant?
        var id: String { only.map { "\(item.id):\($0.key)" } ?? item.id.uuidString }
    }

    /// A starred dish with sizes becomes one tile per size, so ringing it is a
    /// single tap. The size picker is for the dishes you ring less often.
    private func starredEntries(_ item: MenuItem) -> [DishEntry] {
        let options = variants(for: item)
        guard options.count > 1 else { return [DishEntry(item: item, only: nil)] }
        return options.map { DishEntry(item: item, only: $0) }
    }

    private func tileGrid(_ entries: [DishEntry]) -> some View {
        LazyVGrid(columns: gridColumns, spacing: isPhone ? 10 : 14) {
            ForEach(entries) { entry in dishTile(entry.item, only: entry.only) }
        }
        // The phone's tiles are fixed squares; they keep the size they were drawn for.
        .registerTextSize(isPhone ? .normal : textSize)
    }

    private var isPhone: Bool { sizeClass == .compact }

    /// Two square tiles across on a phone. `.adaptive(minimum: 190)` resolved to
    /// a single column on a 390pt screen, which is why every card was full width.
    private var gridColumns: [GridItem] {
        isPhone
            ? [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            : [GridItem(.adaptive(minimum: textSize.tileMinWidth), spacing: 14)]
    }

    /// A dropdown, not a row of chips. The chip row needed a long-press to star
    /// a section, and a gesture attached to a Button hands the whole interaction
    /// to the recogniser — taps stopped landing twice running. A Menu has no
    /// custom gesture code to get in the way, and it fits a phone besides.
    private var categoryChips: some View {
        HStack(spacing: 10) {
            Menu {
                Button { category = nil } label: {
                    Label("All", systemImage: category == nil ? "checkmark" : "square.grid.2x2")
                }
                Button { category = "favorites" } label: {
                    Label("Favourites", systemImage: category == "favorites" ? "checkmark" : "star")
                }
                Divider()
                ForEach(orderedCategories) { group in
                    Button {
                        category = group.name
                    } label: {
                        Label(
                            "\(isFavoriteCategory(group.name) ? "★ " : "")\(group.icon) \(group.name)",
                            systemImage: category == group.name ? "checkmark" : ""
                        )
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if currentSectionIsStarred {
                        Image(systemName: "star.fill").font(.caption2).foregroundColor(gold)
                    }
                    Text(currentSectionLabel)
                        .font(.subheadline).fontWeight(.semibold)
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
            }

            // Stars whatever section is showing — the pinning that used to need
            // a long-press on the chip.
            if let name = category, name != "favorites" {
                Button {
                    withAnimation(.spring(duration: 0.25)) { toggleFavoriteCategory(name) }
                } label: {
                    Image(systemName: isFavoriteCategory(name) ? "star.fill" : "star")
                        .font(.subheadline)
                        .foregroundColor(isFavoriteCategory(name) ? gold : .secondary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color(.secondarySystemGroupedBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavoriteCategory(name) ? "Unstar \(name)" : "Star \(name)")
            }

            // The scanner was an unlabeled icon in the corner, and a label that says
            // "scan it at the register" sends people looking for a button that says so.
            Button { isScanning = true } label: {
                Label("Scan label", systemImage: "barcode.viewfinder")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(gold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scan label")

            Spacer()

            offlineBadges

            if let onSettings {
                // Words as well as the gear, for the same reason Scan label has them.
                Button(action: onSettings) {
                    Label("Settings", systemImage: "gearshape.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    /// Two things the counter must be able to see at a glance: whether the
    /// prices came off the disk, and whether any takings have not reached the
    /// server yet.
    @ViewBuilder
    private var offlineBadges: some View {
        // The switch, not just an indicator: on a weak tower every sale would
        // otherwise wait out the timeout before being banked.
        Button {
            Task {
                if service.offlineMode {
                    await service.goOnline()
                } else {
                    service.offlineMode = true
                }
            }
        } label: {
            Label(
                service.offlineMode ? "Offline" : "Online",
                systemImage: service.offlineMode ? "wifi.slash" : "wifi"
            )
            .font(.caption2).fontWeight(.bold)
            .foregroundColor(service.offlineMode ? .white : .secondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(
                Capsule().fill(service.offlineMode ? Color.orange : Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(service.offlineMode
            ? "Offline mode on. Tap to go back online and sync."
            : "Online. Tap to take sales offline.")

        if menu.isFromCache {
            Label("Offline menu", systemImage: "wifi.slash")
                .font(.caption2).fontWeight(.semibold)
                .foregroundColor(.orange)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.orange.opacity(0.14)))
        }
        if !service.waitingToSync.isEmpty {
            Button {
                Task { await service.flushPendingSales() }
            } label: {
                Label("\(service.waitingToSync.count) to sync", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption2).fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(deepOrange))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(service.waitingToSync.count) sales waiting to sync. Tap to retry.")
        }
        // The server refused our login, not the sale: the takings are safe on the
        // device and go the moment this is signed in again.
        if service.sessionNeedsSignIn && !service.pendingSales.isEmpty {
            Button {
                service.requestSignIn()
            } label: {
                Label("Sign in to sync", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.caption2).fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(deepRed))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Signed out. \(service.pendingSales.count) sales are waiting. Tap to sign in and send them.")
        }
    }

    private var currentSectionLabel: String {
        guard let category else { return "All items" }
        if category == "favorites" { return "Favourites" }
        guard let group = menu.categories.first(where: { $0.name == category }) else { return category }
        return "\(group.icon) \(group.name)"
    }

    private var currentSectionIsStarred: Bool {
        guard let category, category != "favorites" else { return false }
        return isFavoriteCategory(category)
    }

    /// Every dish the chips and the search box leave visible.
    private var shownItems: [MenuItem] {
        let all = visibleGroups.flatMap(\.items)
        if category == "favorites" { return all.filter(isFavorite) }
        if let category { return visibleGroups.first { $0.name == category }?.items ?? [] }
        return all
    }

    private var splitShown: (starred: [MenuItem], rest: [MenuItem]) {
        // The Favourites chip is already only favourites — no point splitting it again.
        if category == "favorites" { return (shownItems, []) }
        return split(shownItems)
    }

    // MARK: - Dish tile

    @ViewBuilder
    private func dishTile(_ item: MenuItem, only: Variant? = nil) -> some View {
        // `only` is a starred dish's single size: its own tile, rung in one tap,
        // with its own count. Without it this is the whole dish, and a dish with
        // sizes opens the picker.
        let options = only.map { [$0] } ?? variants(for: item)
        let multi = options.count > 1
        let count = only.map { qty(of: item, key: $0.key) } ?? totalQty(of: item)
        let low = options.map(\.price).min() ?? item.price
        let accent: Color = (!multi && options[0].isTray) ? .purple : gold

        Button {
            if multi {
                pickerItem = item
            } else {
                withAnimation(.spring(duration: 0.25)) { ring(item, options[0]) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(LinearGradient(
                            colors: [gold.opacity(0.28), gold.opacity(0.12)],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .frame(maxWidth: .infinity, maxHeight: isPhone ? .infinity : 74)
                        .frame(height: isPhone ? nil : 74)
                        .overlay(
                            Text(String(item.name.prefix(1)).uppercased())
                                .font(.system(size: isPhone ? 22 : 26, weight: .bold, design: .rounded))
                                .foregroundColor(accent)
                        )
                    Button {
                        toggleFavorite(item)
                    } label: {
                        Image(systemName: isFavorite(item) ? "star.fill" : "star")
                            .font(.caption)
                            .foregroundColor(isFavorite(item) ? gold : Color(.tertiaryLabel))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 10)

                Text(item.name)
                    .font(isPhone ? .caption : .subheadline).fontWeight(.semibold)
                    .foregroundColor(.primary)
                    .lineLimit(isPhone ? 2 : textSize.nameLines)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !item.isAvailable {
                    // Not on the website. Still sellable at the counter.
                    Text("OFF WEBSITE")
                        .font(.caption2).fontWeight(.heavy)
                        .foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary))
                        .padding(.top, 2)
                        .accessibilityLabel("Not on the website")
                }

                if let chip = only?.chip, !chip.isEmpty {
                    // The size is what tells these tiles apart, so at bigger text it
                    // wraps rather than being cut off.
                    Text(chip)
                        .font(.caption).fontWeight(.bold)
                        .foregroundColor(accent)
                        .lineLimit(isPhone || textSize.steps <= 0 ? 1 : 2)
                        .padding(.top, 2)
                }

                if multi {
                    Text("\(options.count) sizes")
                        .font(.caption2).foregroundColor(.secondary)
                        .padding(.top, 2)
                }

                HStack(alignment: .bottom, spacing: 4) {
                    if multi {
                        Text("from").font(.caption2).fontWeight(.semibold)
                            .foregroundColor(.secondary)
                    }
                    Text(String(format: "$%.2f", low))
                        .font(.subheadline).fontWeight(.bold)
                        .foregroundColor(accent)
                    Spacer()
                    if count > 0 {
                        // A circle for one digit; it stretches rather than lets "12"
                        // spill out when the text is big.
                        Text("\(count)")
                            .font(.caption).fontWeight(.heavy).foregroundColor(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 30, minHeight: 30)
                            .background(Capsule().fill(accent))
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(.systemBackground))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.primary))
                    }
                }
                .padding(.top, 8)
            }
            .padding(isPhone ? 8 : 10)
            .modifier(SquareIfPhone(active: isPhone))
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(count > 0 ? accent.opacity(0.6) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Order panel (iPad)

    private var orderPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Current Order")
                .font(.title3).fontWeight(.semibold)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)

            // Its own labelled box, so it is clearly where a customer's name goes.
            // Optional: left blank, the sale is "Walk-in". Works with the one-tap
            // payment buttons too, since it is on the ticket, not the charge sheet.
            VStack(alignment: .leading, spacing: 6) {
                Text("CUSTOMER NAME (OPTIONAL)")
                    .font(.caption2).fontWeight(.bold)
                    .foregroundColor(.secondary)
                HStack(spacing: 8) {
                    Image(systemName: "person.fill")
                        .foregroundColor(.secondary)
                    TextField("Type a name, or leave blank", text: $saleName)
                        .font(.body)
                        .textInputAutocapitalization(.words)
                        .accessibilityLabel("Customer name, optional")
                    if !saleName.isEmpty {
                        Button { saleName = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear customer name")
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color(.separator), lineWidth: 1)
                )
            }
            .padding(.horizontal, 16)

            HStack(spacing: 8) {
                // Paid now, collected later. Toggle it before taking payment.
                Button { pickUpLater.toggle() } label: {
                    Label("Pick up later", systemImage: pickUpLater ? "checkmark.circle.fill" : "bag")
                        .font(.caption).fontWeight(.bold)
                        .foregroundColor(pickUpLater ? .white : .primary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(pickUpLater ? gold : Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityValue(pickUpLater ? "On. Paid now, collected later." : "Off")
                Spacer()
                if !lines.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { clearTicket() }
                    } label: {
                        Label(confirmClear ? "Tap to confirm" : "Clear", systemImage: "trash")
                            .font(.caption2).fontWeight(.semibold)
                            .foregroundColor(confirmClear ? .white : .red)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(confirmClear ? Color.red : Color.red.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            Divider().padding(.vertical, 12)

            if lines.isEmpty {
                Spacer(minLength: 0)
                if let sale = lastSale {
                    // The change stays up, big, until the next customer's first item.
                    lastSaleCard(sale, big: true)
                        .padding(.horizontal, 16)
                } else {
                    Text("Tap items to start an order.")
                        .font(.subheadline).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                if let sale = lastSale {
                    lastSaleStrip(sale)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(lines) { line in ticketRow(line) }
                    }
                    // Follows the setting, but only so far: the panel is 340 wide.
                    .registerTextSize(textSize, cap: 2)
                    .padding(.horizontal, 16)
                }
            }

            customAmountControl

            if !lines.isEmpty {
                VStack(spacing: 8) {
                    Divider()
                    HStack {
                        Text("Subtotal").font(.subheadline).foregroundColor(.secondary)
                        Spacer()
                        Text(String(format: "$%.2f", saleBeforeTip))
                            .font(.subheadline).monospacedDigit()
                    }
                    if tip > 0 {
                        HStack {
                            Text("Tip").font(.subheadline).foregroundColor(.secondary)
                            Spacer()
                            Text(String(format: "$%.2f", tip))
                                .font(.subheadline).monospacedDigit()
                        }
                    }
                    HStack {
                        Text("Total").font(.headline)
                        Spacer()
                        Text(String(format: "$%.2f", total))
                            .font(.headline).fontWeight(.bold).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    if askTips { tipRow }
                    payButtons
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
                .animation(.spring(duration: 0.3), value: total)
            }
        }
        .background(Color(.systemBackground))
        .sensoryFeedback(.impact(weight: .light), trigger: itemCount)
    }

    // MARK: - One-tap payment

    /// Everything that finishes a sale is one tap, right here. Each button takes
    /// the money, clears the ticket and hands the sale to the background — no
    /// payment screen, and nothing to wait for.
    private var payButtons: some View {
        let totalCents = SaleMath.cents(total)
        let bills = SaleMath.quickBills(totalCents: totalCents)
        return VStack(spacing: 8) {
            Button {
                completeSale("cash", tenderedCents: totalCents)
            } label: {
                payLabel("Exact cash \(SaleMath.money(totalCents))", fill: deepGreen, text: .white, font: .title3)
            }
            .buttonStyle(.plain)

            if !bills.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(bills, id: \.self) { bill in
                        Button {
                            completeSale("cash", tenderedCents: bill * 100)
                        } label: {
                            payLabel("$\(bill)", fill: Color(.secondarySystemGroupedBackground),
                                     text: .primary, font: .title3, outline: gold)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cash, \(bill) dollars handed over")
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    completeSale("venmo")
                } label: {
                    payLabel("Venmo paid", fill: venmoBlue, text: .white, font: .body)
                }
                .buttonStyle(.plain)
                Button {
                    completeSale("zelle")
                } label: {
                    payLabel("Zelle paid", fill: zellePurple, text: .white, font: .body)
                }
                .buttonStyle(.plain)
            }

            // The odd amount, and the QR to show a customer, live behind one more
            // tap — they are the exception, not the sale.
            Button {
                showCharge = true
            } label: {
                Text("Other amount · show Venmo/Zelle QR")
                    .font(.footnote).fontWeight(.semibold)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private func payLabel(_ title: String, fill: Color, text: Color, font: Font, outline: Color? = nil) -> some View {
        Text(title)
            .font(font).fontWeight(.bold)
            .foregroundColor(text)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 12).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(outline ?? .clear, lineWidth: outline == nil ? 0 : 2))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Takes the money and finishes the sale on the same tap. The ticket clears at
    /// once and the sale is saved in the background — see `SupabaseService.submitSale`.
    ///
    /// - Parameter tenderedCents: what the customer handed over, for cash. Nil for
    ///   Venmo and Zelle, which are paid to the exact amount.
    private func completeSale(_ payMethod: String, tenderedCents: Int? = nil) {
        // A second tap that lands before the panel redraws finds an empty ticket.
        guard !lines.isEmpty else { return }

        let totalCents = SaleMath.cents(total)
        let changeCents = payMethod == "cash"
            ? SaleMath.changeCents(tenderedCents: tenderedCents ?? totalCents, totalCents: totalCents)
            : 0

        let now = Date()
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "en_US_POSIX")
        timeFmt.dateFormat = "HH:mm"
        let items = lines.map {
            OrderItem(name: $0.name, quantity: $0.quantity, price: $0.price, specialInstructions: nil)
        }

        // Read before the ticket clears: the clock is dropped the moment it empties.
        let testing = service.testMode
        let seconds = testing ? ticketStartedAt.map { now.timeIntervalSince($0) } : nil

        // Optional. Blank keeps the sale as a plain walk-in; it stays out of Orders either way.
        let typedName = saleName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Paid now, collected later: still a paid counter sale, but not yet "completed".
        let orderNumber = service.submitSale(
            customerName: typedName.isEmpty ? "Walk-in" : typedName,
            status: pickUpLater ? "confirmed" : "completed",
            items: items,
            subtotal: subtotal,
            tax: tax,
            total: total,
            pickupDate: dateFmt.string(from: now),
            pickupTime: timeFmt.string(from: now),
            paymentMethod: payMethod,
            tip: tip
        )

        lastSale = LastSale(
            orderNumber: orderNumber,
            method: payMethod,
            totalCents: totalCents,
            changeCents: changeCents,
            isTest: testing,
            seconds: seconds,
            tipCents: SaleMath.cents(tip)
        )
        if let seconds { testTimes.append(seconds) }
        withAnimation(.spring(duration: 0.25)) { lines = [] }
        tipCents = 0
        tenderedText = ""
        saleName = ""
        pickUpLater = false
        method = "cash"
        confirmClear = false
        showCharge = false
    }

    /// The Charge button on the odd-amount screen, for a typed cash amount or a
    /// Venmo/Zelle sale paid off the QR.
    private func chargeFromSheet() {
        let tenderedCents = method == "cash" ? (tendered.map(SaleMath.cents) ?? SaleMath.cents(total)) : nil
        completeSale(method, tenderedCents: tenderedCents)
    }

    // MARK: - After the sale

    private func methodLabel(_ method: String) -> String {
        switch method {
        case "venmo": return "Venmo"
        case "zelle": return "Zelle"
        default: return "Cash"
        }
    }

    private func state(of sale: LastSale) -> SaleState {
        if let state = service.saleStates[sale.orderNumber] { return state }
        // No longer tracked: still on the device means waiting, otherwise it landed.
        return service.pendingSales.contains { $0.id == sale.orderNumber } ? .queued : .saved
    }

    /// GIVE CHANGE in type big enough to read across the counter, or a plain
    /// "Paid" when there is nothing to hand back.
    private func lastSaleCard(_ sale: LastSale, big: Bool) -> some View {
        let giveChange = sale.changeCents > 0
        let tint = giveChange ? deepOrange : deepGreen
        return VStack(spacing: big ? 10 : 4) {
            if giveChange {
                Text("GIVE CHANGE")
                    .font(big ? .title3 : .subheadline).fontWeight(.heavy).tracking(2)
                    .foregroundColor(tint)
                Text(SaleMath.money(sale.changeCents))
                    .font(.system(size: big ? 84 : 54, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .foregroundColor(tint)
                changeBreakdownRow(sale.changeCents, big: big)
            } else {
                Label("Paid", systemImage: "checkmark.circle.fill")
                    .font(.system(size: big ? 44 : 30, weight: .heavy, design: .rounded))
                    .foregroundColor(tint)
            }
            Text("\(methodLabel(sale.method)) · \(SaleMath.money(sale.totalCents))\(sale.tipCents > 0 ? " · includes \(SaleMath.money(sale.tipCents)) tip" : "")")
                .font(.subheadline).fontWeight(.semibold).foregroundColor(.secondary)
            saleStatusLine(sale, compact: false)
            if sale.isTest {
                Label(sale.seconds.map { "TEST SALE · \(secondsText($0)) from first item to paid" } ?? "TEST SALE",
                      systemImage: "stopwatch.fill")
                    .font(.subheadline.weight(.heavy)).foregroundColor(deepOrange)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, big ? 24 : 12).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 20).fill(tint.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(tint.opacity(0.35), lineWidth: 2))
        .accessibilityElement(children: .combine)
    }

    /// How to count the change out: dollars, quarters, dimes, nickels, pennies, in
    /// the same place every time so the eye learns where to look. A denomination
    /// that is not needed keeps its place but fades, so "0 dimes" is still a fact
    /// you can see rather than a gap you have to interpret.
    private func changeBreakdownRow(_ cents: Int, big: Bool) -> some View {
        let b = SaleMath.changeBreakdown(cents: cents)
        let tiles: [(count: Int, one: String, many: String)] = [
            (b.dollars, "dollar", "dollars"),
            (b.quarters, "quarter", "quarters"),
            (b.dimes, "dime", "dimes"),
            (b.nickels, "nickel", "nickels"),
            (b.pennies, "penny", "pennies"),
        ]
        return HStack(spacing: big ? 6 : 4) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                let name = tile.count == 1 ? tile.one : tile.many
                VStack(spacing: 0) {
                    Text("\(tile.count)")
                        .font(.system(size: big ? 34 : 24, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.55).lineLimit(1)
                    Text(name)
                        .font(big ? .caption : .caption2).fontWeight(.semibold)
                        .minimumScaleFactor(0.7).lineLimit(1)
                }
                .foregroundColor(tile.count > 0 ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, big ? 8 : 5)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.systemBackground)))
                .opacity(tile.count > 0 ? 1 : 0.35)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(tile.count) \(name)")
            }
        }
    }

    /// Once the next customer's first item is on the ticket the big card gives way
    /// to this: the change is still there to check, but out of the way.
    private func lastSaleStrip(_ sale: LastSale) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Last sale \(SaleMath.money(sale.totalCents))")
                    .font(.caption.weight(.semibold))
                if sale.changeCents > 0 {
                    Text("change \(SaleMath.money(sale.changeCents))")
                        .font(.caption.weight(.bold)).foregroundColor(deepOrange)
                    Text(SaleMath.changeBreakdown(cents: sale.changeCents).spoken)
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 4)
            saleStatusLine(sale, compact: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemGroupedBackground)))
    }

    @ViewBuilder
    private func saleStatusLine(_ sale: LastSale, compact: Bool) -> some View {
        switch state(of: sale) {
        case .saving:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Saving…")
            }
            .font(.caption).foregroundColor(.secondary)
        case .saved:
            Label(compact ? "#\(sale.orderNumber) ✓" : "Saved · #\(sale.orderNumber)",
                  systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundColor(deepGreen)
        case .queued:
            // Signed out is not "no signal": telling the cashier to chase Wi-Fi
            // would waste the one minute they have.
            let signedOut = service.sessionNeedsSignIn
            Label(compact ? "Saved on device"
                          : (signedOut ? "Signed out: saved on this device, sends after you sign in"
                                       : "No signal: saved on this device, sends when back online"),
                  systemImage: signedOut ? "person.crop.circle.badge.exclamationmark" : "wifi.slash")
                .font(.caption).foregroundColor(deepOrange)
                .multilineTextAlignment(.center)
        case .failed:
            Label(compact ? "NOT SAVED" : "Did not save. Write it down",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.bold)).foregroundColor(deepRed)
        }
    }

    // MARK: - Tips

    private static let tipPresets = [100, 200, 500]

    /// "Add a tip?" with a few buttons, between the total and the pay buttons.
    /// Ignoring them costs no taps: with none chosen the sale rings up exactly as
    /// it did before they existed. Tapping the chosen amount again takes it off.
    private var tipRow: some View {
        let custom = tipCents != 0 && !Self.tipPresets.contains(tipCents)
        return VStack(spacing: 6) {
            HStack {
                Text("Add a tip?")
                    .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
                Spacer()
                Button {
                    askTips = false
                    tipCents = 0
                } label: {
                    Text("Hide tips").font(.caption).foregroundColor(.secondary)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Turn off tip buttons")
            }
            HStack(spacing: 8) {
                ForEach(Self.tipPresets, id: \.self) { cents in
                    tipChip(SaleMath.money(cents).replacingOccurrences(of: ".00", with: ""),
                            selected: tipCents == cents) {
                        tipCents = tipCents == cents ? 0 : cents
                    }
                }
                tipChip(custom ? SaleMath.money(tipCents) : "Other", selected: custom) {
                    otherTipText = ""
                    showOtherTip = true
                }
            }
        }
    }

    private func tipChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(selected ? .black : .primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? gold : Color(.secondarySystemGroupedBackground)))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(gold, lineWidth: selected ? 0 : 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected ? "\(title) tip, chosen" : "\(title) tip")
    }

    // MARK: - Test mode

    private func secondsText(_ seconds: Double) -> String { String(format: "%.1fs", seconds) }

    /// Last, typical (the middle value, so one slow customer does not skew it)
    /// and best of the practice sales so far.
    private var testTimingSummary: String {
        guard let last = testTimes.last else {
            return "Ring a sale to time it: first item to payment."
        }
        let sorted = testTimes.sorted()
        let mid = sorted.count / 2
        let typical = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
        let n = testTimes.count
        return "Last \(secondsText(last)) · Typical \(secondsText(typical)) · Best \(secondsText(sorted[0])) · \(n) sale\(n == 1 ? "" : "s")"
    }

    /// Loud on purpose. A till left in test mode drops real takings out of the
    /// day's totals, so the banner cannot be small, and one tap turns it off.
    @ViewBuilder
    private var testModeBanner: some View {
        if service.testMode {
            HStack(spacing: 12) {
                Image(systemName: "stopwatch.fill").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("TEST MODE · these sales are not counted")
                        .font(.subheadline.weight(.heavy))
                    Text(testTimingSummary)
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                Button {
                    service.testMode = false
                } label: {
                    Text("Exit test mode")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(deepOrange)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(deepOrange)
            .accessibilityElement(children: .contain)
        }
    }

    /// Stays until dismissed: a sale the server refused is money in the till with
    /// no record, and a toast that fades is how it gets forgotten.
    @ViewBuilder
    private var failedSaleBanner: some View {
        if let failed = service.failedSales.first {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sale did not save. Write it down").font(.headline)
                    Text("\(SaleMath.money(SaleMath.cents(failed.sale.total))) · \(methodLabel(failed.sale.payment_method)) · \(failed.sale.pickup_time) · \(itemSummary(failed.sale))")
                        .font(.subheadline)
                    Text(failed.reason)
                        .font(.caption).lineLimit(2).opacity(0.9)
                    if service.failedSales.count > 1 {
                        Text("+ \(service.failedSales.count - 1) more did not save")
                            .font(.caption.weight(.bold))
                    }
                }
                Spacer(minLength: 8)
                Button {
                    service.dismissFailedSale(failed.id)
                } label: {
                    Text("Written down")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(deepRed)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
            .foregroundColor(.white)
            .padding(14)
            .background(deepRed)
            .accessibilityElement(children: .contain)
        }
    }

    private func itemSummary(_ sale: SupabaseService.QueuedSale) -> String {
        sale.items.map { "\($0.quantity ?? 1)× \($0.name)" }.joined(separator: ", ")
    }

    @ViewBuilder
    private func ticketRow(_ line: Line) -> some View {
        if textSize.steps > 0 {
            // Bigger text gives the name a line of its own. Squeezed between the
            // stepper and the total it was cut to "Chicken Yellow Cur…".
            VStack(alignment: .leading, spacing: 4) {
                Text(line.name).font(.subheadline).lineLimit(3)
                HStack(spacing: 10) {
                    ticketUnitPrice(line)
                    Spacer()
                    ticketStepper(line)
                    ticketLineTotal(line)
                }
            }
        } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name).font(.subheadline).lineLimit(2)
                    ticketUnitPrice(line)
                }
                Spacer()
                ticketStepper(line)
                ticketLineTotal(line)
            }
        }
    }

    private func ticketUnitPrice(_ line: Line) -> some View {
        Text(String(format: "$%.2f", line.price))
            .font(.caption2).foregroundColor(.secondary)
    }

    private func ticketStepper(_ line: Line) -> some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.spring(duration: 0.2)) { bump(line, by: -1) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.title3).foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            // Never wraps: "11" was splitting into two stacked digits when the
            // name and the total used up the row.
            Text("\(line.quantity)")
                .font(.subheadline).fontWeight(.semibold).monospacedDigit()
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 18)
            Button {
                withAnimation(.spring(duration: 0.2)) { bump(line, by: 1) }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title3).foregroundColor(gold)
            }
            .buttonStyle(.plain)
        }
    }

    private func ticketLineTotal(_ line: Line) -> some View {
        Text(String(format: "$%.2f", line.price * Double(line.quantity)))
            .font(.subheadline).fontWeight(.semibold).monospacedDigit()
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 62, alignment: .trailing)
    }

    private func bump(_ line: Line, by delta: Int) {
        guard let idx = lines.firstIndex(where: { $0.id == line.id }) else { return }
        lines[idx].quantity += delta
        if lines[idx].quantity <= 0 { lines.remove(at: idx) }
    }

    @ViewBuilder
    private var customAmountControl: some View {
        if showCustomAmount {
            VStack(spacing: 8) {
                // Labels sit above the fields: the Qty box holds "1", which says
                // nothing about what it is.
                HStack(alignment: .bottom, spacing: 8) {
                    customAmountField("Name") {
                        TextField("e.g. Setup fee", text: $customName)
                            .textFieldStyle(.roundedBorder)
                    }
                    customAmountField("Qty") {
                        TextField("Qty", text: $customQty)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.center)
                            .accessibilityLabel("Quantity")
                    }
                    .frame(width: 52)
                    customAmountField("Price") {
                        TextField("$", text: $customPrice)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numbersAndPunctuation)
                    }
                    .frame(width: 76)
                    Button(action: addCustomAmount) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundColor(canAddCustomAmount ? gold : Color(.tertiaryLabel))
                            // The icon stays small so the Name box keeps its width, but a
                            // fingertip gets a target bigger than the glyph.
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAddCustomAmount)
                    .accessibilityLabel("Add custom amount")
                }
                Button("Cancel") {
                    showCustomAmount = false
                    customName = ""; customPrice = ""; customQty = "1"
                }
                .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        } else {
            Button { showCustomAmount = true } label: {
                Text("+ Custom amount")
                    .font(.subheadline).foregroundColor(gold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    private func customAmountField<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundColor(.secondary)
            content()
        }
    }

    /// A whole number, 1 or more. "", "0", "2.5" and "-1" are not.
    private var customQtyValue: Int? {
        guard let n = Int(customQty.trimmingCharacters(in: .whitespaces)), n >= 1 else { return nil }
        return n
    }

    /// The price rule is the one the Register has always had: any number, so a
    /// negative amount still works as a discount. Add only wakes up with a name, a
    /// price and a quantity of 1 or more.
    private var canAddCustomAmount: Bool {
        guard let price = Double(customPrice), price.isFinite else { return false }
        return !customName.trimmingCharacters(in: .whitespaces).isEmpty && customQtyValue != nil
    }

    private func addCustomAmount() {
        guard canAddCustomAmount, let price = Double(customPrice), let count = customQtyValue else { return }
        lines.append(Line(key: "custom-\(UUID().uuidString)",
                          name: customName.trimmingCharacters(in: .whitespaces),
                          price: (price * 100).rounded() / 100,
                          quantity: count))
        customName = ""; customPrice = ""; customQty = "1"
        showCustomAmount = false
    }

    private var visibleGroups: [MenuService.CategoryGroup] {
        menu.categories.compactMap { group in
            let items = group.items.filter {
                // The counter's own switch. Website visibility is separate: the website
                // only lists available dishes, so a dish off there never reaches online customers.
                $0.onRegister && (searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText))
            }
            guard !items.isEmpty else { return nil }
            var g = group
            g.items = items
            return g
        }
    }

    private var favoriteCategories: Set<String> {
        Set(favoriteCategoriesRaw.split(separator: "\u{1F}").map(String.init))
    }

    private func isFavoriteCategory(_ name: String) -> Bool {
        favoriteCategories.contains(name)
    }

    private func toggleFavoriteCategory(_ name: String) {
        var next = favoriteCategories
        if next.contains(name) { next.remove(name) } else { next.insert(name) }
        // Unit separator, not a comma: "Entrées & Curries" is a section name and
        // commas are fair game inside one.
        favoriteCategoriesRaw = next.sorted().joined(separator: "\u{1F}")
    }

    /// Open on a starred section instead of All: the section you star is the one
    /// you ring from all day, and All means scrolling past everything else first.
    /// With more than one starred, the earliest in menu order wins.
    private func openOnStarredSection() {
        guard !didPickOpeningCategory else { return }
        // The menu arrives asynchronously; without it there is nothing to match.
        guard !menu.categories.isEmpty else { return }
        didPickOpeningCategory = true
        guard category == nil,
              let opening = orderedCategories.first(where: { isFavoriteCategory($0.name) })
        else { return }
        category = opening.name
    }

    /// Starred sections first, otherwise the menu's own order.
    private var orderedCategories: [MenuService.CategoryGroup] {
        let favs = favoriteCategories
        return menu.categories.sorted { a, b in
            let aFav = favs.contains(a.name), bFav = favs.contains(b.name)
            if aFav != bFav { return aFav }
            return false
        }
    }

    private var favorites: Set<String> {
        Set(favoritesRaw.split(separator: ",").map(String.init))
    }

    private func isFavorite(_ item: MenuItem) -> Bool {
        favorites.contains(item.id.uuidString)
    }

    private func toggleFavorite(_ item: MenuItem) {
        var next = favorites
        let key = item.id.uuidString
        if next.contains(key) { next.remove(key) } else { next.insert(key) }
        favoritesRaw = next.sorted().joined(separator: ",")
    }

    /// Starred dishes ride at the top of whatever is on screen.
    private func split(_ items: [MenuItem]) -> (starred: [MenuItem], rest: [MenuItem]) {
        (items.filter(isFavorite), items.filter { !isFavorite($0) })
    }

    /// Two taps rather than a blocking confirm — a modal stalls the register.
    private func clearTicket() {
        guard !lines.isEmpty else { return }
        if !confirmClear {
            confirmClear = true
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                confirmClear = false
            }
            return
        }
        lines = []
        saleName = ""
        pickUpLater = false
        confirmClear = false
    }

    private func variants(for item: MenuItem) -> [Variant] {
        var out: [Variant] = []
        for opt in item.options ?? [] {
            out.append(Variant(key: "opt:\(opt.name)", chip: opt.name,
                               lineName: "\(item.name) - \(opt.name)", price: opt.price,
                               isTray: "\(opt.name) \(item.name)".localizedCaseInsensitiveContains("tray")))
        }
        for tray in item.trayOptions ?? [] {
            out.append(Variant(key: "tray:\(tray.name):\(tray.label)",
                               chip: tray.name == item.name ? tray.label : tray.name,
                               lineName: "\(tray.name) (\(tray.label))", price: tray.price, isTray: true))
        }
        if out.isEmpty {
            out.append(Variant(key: "base", chip: "", lineName: item.name, price: item.price,
                               isTray: item.name.localizedCaseInsensitiveContains("tray")))
        }
        return out
    }

    /// How many of this dish are on the ticket, whatever size — one number per tile.
    private func totalQty(of item: MenuItem) -> Int {
        lines.filter { $0.key.hasPrefix("\(item.id):") }.reduce(0) { $0 + $1.quantity }
    }

    private func qty(of item: MenuItem, key: String) -> Int {
        lines.first { $0.key == "\(item.id):\(key)" }?.quantity ?? 0
    }

    private func ring(_ item: MenuItem, _ variant: Variant) {
        let key = "\(item.id):\(variant.key)"
        if let idx = lines.firstIndex(where: { $0.key == key }) {
            lines[idx].quantity += 1
        } else {
            lines.append(Line(key: key, name: variant.lineName, price: variant.price, quantity: 1))
        }
    }

    @ViewBuilder
    private func dishCard(_ item: MenuItem) -> some View {
        let options = variants(for: item)
        let multi = options.count > 1
        let count = totalQty(of: item)
        let low = options.map(\.price).min() ?? item.price
        let accent: Color = (!multi && options[0].isTray) ? .purple : gold

        Button {
            if multi {
                pickerItem = item
            } else {
                withAnimation(.spring(duration: 0.25)) { ring(item, options[0]) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button {
                        toggleFavorite(item)
                    } label: {
                        Image(systemName: isFavorite(item) ? "star.fill" : "star")
                            .font(.caption)
                            .foregroundColor(isFavorite(item) ? gold : Color(.tertiaryLabel))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Text(item.name).font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(.primary)
                    Spacer()
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption).fontWeight(.heavy).foregroundColor(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(Circle().fill(accent))
                    }
                    HStack(spacing: 2) {
                        if multi {
                            Text("from").font(.caption2).fontWeight(.semibold)
                                .foregroundColor(.secondary)
                        }
                        Text(String(format: "$%.2f", low))
                            .font(.subheadline).fontWeight(.bold).foregroundColor(accent)
                    }
                }
                if multi {
                    Text("\(options.count) sizes")
                        .font(.caption2).fontWeight(.medium).foregroundColor(.secondary)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(count > 0 ? accent.opacity(0.6) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    /// Full-width rows, 64pt tall — impossible to mis-hit, and it stays up so a
    /// mela run of eight chicken biryani is eight taps rather than eight reopens.
    private func variantSheet(_ item: MenuItem) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(variants(for: item)) { opt in
                        let count = qty(of: item, key: opt.key)
                        // Tapping the row rings it and closes: one dish, one
                        // tap, back to the grid. The circle rings without
                        // closing, so a mela run of eight is eight taps in
                        // place rather than eight reopens.
                        Button {
                            withAnimation(.spring(duration: 0.2)) { ring(item, opt) }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            pickerItem = nil
                        } label: {
                            HStack(spacing: 12) {
                                Text(opt.chip.isEmpty ? item.name : opt.chip)
                                    .font(.body).fontWeight(.semibold)
                                    .foregroundColor(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text(String(format: "$%.2f", opt.price))
                                    .font(.title3).fontWeight(.bold)
                                    .foregroundColor(opt.isTray ? .purple : .primary)
                                Button {
                                    withAnimation(.spring(duration: 0.2)) { ring(item, opt) }
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Group {
                                        if count > 0 {
                                            // Shrinks to stay inside the 34pt circle.
                                            Text("\(count)").font(.subheadline).fontWeight(.heavy)
                                                .lineLimit(1).minimumScaleFactor(0.6)
                                                .frame(width: 30)
                                        } else {
                                            Image(systemName: "plus").font(.subheadline.bold())
                                        }
                                    }
                                    .foregroundColor(.white)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(Color.primary).frame(width: 34, height: 34))
                                    .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14)
                                .fill(count > 0 ? gold.opacity(0.14) : Color(.secondarySystemGroupedBackground)))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(count > 0 ? gold : Color(.separator),
                                              lineWidth: count > 0 ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                Text("Tap to add  ·  + to keep adding")
                    .font(.caption2).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color(.systemGroupedBackground))
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { pickerItem = nil }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var chargeBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("\(itemCount) item\(itemCount == 1 ? "" : "s")")
                        .font(.caption).foregroundColor(.secondary)
                    if !lines.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) { clearTicket() }
                        } label: {
                            Label(confirmClear ? "Tap to confirm" : "Clear", systemImage: "trash")
                                .font(.caption2).fontWeight(.semibold)
                                .foregroundColor(confirmClear ? .white : .red)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(confirmClear ? Color.red : Color.red.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(String(format: "$%.2f", total))
                    .font(.title2).fontWeight(.heavy).foregroundColor(gold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .animation(.spring(duration: 0.3), value: total)
            Spacer()
            Button { showCharge = true } label: {
                Text(String(format: "Charge $%.2f", total))
                    .fontWeight(.bold).foregroundColor(.white)
                    .padding(.horizontal, 22).padding(.vertical, 13)
                    .background(Capsule().fill(lines.isEmpty ? Color(.tertiaryLabel) : Color.green))
            }
            .buttonStyle(.plain)
            .disabled(lines.isEmpty)
        }
        .padding(.horizontal).padding(.vertical, 12)
        .background(.regularMaterial)
        .sensoryFeedback(.impact(weight: .light), trigger: itemCount)
    }

    // MARK: - Charge sheet

    private var chargeSheet: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(lines) { line in
                        HStack {
                            Text("\(line.quantity)× \(line.name)").font(.subheadline)
                            Spacer()
                            Text(String(format: "$%.2f", line.price * Double(line.quantity)))
                                .font(.subheadline).monospacedDigit()
                        }
                    }
                    HStack {
                        Text("Total").fontWeight(.bold)
                        Spacer()
                        Text(String(format: "$%.2f", total))
                            .fontWeight(.heavy).foregroundColor(gold).monospacedDigit()
                    }
                }

                Section("PAYMENT METHOD") {
                    Picker("Method", selection: $method) {
                        ForEach(methods, id: \.0) { id, label in Text(label).tag(id) }
                    }
                    .pickerStyle(.segmented)
                }

                if method != "cash" {
                    Section {
                        if let image = qrImage(for: method) {
                            VStack(spacing: 8) {
                                Text("CUSTOMER SCANS TO PAY \(String(format: "$%.2f", total))")
                                    .font(.caption2).fontWeight(.bold).foregroundColor(.secondary)
                                Image(uiImage: image)
                                    .resizable().scaledToFit()
                                    .frame(maxWidth: 260)
                                    .cornerRadius(12)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        } else {
                            Label("No \(method) QR yet — add it in the Payments tab",
                                  systemImage: "qrcode")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                if method == "cash" {
                    Section("CASH RECEIVED") {
                        TextField("0.00", text: $tenderedText)
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button("Exact") { tenderedText = String(format: "%.2f", total) }
                                ForEach(SaleMath.quickBills(totalCents: SaleMath.cents(total)), id: \.self) { bill in
                                    Button("$\(bill)") {
                                        tenderedText = String(format: "%.2f", Double(bill))
                                    }
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                        if let change {
                            HStack {
                                Text(change >= 0 ? "Change" : "Short by").fontWeight(.bold)
                                Spacer()
                                Text(String(format: "$%.2f", abs(change)))
                                    .fontWeight(.heavy).monospacedDigit()
                                    .foregroundColor(change >= 0 ? .orange : .red)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        chargeFromSheet()
                    } label: {
                        HStack {
                            Spacer()
                            Text(String(format: "Charge $%.2f · %@", total, method)).fontWeight(.bold)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(canCharge ? Color.green : Color(.tertiaryLabel))
                    .foregroundColor(.white)
                    .disabled(!canCharge)
                }
            }
            .navigationTitle("Charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { showCharge = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func qrImage(for method: String) -> UIImage? {
        let data = method == "venmo" ? venmoQRData : zelleQRData
        return data.isEmpty ? nil : UIImage(data: data)
    }

    // MARK: - End of day

    private var endOfDaySheet: some View {
        let todays = todaysOrders()
        let paid = todays.filter { $0.paymentStatus == "paid" }
        let unpaid = todays.filter { $0.paymentStatus != "paid" && $0.status != "cancelled" }
        func sum(_ list: [Order]) -> Double {
            ((list.reduce(0) { $0 + $1.total }) * 100).rounded() / 100
        }
        func byMethod(_ m: String) -> [Order] {
            paid.filter { ($0.paymentMethod ?? "cash") == m }
        }

        // Sales still on the device are money in the box. Leaving them out of
        // the headline would have the cash drawer disagree with the report.
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let pending = service.pendingSales.filter { $0.rungAt >= startOfDay && $0.is_test != true }
        let pendingTotal = ((pending.reduce(0) { $0 + $1.total }) * 100).rounded() / 100
        // Tips are inside the totals, because they are in the cash box. Shown apart
        // so they can be told from sales.
        let tipsTotal = (((paid.reduce(0) { $0 + ($1.tip ?? 0) }) + (pending.reduce(0) { $0 + ($1.tip ?? 0) })) * 100).rounded() / 100

        return NavigationStack {
            List {
                Section {
                    VStack(spacing: 4) {
                        Text("COLLECTED TODAY")
                            .font(.caption2).fontWeight(.bold).foregroundColor(gold)
                        Text(String(format: "$%.2f", sum(paid) + pendingTotal))
                            .font(.system(size: 42, weight: .black))
                            .foregroundColor(gold).monospacedDigit()
                        Text("\(paid.count + pending.count) paid order\(paid.count + pending.count == 1 ? "" : "s")")
                            .font(.caption).foregroundColor(.secondary)
                        if tipsTotal > 0 {
                            Text("includes \(String(format: "$%.2f", tipsTotal)) in tips")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                if !pending.isEmpty {
                    Section {
                        HStack {
                            Label("\(pending.count) not yet synced", systemImage: "wifi.slash")
                                .font(.subheadline).foregroundColor(.orange)
                            Spacer()
                            Text(String(format: "$%.2f", pendingTotal))
                                .font(.subheadline).fontWeight(.semibold)
                                .foregroundColor(.orange).monospacedDigit()
                        }
                        Button {
                            Task { await service.flushPendingSales() }
                        } label: {
                            Label("Retry now", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline)
                        }
                    } header: {
                        Text("ON THIS DEVICE")
                    } footer: {
                        Text("Counted in the total above. They reach the server when there is signal, and the by-method breakdown below excludes them until then.")
                    }
                }

                Section("BY METHOD") {
                    ForEach(["cash", "venmo", "zelle"], id: \.self) { m in
                        let list = byMethod(m)
                        HStack {
                            Text("\(m == "cash" ? "💵" : m == "venmo" ? "💙" : "💜") \(m.capitalized)")
                            Text("· \(list.count)").foregroundColor(.secondary)
                            Spacer()
                            Text(String(format: "$%.2f", sum(list)))
                                .fontWeight(.bold).monospacedDigit()
                        }
                    }
                }

                if !unpaid.isEmpty {
                    Section {
                        HStack {
                            Text("Still owed (\(unpaid.count) unpaid)")
                                .foregroundColor(.orange)
                            Spacer()
                            Text(String(format: "$%.2f", sum(unpaid)))
                                .fontWeight(.bold).foregroundColor(.orange).monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("End of Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showEOD = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Orders created today, test orders excluded.
    private func todaysOrders() -> [Order] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return service.orders.filter { order in
            guard order.isTest != true else { return false }
            let created = iso.date(from: order.createdAt) ?? isoPlain.date(from: order.createdAt)
            guard let created else { return false }
            return created >= startOfDay
        }
    }

    /// Reads a label printed for a stall: "OK|<name>|<price>". Sticking a label
    /// on each box at a mela turns it into a price tag — scan to ring it up.
    private func ringUpScanned(_ code: String) {
        let parts = code.components(separatedBy: "|")
        guard parts.count >= 3, parts[0] == "OK", let price = Double(parts[2]) else {
            flashScan("Not one of our labels")
            return
        }
        let name = parts[1]
        let key = "scan:\(name):\(price)"
        withAnimation(.spring(duration: 0.25)) {
            if let idx = lines.firstIndex(where: { $0.key == key }) {
                lines[idx].quantity += 1
            } else {
                lines.append(Line(key: key, name: name, price: price, quantity: 1))
            }
        }
        flashScan("+1 \(name)")
    }

    private func flashScan(_ message: String) {
        withAnimation { scanToast = message }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation { scanToast = nil }
        }
    }
}

/// Applies the square shape or doesn't — `.aspectRatio(nil, contentMode: .fit)`
/// is not a no-op. nil means "keep this view's own aspect ratio and fit it into
/// the proposal", so passing nil on iPad sized every tile to its text instead of
/// to its grid cell, leaving ragged widths and gaps.
private struct SquareIfPhone: ViewModifier {
    let active: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content.aspectRatio(1, contentMode: .fit)
        } else {
            content
        }
    }
}
