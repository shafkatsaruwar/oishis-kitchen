import SwiftUI

struct CalendarView: View {
    @EnvironmentObject var service: SupabaseService

    @State private var displayedMonth = Date()
    @State private var selectedDate = Date()

    private let columns = Array(repeating: GridItem(.flexible()), count: 7)
    private let weekdays = ["S", "M", "T", "W", "T", "F", "S"]
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    // MARK: - Computed

    private var ordersForSelected: [Order] {
        let key = dayKey(selectedDate)
        return service.orders.filter { order in
            guard order.isTest != true,
                  let d = order.pickupDate,
                  let parsed = parseDate(d) else { return false }
            return dayKey(parsed) == key
        }
        .sorted { ($0.pickupTime ?? "") < ($1.pickupTime ?? "") }
    }

    private var orderDateKeys: Set<String> {
        Set(service.orders.compactMap { order -> String? in
            guard order.isTest != true, let d = order.pickupDate, let parsed = parseDate(d) else { return nil }
            return dayKey(parsed)
        })
    }

    private var daysInGrid: [Date?] {
        let cal = Calendar.current
        guard let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: displayedMonth)),
              let range = cal.range(of: .day, in: .month, for: monthStart) else { return [] }

        let firstWeekday = cal.component(.weekday, from: monthStart) - 1
        var days: [Date?] = Array(repeating: nil, count: firstWeekday)
        for day in range {
            days.append(cal.date(byAdding: .day, value: day - 1, to: monthStart))
        }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private var monthTitle: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMMM yyyy"
        return fmt.string(from: displayedMonth)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    calendarHeader
                    weekdayRow
                    calendarGrid
                    Divider().padding(.top, 8)
                    ordersSection
                }
            }
            .navigationTitle("Calendar")
            .adminNavButtons()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Today") {
                        withAnimation {
                            selectedDate = Date()
                            displayedMonth = Date()
                        }
                    }
                    .font(.subheadline)
                }
            }
            .task { await service.fetchOrders() }
            .refreshable { await service.fetchOrders() }
        }
    }

    // MARK: - Subviews

    private var calendarHeader: some View {
        HStack {
            Button {
                withAnimation { displayedMonth = offsetMonth(by: -1) }
            } label: {
                Image(systemName: "chevron.left")
                    .foregroundColor(gold)
                    .padding(8)
            }

            Spacer()
            Text(monthTitle)
                .font(.headline)
                .fontWeight(.semibold)
            Spacer()

            Button {
                withAnimation { displayedMonth = offsetMonth(by: 1) }
            } label: {
                Image(systemName: "chevron.right")
                    .foregroundColor(gold)
                    .padding(8)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var weekdayRow: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(weekdays, id: \.self) { day in
                Text(day)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private var calendarGrid: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(daysInGrid.enumerated()), id: \.offset) { _, date in
                if let date {
                    dayCell(date)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func dayCell(_ date: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(date)
        let isSelected = cal.isDate(date, inSameDayAs: selectedDate)
        let hasOrders = orderDateKeys.contains(dayKey(date))
        let orderCount = service.orders.filter { o in
            guard o.isTest != true, let d = o.pickupDate, let p = parseDate(d) else { return false }
            return cal.isDate(p, inSameDayAs: date)
        }.count

        Button {
            withAnimation(.easeInOut(duration: 0.15)) { selectedDate = date }
        } label: {
            VStack(spacing: 2) {
                Text("\(cal.component(.day, from: date))")
                    .font(.system(size: 15, weight: isToday || isSelected ? .bold : .regular))
                    .foregroundColor(
                        isSelected ? .white :
                        isToday ? gold :
                        .primary
                    )
                    .frame(width: 32, height: 32)
                    .background(
                        Circle().fill(
                            isSelected ? gold :
                            isToday ? gold.opacity(0.15) :
                            Color.clear
                        )
                    )

                if hasOrders {
                    HStack(spacing: 2) {
                        ForEach(0..<min(orderCount, 3), id: \.self) { _ in
                            Circle()
                                .fill(isSelected ? Color.white.opacity(0.8) : gold)
                                .frame(width: 4, height: 4)
                        }
                    }
                } else {
                    Color.clear.frame(height: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private var ordersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Date header
            HStack {
                Text(selectedDateLabel)
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                if !ordersForSelected.isEmpty {
                    Text("\(ordersForSelected.count) order\(ordersForSelected.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.top, 16)
            .padding(.bottom, 8)

            if ordersForSelected.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("No orders on this day")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                VStack(spacing: 10) {
                    ForEach(ordersForSelected) { order in
                        orderCard(order)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
    }

    @ViewBuilder
    private func orderCard(_ order: Order) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if order.isVip == true {
                            Text("⭐ VIP")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundColor(.yellow)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.yellow.opacity(0.15))
                                .clipShape(Capsule())
                        }
                        Text(order.customerName)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                    }
                    Text("#\(order.orderNumber)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let time = order.pickupTime, !time.isEmpty {
                        Label(time, systemImage: "clock")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    statusBadge(order.status)
                }
            }

            // Prep reminder
            if let prepNote = prepReminder(order) {
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.caption)
                    Text(prepNote)
                        .font(.caption)
                }
                .foregroundColor(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.1))
                .clipShape(Capsule())
            }

            // Items summary
            let itemSummary = order.items.prefix(3).map { "\($0.name)\($0.quantity.map { " ×\($0)" } ?? "")" }.joined(separator: ", ")
            if !itemSummary.isEmpty {
                Text(itemSummary + (order.items.count > 3 ? " +\(order.items.count - 3) more" : ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Spacer()
                Text("$\(order.total, specifier: "%.2f")")
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .foregroundColor(gold)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    @ViewBuilder
    private func statusBadge(_ status: String) -> some View {
        Text(status.capitalized)
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(statusColor(status))
            .clipShape(Capsule())
    }

    // MARK: - Helpers

    private var selectedDateLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(selectedDate) { return "Today" }
        if cal.isDateInTomorrow(selectedDate) { return "Tomorrow" }
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE, MMM d"
        return fmt.string(from: selectedDate)
    }

    private func prepReminder(_ order: Order) -> String? {
        guard order.status != "completed" && order.status != "cancelled" && order.status != "ready",
              let d = order.pickupDate, let pickup = parseDate(d) else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let pickupDay = cal.startOfDay(for: pickup)
        let daysUntil = cal.dateComponents([.day], from: today, to: pickupDay).day ?? 0

        switch daysUntil {
        case 0: return "Prep today — pickup is today!"
        case 1: return "Prep today — pickup tomorrow"
        case 2: return "Prep tomorrow"
        default: return nil
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "pending":   return .orange
        case "confirmed": return .blue
        case "preparing": return Color(red: 0.5, green: 0.2, blue: 0.8)
        case "ready":     return .green
        case "completed": return .gray
        case "cancelled": return .red
        default:          return .gray
        }
    }

    private func dayKey(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }

    private func parseDate(_ s: String) -> Date? {
        let fmts = ["yyyy-MM-dd", "MM/dd/yyyy", "MMMM d, yyyy", "MMM d, yyyy"]
        for fmt in fmts {
            let df = DateFormatter()
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    private func offsetMonth(by n: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: n, to: displayedMonth) ?? displayedMonth
    }
}
