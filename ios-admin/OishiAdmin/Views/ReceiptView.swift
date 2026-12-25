import SwiftUI

struct ReceiptView: View {
    let order: Order
    let amountPaid: Double
    let change: Double
    let paymentMethod: String
    let onDone: () -> Void

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    init(order: Order, amountPaid: Double, change: Double, paymentMethod: String = "cash", onDone: @escaping () -> Void) {
        self.order = order
        self.amountPaid = amountPaid
        self.change = change
        self.paymentMethod = paymentMethod
        self.onDone = onDone
    }

    var body: some View {
        ScrollView {
            ReceiptContent(order: order, amountPaid: amountPaid, change: change, paymentMethod: paymentMethod)
                .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Receipt")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { onDone() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { shareContent(ReceiptContent(order: order, amountPaid: amountPaid, change: change, paymentMethod: paymentMethod)) } label: {
                    Label("Share", systemImage: "square.and.arrow.up").foregroundColor(gold)
                }
            }
        }
    }
}

// MARK: - Invoice View (share before payment)

struct InvoiceView: View {
    let order: Order
    let onDone: () -> Void

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    var body: some View {
        NavigationStack {
            ScrollView {
                ReceiptContent(order: order, amountPaid: 0, change: 0, paymentMethod: "", isInvoice: true)
                    .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Invoice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onDone() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        shareContent(ReceiptContent(order: order, amountPaid: 0, change: 0, paymentMethod: "", isInvoice: true))
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up").foregroundColor(gold)
                    }
                }
            }
        }
    }
}

// MARK: - Share helper

@MainActor
func shareContent<V: View>(_ content: V) {
    let renderer = ImageRenderer(
        content: content
            .padding(28)
            .background(Color(.systemGroupedBackground))
            .frame(width: 380)
    )
    renderer.scale = 3.0
    guard let image = renderer.uiImage else { return }

    let vc = UIActivityViewController(activityItems: [image], applicationActivities: nil)

    guard let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive }),
          let rootVC = windowScene.keyWindow?.rootViewController else { return }

    var topVC = rootVC
    while let presented = topVC.presentedViewController { topVC = presented }

    if let popover = vc.popoverPresentationController {
        popover.sourceView = topVC.view
        popover.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.midY, width: 0, height: 0)
        popover.permittedArrowDirections = []
    }

    topVC.present(vc, animated: true)
}

// MARK: - Receipt card

struct ReceiptContent: View {
    let order: Order
    let amountPaid: Double
    let change: Double
    let paymentMethod: String
    let isInvoice: Bool

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    private var isCash: Bool { paymentMethod == "cash" }

    init(order: Order, amountPaid: Double, change: Double, paymentMethod: String = "cash", isInvoice: Bool = false) {
        self.order = order
        self.amountPaid = amountPaid
        self.change = change
        self.paymentMethod = paymentMethod
        self.isInvoice = isInvoice
    }

    private var dateString: String {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        return f.string(from: Date())
    }

    private var methodLabel: String {
        switch paymentMethod {
        case "venmo": return "Venmo"
        case "zelle": return "Zelle"
        default:      return "Cash"
        }
    }

    private var methodEmoji: String {
        switch paymentMethod {
        case "venmo": return "💙"
        case "zelle": return "💜"
        default:      return "💵"
        }
    }

    var body: some View {
        VStack(spacing: 0) {

            // Header
            VStack(spacing: 6) {
                Image("OishiLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text("Oishi's Kitchen")
                    .font(.custom("Georgia", size: 22)).bold().foregroundColor(gold)
                Text("Homemade Bangladeshi Food")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 22)

            dash

            // Order info
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("RECEIPT").font(.caption).bold().foregroundColor(.secondary)
                    Spacer()
                    Text(dateString).font(.caption).foregroundColor(.secondary)
                }
                .padding(.bottom, 2)
                Text("Order #\(order.orderNumber)").font(.subheadline).bold()
                Text(order.customerName).font(.subheadline).foregroundColor(.secondary)
            }
            .padding(.vertical, 16)

            dash

            // Items
            VStack(spacing: 8) {
                ForEach(order.items, id: \.name) { item in
                    HStack(alignment: .top) {
                        Text("\(item.quantity ?? 1)×  \(item.name)").font(.subheadline)
                        Spacer()
                        if let price = item.price {
                            Text("$\((price * Double(item.quantity ?? 1)), specifier: "%.2f")")
                                .font(.subheadline).monospacedDigit()
                        }
                    }
                }
            }
            .padding(.vertical, 16)

            dash

            // Payment / Amount Due section
            VStack(spacing: 10) {
                if isInvoice {
                    Rectangle().fill(Color(.separator)).frame(height: 1)
                    HStack {
                        Text("Amount Due").font(.headline).bold()
                        Spacer()
                        Text("$\(order.total, specifier: "%.2f")")
                            .font(.title2).bold().foregroundColor(gold).monospacedDigit()
                    }
                    if let date = order.pickupDate {
                        HStack {
                            Text("Pickup").font(.subheadline).foregroundColor(.secondary)
                            Spacer()
                            Text(date).font(.subheadline).foregroundColor(.secondary)
                            if let time = order.pickupTime {
                                Text("· \(time)").font(.subheadline).foregroundColor(.secondary)
                            }
                        }
                    }
                    Text("You can pay via Cash (preferred), Venmo or Zelle.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                } else {
                    row(label: "Order Total", value: order.total)

                    if isCash {
                        row(label: "Cash Received", value: amountPaid)
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                        HStack {
                            Text(change > 0 ? "Change Due" : "Exact Change ✓")
                                .font(.headline).bold()
                            Spacer()
                            if change > 0 {
                                Text("$\(change, specifier: "%.2f")")
                                    .font(.title3).bold().foregroundColor(.orange).monospacedDigit()
                            } else {
                                Text("$0.00")
                                    .font(.title3).bold().foregroundColor(.green).monospacedDigit()
                            }
                        }
                    } else {
                        Rectangle().fill(Color(.separator)).frame(height: 1)
                        HStack {
                            Text("Paid via \(methodLabel)").font(.headline).bold()
                            Spacer()
                            Text("\(methodEmoji) ✓").font(.title3)
                        }
                    }
                }
            }
            .padding(.vertical, 16)

            dash

            // Footer
            VStack(spacing: 4) {
                Text("Thank you! ♥").font(.subheadline).bold().foregroundColor(gold)
                Text(isInvoice ? "Oishi's Kitchen · Homemade Bangladeshi Food" : "Payment received via \(methodLabel)")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 20)
        }
        .padding(.horizontal, 20)
        .background(Color.white)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
    }

    private var dash: some View {
        DashedLine()
            .stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
            .frame(height: 1)
    }

    private func row(label: String, value: Double) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundColor(.secondary)
            Spacer()
            Text("$\(value, specifier: "%.2f")").font(.subheadline).monospacedDigit()
        }
    }
}

struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
