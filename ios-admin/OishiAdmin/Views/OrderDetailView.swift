import SwiftUI

struct OrderDetailView: View {
    @EnvironmentObject var service: SupabaseService
    let order: Order

    @State private var isUpdating = false
    @State private var localStatus: String
    @Environment(\.dismiss) private var dismiss

    private let statuses = ["pending", "confirmed", "preparing", "ready", "completed", "cancelled"]
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    init(order: Order) {
        self.order = order
        _localStatus = State(initialValue: order.status)
    }

    private var currentOrder: Order {
        service.orders.first(where: { $0.id == order.id }) ?? order
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text("Order #\(currentOrder.orderNumber)")
                        .font(.title2).fontWeight(.bold)
                    Text(currentOrder.formattedCreatedAt)
                        .font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(.secondarySystemBackground))
                .cornerRadius(12)

                // Customer
                sectionCard(title: "Customer") {
                    infoRow(icon: "person.fill", label: currentOrder.customerName)
                    if let email = currentOrder.customerEmail {
                        infoRow(icon: "envelope.fill", label: email)
                    }
                    if let phone = currentOrder.customerPhone {
                        infoRow(icon: "phone.fill", label: phone)
                        HStack(spacing: 12) {
                            callButton(phone: phone)
                            whatsappButton(phone: phone)
                        }
                        .padding(.top, 4)
                    }
                }

                // Pickup
                sectionCard(title: "Pickup") {
                    if let date = currentOrder.pickupDate {
                        infoRow(icon: "calendar", label: date)
                    }
                    if let time = currentOrder.pickupTime {
                        infoRow(icon: "clock.fill", label: time)
                    }
                }

                // Items
                sectionCard(title: "Order Items") {
                    ForEach(currentOrder.items, id: \.name) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.quantity ?? 1)× \(item.name)")
                                    .font(.subheadline)
                                if let note = item.specialInstructions, !note.isEmpty {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .italic()
                                }
                            }
                            Spacer()
                            if let price = item.price {
                                Text("$\((price * Double(item.quantity ?? 1)), specifier: "%.2f")")
                                    .font(.subheadline).fontWeight(.medium)
                            }
                        }
                        Divider()
                    }
                    HStack {
                        Text("Total")
                            .fontWeight(.bold)
                        Spacer()
                        Text("$\(currentOrder.total, specifier: "%.2f")")
                            .font(.title3).fontWeight(.bold)
                            .foregroundColor(gold)
                    }
                }

                // Special requests
                if let note = currentOrder.specialRequests, !note.isEmpty {
                    sectionCard(title: "Special Requests") {
                        Text(note)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }

                // Status
                sectionCard(title: "Update Status") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(statuses, id: \.self) { s in
                            statusButton(s)
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Order Detail")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            content()
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private func infoRow(icon: String, label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(gold)
                .frame(width: 20)
            Text(label)
                .font(.subheadline)
        }
    }

    private func callButton(phone: String) -> some View {
        Button {
            let cleaned = phone.replacingOccurrences(of: " ", with: "")
            if let url = URL(string: "tel://\(cleaned)") {
                UIApplication.shared.open(url)
            }
        } label: {
            Label("Call", systemImage: "phone.fill")
                .font(.subheadline).fontWeight(.medium)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.green)
                .cornerRadius(8)
        }
    }

    private func whatsappButton(phone: String) -> some View {
        Button {
            let cleaned = phone
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "+", with: "")
                .replacingOccurrences(of: "-", with: "")
            if let url = URL(string: "https://wa.me/\(cleaned)") {
                UIApplication.shared.open(url)
            }
        } label: {
            Label("WhatsApp", systemImage: "message.fill")
                .font(.subheadline).fontWeight(.medium)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color(red: 0.07, green: 0.57, blue: 0.24))
                .cornerRadius(8)
        }
    }

    private func statusButton(_ s: String) -> some View {
        let isCurrent = currentOrder.status == s
        let color = statusColor(s)

        return Button {
            guard !isUpdating else { return }
            isUpdating = true
            Task {
                try? await service.updateStatus(orderId: currentOrder.id, status: s)
                isUpdating = false
            }
        } label: {
            Text(s.capitalized)
                .font(.caption)
                .fontWeight(isCurrent ? .bold : .regular)
                .foregroundColor(isCurrent ? .white : color)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isCurrent ? color : color.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(color, lineWidth: isCurrent ? 0 : 1)
                )
                .cornerRadius(8)
        }
        .disabled(isUpdating)
    }

    private func statusColor(_ s: String) -> Color {
        switch s {
        case "pending":   return .orange
        case "confirmed": return .blue
        case "preparing": return Color(red: 0.5, green: 0.2, blue: 0.8)
        case "ready":     return .green
        case "completed": return .gray
        case "cancelled": return .red
        default:          return .gray
        }
    }
}
