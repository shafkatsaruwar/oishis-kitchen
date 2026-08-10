import SwiftUI

struct OrderRowView: View {
    let order: Order

    private var statusColor: Color {
        switch order.status {
        case "pending":   return .orange
        case "confirmed": return .blue
        case "preparing": return Color(red: 0.5, green: 0.2, blue: 0.8)
        case "ready":     return .green
        case "completed": return .gray
        case "cancelled": return .red
        default:          return .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(order.customerName)
                            .font(.headline)
                            .foregroundColor(.primary)
                        if order.isVip == true {
                            Text("⭐ VIP")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundColor(Color(red: 0.788, green: 0.659, blue: 0.298))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(red: 0.788, green: 0.659, blue: 0.298).opacity(0.15))
                                .clipShape(Capsule())
                        }
                        if order.isTest == true {
                            Text("🧪 TEST")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.gray)
                                .clipShape(Capsule())
                        }
                    }
                    Text("#\(order.orderNumber)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(order.status.capitalized)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(statusColor)
                    .clipShape(Capsule())
            }

            HStack {
                Label(order.formattedPickupDate, systemImage: "calendar")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if let time = order.pickupTime {
                    Label(time, systemImage: "clock")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text("$\(order.total, specifier: "%.2f")")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundColor(Color(red: 0.788, green: 0.659, blue: 0.298)) // gold
            }

            if !order.items.isEmpty {
                Text("\(order.items.count) item\(order.items.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(order.isTest == true ? Color(.systemBackground).opacity(0.6) : Color(.systemBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(order.isTest == true ? Color.gray.opacity(0.2) : statusColor.opacity(0.3), lineWidth: 1.5)
        )
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.06), radius: 4, x: 0, y: 2)
        .opacity(order.isTest == true ? 0.7 : 1.0)
    }
}
