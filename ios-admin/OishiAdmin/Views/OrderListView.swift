import SwiftUI

struct OrderListView: View {
    @EnvironmentObject var service: SupabaseService

    @State private var searchText = ""
    @State private var selectedStatus = "all"
    @State private var hideTestOrders = true
    @State private var showPhoneOrder = false
    @State private var showReviews = false

    private let statusFilters = ["all", "pending", "confirmed", "preparing", "ready", "completed", "cancelled"]
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var filtered: [Order] {
        service.orders.filter { order in
            let matchesStatus = selectedStatus == "all" || order.status == selectedStatus
            let matchesSearch = searchText.isEmpty
                || order.customerName.localizedCaseInsensitiveContains(searchText)
                || order.orderNumber.localizedCaseInsensitiveContains(searchText)
                || (order.customerPhone ?? "").contains(searchText)
            let matchesTestFilter = !hideTestOrders || order.isTest != true
            // Counter sales have their own screen; this is work in progress.
            return !order.isWalkIn && matchesStatus && matchesSearch && matchesTestFilter
        }
    }

    private var hiddenTestCount: Int {
        service.orders.filter { $0.isTest == true }.count
    }

    private var pendingCount: Int {
        service.orders.filter { $0.status == "pending" }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Status filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(statusFilters, id: \.self) { status in
                            filterChip(status)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
                .background(Color(.secondarySystemBackground))

                // Search bar
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Search name, order #, phone…", text: $searchText)
                        .font(.subheadline)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(Color(.systemBackground))
                .overlay(Divider(), alignment: .bottom)

                // Orders list
                if service.isLoading && service.orders.isEmpty {
                    Spacer()
                    ProgressView("Loading orders…")
                    Spacer()
                } else if filtered.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)
                        Text(service.orders.isEmpty ? "No orders yet" : "No matching orders")
                            .font(.headline)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(filtered) { order in
                            NavigationLink(destination: OrderDetailView(order: order)) {
                                OrderRowView(order: order)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await service.fetchOrders()
                    }
                }
            }
            .navigationTitle("Orders")
            .adminNavButtons()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button { showPhoneOrder = true } label: {
                            Image(systemName: "phone.badge.plus")
                                .foregroundColor(gold)
                        }
                        Button { showReviews = true } label: {
                            Image(systemName: "star.bubble")
                                .foregroundColor(gold)
                        }
                        Button {
                            withAnimation { hideTestOrders.toggle() }
                        } label: {
                            Image(systemName: hideTestOrders ? "flask" : "flask.fill")
                                .foregroundColor(hideTestOrders ? .secondary : .orange)
                                .overlay(alignment: .topTrailing) {
                                    if hideTestOrders && hiddenTestCount > 0 {
                                        Text("\(hiddenTestCount)")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(2)
                                            .background(Color.orange)
                                            .clipShape(Circle())
                                            .offset(x: 5, y: -5)
                                    }
                                }
                        }
                        if service.isLoading {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Button {
                                Task { await service.fetchOrders() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundColor(gold)
                            }
                        }
                    }
                }
                if pendingCount > 0 {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Text("\(pendingCount) pending")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .sheet(isPresented: $showPhoneOrder) {
            PhoneOrderView().environmentObject(service)
        }
        .sheet(isPresented: $showReviews) {
            ReviewsView()
        }
        .task {
            await service.fetchOrders()
        }
        .alert("Error", isPresented: .constant(service.errorMessage != nil)) {
            Button("OK") { service.errorMessage = nil }
        } message: {
            Text(service.errorMessage ?? "")
        }
    }

    private func filterChip(_ status: String) -> some View {
        let isSelected = selectedStatus == status
        let color = chipColor(status)
        let count = status == "all" ? service.orders.count : service.orders.filter { $0.status == status }.count

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedStatus = status
            }
        } label: {
            HStack(spacing: 4) {
                Text(status.capitalized)
                    .font(.caption)
                    .fontWeight(isSelected ? .bold : .regular)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2)
                        .fontWeight(.semibold)
                }
            }
            .foregroundColor(isSelected ? .white : color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? color : color.opacity(0.1))
            .overlay(
                Capsule().stroke(isSelected ? Color.clear : color, lineWidth: 1)
            )
            .clipShape(Capsule())
        }
    }

    private func chipColor(_ status: String) -> Color {
        switch status {
        case "all":       return .primary
        case "pending":   return .orange
        case "confirmed": return .blue
        case "preparing": return Color(red: 0.5, green: 0.2, blue: 0.8)
        case "ready":     return .green
        case "completed": return .gray
        case "cancelled": return .red
        default:          return .primary
        }
    }
}
