import SwiftUI

/// Counter sales, kept out of Orders.
///
/// A walk-in is finished the moment it is rung up — nothing to confirm, prepare
/// or hand over — so it only cluttered a queue that exists to track work in
/// progress. This is a log: what was sold, when, for how much.
struct WalkInsView: View {
    @EnvironmentObject var service: SupabaseService

    @State private var search = ""
    @State private var showAll = false
    /// The day the list shows when not on All. Starts at today.
    @State private var day = Date()

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var walkIns: [Order] {
        service.orders.filter { $0.isWalkIn && $0.isTest != true }
    }

    private var shown: [Order] {
        let base = showAll
            ? walkIns
            : walkIns.filter { Calendar.current.isDate(parseCreated($0) ?? .distantPast, inSameDayAs: day) }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { order in
            order.orderNumber.lowercased().contains(q)
                || order.items.contains { ($0.name ?? "").lowercased().contains(q) }
        }
    }

    private var takings: Double { shown.reduce(0) { $0 + $1.total } }

    /// "all time", "today", or the chosen day, e.g. "on 18 Dec".
    private var periodLabel: String {
        if showAll { return "all time" }
        if Calendar.current.isDateInToday(day) { return "today" }
        return "on " + day.formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "$%.2f", takings))
                                .font(.system(size: 30, weight: .heavy, design: .rounded))
                                .foregroundColor(gold).monospacedDigit()
                            Text("\(shown.count) sale\(shown.count == 1 ? "" : "s") \(periodLabel)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        // Pick any day. Hidden on All, which shows every day at once.
                        if !showAll {
                            DatePicker("Day", selection: $day, displayedComponents: .date)
                                .labelsHidden()
                                .accessibilityLabel("Choose a day")
                        }
                        Picker("", selection: $showAll) {
                            Text("Day").tag(false)
                            Text("All").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }
                    .padding(.vertical, 4)
                }

                if shown.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "storefront")
                                .font(.system(size: 36))
                                .foregroundColor(.secondary.opacity(0.4))
                            Text(showAll ? "No counter sales yet." : "No counter sales \(periodLabel).")
                                .font(.subheadline).foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                } else {
                    Section {
                        ForEach(shown) { order in
                            NavigationLink {
                                OrderDetailView(order: order).environmentObject(service)
                            } label: {
                                row(order)
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Order # or dish")
            .navigationTitle("Walk-ins")
            .adminNavButtons()
            .refreshable { await service.fetchOrders() }
            .task { if service.orders.isEmpty { await service.fetchOrders() } }
        }
    }

    @ViewBuilder
    private func row(_ order: Order) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    // The customer's name, when one was typed. "Walk-in" is the default, so it is not repeated.
                    if !order.customerName.isEmpty, order.customerName != "Walk-in" {
                        Text(order.customerName)
                            .font(.body).fontWeight(.semibold)
                    }
                    Text("#\(order.orderNumber)")
                        .font(.body).fontWeight(.medium)
                        .foregroundColor(.secondary)
                    Text(methodLabel(order.paymentMethod))
                        .font(.caption2).foregroundColor(.secondary)
                    if order.status == "confirmed" {
                        // Paid now, collected later. Turns into "completed" once handed over.
                        Label("Pick up later", systemImage: "bag")
                            .font(.caption2).fontWeight(.bold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(gold))
                    }
                }
                Text("\(placedLabel(order)) · \(order.items.count) item\(order.items.count == 1 ? "" : "s")")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Text(String(format: "$%.2f", order.total))
                .font(.body).fontWeight(.semibold).monospacedDigit()
        }
    }

    private func methodLabel(_ method: String?) -> String {
        switch method {
        case "cash": return "💵 Cash"
        case "venmo": return "💙 Venmo"
        case "zelle": return "💜 Zelle"
        default: return method ?? ""
        }
    }

    /// created_at arrives with or without fractional seconds depending on the
    /// row, so both formats are tried before giving up.
    private func parseCreated(_ order: Order) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: order.createdAt)
            ?? ISO8601DateFormatter().date(from: order.createdAt)
    }

    private func placedLabel(_ order: Order) -> String {
        guard let date = parseCreated(order) else { return "" }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
