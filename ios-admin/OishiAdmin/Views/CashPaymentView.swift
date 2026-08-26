import SwiftUI

struct CashPaymentView: View {
    @ObservedObject private var service = SupabaseService.shared
    @Environment(\.dismiss) private var dismiss

    private let preSelectedOrder: Order?

    @State private var selectedOrder: Order?
    @State private var paymentMethod = "cash"
    @State private var amountText = ""
    @State private var showOrderPicker = false
    @State private var isRecording = false
    @State private var recorded = false
    @State private var receiptData: (order: Order, paid: Double, change: Double, method: String)?
    @State private var showReceipt = false
    @State private var recordError: String?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    private let quickAmounts: [Double] = [10, 20, 50, 100]
    private let methods = [("cash", "💵 Cash"), ("venmo", "💙 Venmo"), ("zelle", "💜 Zelle")]

    init(preSelectedOrder: Order? = nil) {
        self.preSelectedOrder = preSelectedOrder
    }

    private var amountPaid: Double? { Double(amountText) }
    private var change: Double? {
        guard let paid = amountPaid, let order = selectedOrder else { return nil }
        return paid - order.total
    }
    private var isCash: Bool { paymentMethod == "cash" }

    private var activeOrders: [Order] {
        service.orders.filter { $0.status != "cancelled" && $0.paymentStatus != "paid" }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Payment method picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PAYMENT METHOD")
                            .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)

                        HStack(spacing: 10) {
                            ForEach(methods, id: \.0) { id, label in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        paymentMethod = id
                                        amountText = ""
                                        recorded = false
                                    }
                                } label: {
                                    Text(label)
                                        .font(.subheadline).fontWeight(.medium)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(paymentMethod == id ? methodColor(id) : Color(.tertiarySystemBackground))
                                        .foregroundColor(paymentMethod == id ? .white : .primary)
                                        .cornerRadius(10)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    orderSection

                    if selectedOrder != nil {
                        if isCash {
                            amountSection
                            if amountPaid != nil { changeSection }
                        } else {
                            digitalConfirmSection
                        }

                        if canRecord { recordButton }
                    }
                }
                .padding()
            }
            .navigationTitle("Record Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                if selectedOrder == nil, let order = preSelectedOrder { selectedOrder = order }
            }
            .navigationDestination(isPresented: $showReceipt) {
                if let d = receiptData {
                    ReceiptView(order: d.order, amountPaid: d.paid, change: d.change, paymentMethod: d.method, onDone: { dismiss() })
                }
            }
        }
        .sheet(isPresented: $showOrderPicker) {
            OrderPickerSheet(orders: activeOrders, selectedOrder: $selectedOrder, isPresented: $showOrderPicker)
        }
        .alert("Payment Not Recorded", isPresented: Binding(
            get: { recordError != nil },
            set: { if !$0 { recordError = nil } }
        )) {
            Button("OK", role: .cancel) { recordError = nil }
        } message: {
            Text(recordError ?? "Unknown error")
        }
    }

    private var canRecord: Bool {
        guard !isRecording && !recorded else { return false }
        if isCash { return (change ?? -1) >= 0 }
        return true
    }

    // MARK: - Order section

    private var orderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ORDER")
                .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)

            if let order = selectedOrder {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(order.customerName).fontWeight(.semibold)
                        Text("#\(order.orderNumber)").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("$\(order.total, specifier: "%.2f")")
                        .font(.title3).fontWeight(.bold).foregroundColor(gold)
                    Button("Change") { showOrderPicker = true }
                        .font(.caption).foregroundColor(.blue)
                }
                .padding()
                .background(Color(.secondarySystemBackground))
                .cornerRadius(12)
            } else {
                Button { showOrderPicker = true } label: {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        Text("Select an order…").foregroundColor(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.secondary).font(.caption)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Cash amount section

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CASH RECEIVED")
                .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)

            HStack(alignment: .center, spacing: 6) {
                Text("$").font(.title).fontWeight(.light).foregroundColor(.secondary)
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 42, weight: .bold, design: .rounded))
            }
            .padding()
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if let order = selectedOrder { quickChip(label: "Exact", value: order.total) }
                    ForEach(quickAmounts, id: \.self) { amt in quickChip(label: "$\(Int(amt))", value: amt) }
                }
            }
        }
    }

    private func quickChip(label: String, value: Double) -> some View {
        Button { amountText = String(format: "%.2f", value) } label: {
            Text(label)
                .font(.subheadline).fontWeight(.medium)
                .foregroundColor(amountPaid == value ? .white : gold)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(amountPaid == value ? gold : gold.opacity(0.15))
                .clipShape(Capsule())
        }
    }

    // MARK: - Cash change section

    private var changeSection: some View {
        VStack(spacing: 0) {
            Text("BREAKDOWN")
                .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)

            VStack(spacing: 0) {
                changeRow(label: "Order Total", value: selectedOrder!.total)
                Divider().padding(.horizontal)
                changeRow(label: "Cash Received", value: amountPaid!)
                Divider().frame(height: 2).background(Color(.separator)).padding(.horizontal)

                let diff = change!
                HStack {
                    Text(diff >= 0 ? "Change to Give" : "Short By").font(.headline).fontWeight(.bold)
                    Spacer()
                    if diff == 0 {
                        Label("Exact!", systemImage: "checkmark.circle.fill")
                            .font(.headline).fontWeight(.bold).foregroundColor(.green)
                    } else if diff > 0 {
                        Text("$\(diff, specifier: "%.2f")").font(.title2).fontWeight(.bold).foregroundColor(.orange)
                    } else {
                        Text("$\(abs(diff), specifier: "%.2f")").font(.title2).fontWeight(.bold).foregroundColor(.red)
                    }
                }
                .padding()
                .background(changeBackground)
            }
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
        }
    }

    private var changeBackground: Color {
        guard let diff = change else { return .clear }
        if diff == 0 { return Color.green.opacity(0.08) }
        if diff > 0  { return Color.orange.opacity(0.08) }
        return Color.red.opacity(0.08)
    }

    private func changeRow(label: String, value: Double) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text("$\(value, specifier: "%.2f")").foregroundColor(.secondary)
        }
        .padding()
    }

    // MARK: - Digital confirm section

    private var digitalConfirmSection: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: paymentMethod == "venmo" ? "p.circle.fill" : "z.circle.fill")
                    .font(.title2)
                    .foregroundColor(methodColor(paymentMethod))
                Text("Confirm \(paymentMethod.capitalized) payment received")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding()
            .background(methodColor(paymentMethod).opacity(0.08))
            .cornerRadius(12)
        }
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button(action: recordPayment) {
            HStack(spacing: 10) {
                Spacer()
                if isRecording {
                    ProgressView().tint(.white)
                } else if recorded {
                    Image(systemName: "checkmark.circle.fill")
                    Text("Payment Recorded!")
                } else {
                    Image(systemName: paymentMethod == "cash" ? "dollarsign.circle.fill" : "checkmark.circle.fill")
                    Text("Record \(paymentMethodLabel) Payment")
                }
                Spacer()
            }
            .font(.headline)
            .foregroundColor(.white)
            .padding()
            .background(recorded ? Color.green : methodColor(paymentMethod))
            .cornerRadius(14)
        }
        .disabled(isRecording || recorded || !canRecord)
        .opacity(!canRecord && !isRecording && !recorded ? 0.5 : 1)
    }

    private var paymentMethodLabel: String {
        switch paymentMethod {
        case "venmo": return "Venmo"
        case "zelle": return "Zelle"
        default: return "Cash"
        }
    }

    private func methodColor(_ method: String) -> Color {
        switch method {
        case "venmo": return Color(red: 0.18, green: 0.42, blue: 0.95)
        case "zelle": return Color(red: 0.47, green: 0.18, blue: 0.78)
        default: return gold
        }
    }

    private func recordPayment() {
        guard let order = selectedOrder else { return }
        let paid = amountPaid ?? order.total
        let chg = isCash ? (change ?? 0) : 0
        isRecording = true
        Task {
            do {
                try await service.updatePaymentStatus(orderId: order.id, method: paymentMethod)
            } catch {
                // Never show a receipt for a payment the database didn't accept.
                isRecording = false
                recordError = error.localizedDescription
                return
            }
            isRecording = false
            recorded = true
            receiptData = (order: order, paid: paid, change: chg, method: paymentMethod)
            try? await Task.sleep(nanoseconds: 600_000_000)
            showReceipt = true
        }
    }
}

// MARK: - Order picker sheet

struct OrderPickerSheet: View {
    let orders: [Order]
    @Binding var selectedOrder: Order?
    @Binding var isPresented: Bool
    @State private var searchText = ""
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var filtered: [Order] {
        guard !searchText.isEmpty else { return orders }
        return orders.filter {
            $0.customerName.localizedCaseInsensitiveContains(searchText) ||
            $0.orderNumber.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { order in
                Button {
                    selectedOrder = order
                    isPresented = false
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(order.customerName).fontWeight(.semibold).foregroundColor(.primary)
                            Text("#\(order.orderNumber) · \(order.status.capitalized)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("$\(order.total, specifier: "%.2f")").fontWeight(.bold).foregroundColor(gold)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Name or order #")
            .navigationTitle("Select Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
            }
        }
    }
}
