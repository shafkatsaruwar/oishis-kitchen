import SwiftUI

struct OrderDetailView: View {
    @EnvironmentObject var service: SupabaseService
    let order: Order

    @State private var isUpdating = false
    @State private var localStatus: String
    @State private var showCashPayment = false
    @State private var isUpdatingFlags = false
    @State private var showDeleteConfirm = false
    @State private var showReversePayConfirm = false
    @State private var showInvoice = false
    @State private var showPrintLabels = false
    @State private var showEditOrder = false
    @State private var actionError: String?
    @State private var isUpdatingTax = false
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

    private var paymentLabel: String {
        switch currentOrder.paymentMethod {
        case "venmo": return "💙 Paid via Venmo"
        case "zelle": return "💜 Paid via Zelle"
        default:      return "💵 Cash paid"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Status (top)
                sectionCard(title: "Update Status") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(statuses, id: \.self) { s in
                            statusButton(s)
                        }
                    }
                }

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
                    HStack(spacing: 32) {
                        if let date = currentOrder.pickupDate {
                            infoRow(icon: "calendar", label: date)
                        }
                        if let time = currentOrder.pickupTime {
                            infoRow(icon: "clock.fill", label: time)
                        }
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

                // Order flags
                sectionCard(title: "Order Tags") {
                    HStack(spacing: 12) {
                        flagButton(
                            label: "⭐ VIP",
                            isActive: currentOrder.isVip == true,
                            activeColor: Color(red: 0.788, green: 0.659, blue: 0.298)
                        ) {
                            toggleFlag(isTest: currentOrder.isTest == true, isVip: !(currentOrder.isVip == true))
                        }
                        flagButton(
                            label: "🧪 Test Order",
                            isActive: currentOrder.isTest == true,
                            activeColor: .gray
                        ) {
                            toggleFlag(isTest: !(currentOrder.isTest == true), isVip: currentOrder.isVip == true)
                        }
                    }
                }

                // Payment section
                if currentOrder.paymentStatus != "paid" {
                    // Share invoice (pre-payment)
                    Button { showInvoice = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text").font(.title3)
                            Text("Share Invoice").fontWeight(.medium)
                            Spacer()
                            Image(systemName: "square.and.arrow.up").font(.caption).opacity(0.7)
                        }
                        .foregroundColor(gold)
                        .padding()
                        .background(gold.opacity(0.1))
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button { showCashPayment = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dollarsign.circle.fill").font(.title2)
                            Text("Record Payment").fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).opacity(0.7)
                        }
                        .foregroundColor(.white).padding().background(gold).cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(paymentLabel).fontWeight(.medium).foregroundColor(.green)
                            Text("Tap undo to reverse").font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button {
                            showReversePayConfirm = true
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                                .font(.caption).fontWeight(.semibold)
                                .foregroundColor(.orange)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.orange.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08))
                    .cornerRadius(12)
                }

                // Tax — only shown on older orders that still carry it; new
                // orders are written with tax 0 since taxes were removed
                if (currentOrder.tax ?? 0) > 0 {
                    taxRow
                }

                // Delete button — test orders only
                if currentOrder.isTest == true {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Delete Test Order", systemImage: "trash")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.red.opacity(0.08))
                            .foregroundColor(.red)
                            .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }

            }
            .padding()
        }
        .navigationTitle("Order Detail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 16) {
                    Button { showEditOrder = true } label: {
                        Image(systemName: "pencil.circle")
                            .foregroundColor(gold)
                    }
                    Button { showPrintLabels = true } label: {
                        Image(systemName: "printer")
                            .foregroundColor(gold)
                    }
                }
            }
        }
        .sheet(isPresented: $showEditOrder) {
            EditOrderView(order: currentOrder).environmentObject(service)
        }
        .sheet(isPresented: $showPrintLabels) {
            LabelPrintView(order: currentOrder)
        }
        .sheet(isPresented: $showCashPayment) {
            CashPaymentView(preSelectedOrder: currentOrder)
        }
        .sheet(isPresented: $showInvoice) {
            InvoiceView(order: currentOrder, onDone: { showInvoice = false })
        }
        .alert("Reverse Payment?", isPresented: $showReversePayConfirm) {
            Button("Reverse", role: .destructive) {
                Task {
                    do {
                        try await service.reversePayment(orderId: currentOrder.id)
                    } catch {
                        actionError = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will mark order #\(currentOrder.orderNumber) as unpaid. You can re-record it afterwards.")
        }
        .alert("Couldn't Save Change", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "Unknown error")
        }
        .alert("Delete Test Order?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                Task {
                    try? await service.deleteOrder(currentOrder.id)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete order #\(currentOrder.orderNumber). This cannot be undone.")
        }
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
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private var taxRow: some View {
        let isExempt = (currentOrder.tax ?? 0) == 0
        return HStack(spacing: 10) {
            Image(systemName: "percent")
                .foregroundColor(isExempt ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(isExempt ? "Tax exempt" : String(format: "Tax $%.2f", currentOrder.tax ?? 0))
                    .font(.subheadline).fontWeight(.medium)
                Text(isExempt ? "Total is the subtotal only" : "6.25% on $\(String(format: "%.2f", SupabaseService.subtotal(of: currentOrder)))")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if isUpdatingTax {
                ProgressView()
            } else {
                Button {
                    toggleTax(exempt: !isExempt)
                } label: {
                    Text(isExempt ? "Reapply" : "Remove tax")
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(isExempt ? .green : .orange)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background((isExempt ? Color.green : Color.orange).opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private func toggleTax(exempt: Bool) {
        guard !isUpdatingTax else { return }
        isUpdatingTax = true
        Task {
            do {
                try await service.setTaxExempt(order: currentOrder, exempt: exempt)
            } catch {
                actionError = error.localizedDescription
            }
            isUpdatingTax = false
        }
    }

    private func statusButton(_ s: String) -> some View {
        let isCurrent = currentOrder.status == s
        let color = statusColor(s)

        return Button {
            guard !isUpdating else { return }
            isUpdating = true
            Task {
                do {
                    try await service.updateStatus(orderId: currentOrder.id, status: s)
                } catch {
                    actionError = error.localizedDescription
                }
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

    private func flagButton(label: String, isActive: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundColor(isActive ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isActive ? activeColor : Color(.tertiarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isActive ? Color.clear : Color.secondary.opacity(0.3), lineWidth: 1)
                )
                .cornerRadius(10)
        }
        .disabled(isUpdatingFlags)
    }

    private func toggleFlag(isTest: Bool, isVip: Bool) {
        guard !isUpdatingFlags else { return }
        isUpdatingFlags = true
        Task {
            do {
                try await service.updateOrderFlags(orderId: currentOrder.id, isTest: isTest, isVip: isVip)
            } catch {
                actionError = error.localizedDescription
            }
            isUpdatingFlags = false
        }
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
