import SwiftUI
import PhotosUI

struct PaymentsView: View {
    @EnvironmentObject var service: SupabaseService
    @AppStorage("venmoQRData") private var venmoQRData: Data = Data()
    @AppStorage("zelleQRData") private var zelleQRData: Data = Data()
    @State private var showCashPayment = false
    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var realOrders: [Order] {
        service.orders.filter { $0.isTest != true && $0.status != "cancelled" }
    }
    private var totalRevenue: Double { realOrders.reduce(0) { $0 + $1.total } }
    private var collected: Double { realOrders.filter { $0.paymentStatus == "paid" }.reduce(0) { $0 + $1.total } }
    private var outstanding: Double { totalRevenue - collected }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {

                    // Revenue summary
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Revenue Summary")
                            .font(.headline)
                            .fontWeight(.semibold)

                        HStack(spacing: 10) {
                            revenueBox(title: "Total", amount: totalRevenue, color: gold)
                            revenueBox(title: "Collected", amount: collected, color: .green)
                            revenueBox(title: "Outstanding", amount: outstanding, color: .orange)
                        }

                        HStack {
                            Label("\(realOrders.count) orders", systemImage: "list.bullet")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("Excludes test & cancelled")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(16)

                    // Cash payment button
                    Button { showCashPayment = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dollarsign.circle.fill")
                                .font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Record Cash Payment")
                                    .fontWeight(.semibold)
                                Text("Select order, enter amount, get change")
                                    .font(.caption)
                                    .opacity(0.8)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption).opacity(0.7)
                        }
                        .foregroundColor(.white)
                        .padding()
                        .background(gold)
                        .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                    QRCodeCard(
                        title: "Venmo",
                        subtitle: "Scan with the Venmo app",
                        accentColor: Color(red: 0.18, green: 0.42, blue: 0.95),
                        imageData: $venmoQRData
                    )
                    QRCodeCard(
                        title: "Zelle",
                        subtitle: "Scan with your banking app",
                        accentColor: Color(red: 0.47, green: 0.18, blue: 0.78),
                        imageData: $zelleQRData
                    )
                    Text("Show this screen to customers to collect payment")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom)
                }
                .padding()
            }
            .navigationTitle("Payments")
            .adminBackButton()
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showCashPayment) {
                CashPaymentView()
            }
        }
    }

    @ViewBuilder
    private func revenueBox(title: String, amount: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            Text("$\(amount, specifier: "%.2f")")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(color.opacity(0.08))
        .cornerRadius(10)
    }
}

struct QRCodeCard: View {
    let title: String
    let subtitle: String
    let accentColor: Color
    @Binding var imageData: Data

    @State private var pickerItem: PhotosPickerItem?
    @State private var showFullScreen = false

    private var qrImage: UIImage? {
        imageData.isEmpty ? nil : UIImage(data: imageData)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title2).fontWeight(.bold)
                        .foregroundColor(accentColor)
                    Text(subtitle)
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(
                        qrImage == nil ? "Add QR" : "Change",
                        systemImage: qrImage == nil ? "plus.circle.fill" : "arrow.triangle.2.circlepath"
                    )
                    .font(.caption).fontWeight(.semibold)
                    .foregroundColor(accentColor)
                }
            }
            .padding()

            Divider()

            if let image = qrImage {
                Button { showFullScreen = true } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding()
                }
                .buttonStyle(.plain)

                Text("Tap to go full-screen")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .padding(.bottom, 12)
            } else {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    VStack(spacing: 14) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 64))
                            .foregroundColor(accentColor.opacity(0.35))
                        Text("Add \(title) QR code")
                            .font(.subheadline).fontWeight(.medium)
                            .foregroundColor(accentColor)
                        Text("Take a screenshot of your QR from the \(title) app,\nthen pick it here from Photos")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .onChange(of: pickerItem) { _, newItem in
            Task {
                if let data = try? await newItem?.loadTransferable(type: Data.self) {
                    imageData = data
                }
            }
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            FullScreenQRView(image: qrImage, title: title, isPresented: $showFullScreen)
        }
    }
}

struct FullScreenQRView: View {
    let image: UIImage?
    let title: String
    @Binding var isPresented: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.white.ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()
                Text(title)
                    .font(.largeTitle).fontWeight(.bold)
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 24)
                }
                Spacer()
            }

            Button {
                isPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundColor(.gray)
                    .padding()
            }
        }
    }
}
