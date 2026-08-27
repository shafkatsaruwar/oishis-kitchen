import SwiftUI
import VisionKit

/// A pantry item. `barcode` is what the scanner learns — desi products aren't in
/// any public barcode database, so the mapping is built by scanning.
struct Ingredient: Codable, Identifiable {
    let id: UUID
    var name: String
    var quantity: Double
    var unit: String
    var lowThreshold: Double
    var barcode: String?

    enum CodingKeys: String, CodingKey {
        case id, name, quantity, unit, barcode
        case lowThreshold = "low_threshold"
    }

    var isLow: Bool { quantity <= lowThreshold }
}

/// Best-effort name lookup for a scanned barcode.
///
/// There's no API for a desi grocer specifically. Open Food Facts is the only
/// free open database with genuine South Asian coverage — big Indian brands
/// (Maggi, Lay's India, Balaji, MDH, Aashirvaad) resolve, while smaller
/// Bangladeshi spice brands often don't. So this only ever pre-fills a name;
/// an empty result is normal and the scan still works by hand.
enum ProductLookup {
    static func name(forBarcode code: String) async -> String? {
        var components = URLComponents(
            string: "https://world.openfoodfacts.org/api/v2/product/\(code).json"
        )
        components?.queryItems = [URLQueryItem(name: "fields", value: "product_name,brands")]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        // Open Food Facts asks callers to identify themselves
        request.setValue("OishiKitchenAdmin/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["status"] as? Int) == 1,
              let product = json["product"] as? [String: Any]
        else { return nil }

        let name = (product["product_name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let brand = (product["brands"] as? String)?
            .components(separatedBy: ",").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let combined = [brand, name]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return combined.isEmpty ? nil : combined
    }
}

/// Pantry stock with a barcode scanner. Scanning a known code bumps that
/// ingredient straight away; an unknown code asks what it is once, then
/// remembers it.
struct IngredientsView: View {
    @EnvironmentObject var service: SupabaseService
    @Environment(\.dismiss) private var dismiss

    @State private var isScanning = false
    @State private var newName = ""
    @State private var newQty = ""
    @State private var newUnit = "pcs"
    @State private var pendingBarcode: String?
    @State private var toast: String?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var lookupNote: String?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var lowCount: Int { service.ingredients.filter(\.isLow).count }

    var body: some View {
        NavigationStack {
            List {
                if lowCount > 0 {
                    Section {
                        Label("\(lowCount) item\(lowCount == 1 ? "" : "s") running low",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundColor(.orange)
                    }
                }

                Section("ADD BY HAND") {
                    HStack(spacing: 8) {
                        TextField("Ingredient", text: $newName)
                        TextField("Qty", text: $newQty)
                            .keyboardType(.decimalPad).frame(width: 56)
                        TextField("unit", text: $newUnit).frame(width: 52)
                        Button {
                            addTyped()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundColor(newName.trimmingCharacters(in: .whitespaces).isEmpty
                                                 ? Color(.tertiaryLabel) : gold)
                        }
                        .buttonStyle(.plain)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .font(.subheadline)
                }

                Section("PANTRY") {
                    if service.ingredients.isEmpty && !isLoading {
                        Text("Nothing stocked yet — scan a package to start.")
                            .font(.subheadline).foregroundColor(.secondary)
                    }
                    ForEach(service.ingredients) { ing in
                        ingredientRow(ing)
                    }
                    .onDelete { offsets in
                        for i in offsets { remove(service.ingredients[i]) }
                    }
                }
            }
            .navigationTitle("Pantry")
            .adminBackButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { isScanning = true } label: {
                        Label("Scan", systemImage: "barcode.viewfinder")
                            .fontWeight(.semibold)
                    }
                    .foregroundColor(gold)
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .fullScreenCover(isPresented: $isScanning) {
                BarcodeScannerView { code in
                    isScanning = false
                    handleScan(code)
                } onCancel: {
                    isScanning = false
                }
            }
            .alert("Name this item", isPresented: Binding(
                get: { pendingBarcode != nil },
                set: { if !$0 { pendingBarcode = nil } }
            )) {
                TextField("e.g. Radhuni moshla", text: $newName)
                TextField("Unit (pcs, lb, kg)", text: $newUnit)
                Button("Save") { saveScanned() }
                Button("Cancel", role: .cancel) {
                    pendingBarcode = nil
                    newName = ""
                    lookupNote = nil
                }
            } message: {
                Text(lookupNote ?? "First time seeing this barcode. Name it once and every future scan will find it.")
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Capsule().fill(Color.green))
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .alert("Pantry Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unknown error")
            }
        }
    }

    @ViewBuilder
    private func ingredientRow(_ ing: Ingredient) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ing.name).font(.subheadline)
                if ing.barcode != nil {
                    Label("scannable", systemImage: "barcode")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer()
            Button { adjust(ing, by: -1) } label: {
                Image(systemName: "minus.circle.fill").foregroundColor(gold)
            }
            .buttonStyle(.plain)
            Text("\(formatted(ing.quantity)) \(ing.unit)")
                .font(.caption).fontWeight(.bold).monospacedDigit()
                .foregroundColor(ing.isLow ? .orange : .primary)
                .frame(minWidth: 62)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((ing.isLow ? Color.orange : Color.gray).opacity(0.12))
                .clipShape(Capsule())
            Button { adjust(ing, by: 1) } label: {
                Image(systemName: "plus.circle.fill").foregroundColor(gold)
            }
            .buttonStyle(.plain)
        }
    }

    private func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        do { try await service.fetchIngredients() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func handleScan(_ code: String) {
        if let match = service.ingredients.first(where: { $0.barcode == code }) {
            adjust(match, by: 1)
            flash("+1 \(match.name)")
        } else {
            newName = ""
            newUnit = "pcs"
            lookupNote = "Checking the product database…"
            pendingBarcode = code
            Task {
                if let found = await ProductLookup.name(forBarcode: code) {
                    // Only fill if the alert is still open and untouched
                    if pendingBarcode == code && newName.isEmpty {
                        newName = found
                        lookupNote = "Found: \(found)"
                    }
                } else {
                    lookupNote = "Not in the product database — name it yourself."
                }
            }
        }
    }

    private func saveScanned() {
        guard let barcode = pendingBarcode,
              !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        let unit = newUnit.trimmingCharacters(in: .whitespaces)
        pendingBarcode = nil
        newName = ""
        lookupNote = nil
        Task {
            do {
                try await service.createIngredient(name: name, quantity: 1,
                                                   unit: unit.isEmpty ? "pcs" : unit,
                                                   barcode: barcode)
                flash("Added \(name)")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func addTyped() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let qty = Double(newQty) ?? 0
        let unit = newUnit.trimmingCharacters(in: .whitespaces)
        newName = ""; newQty = ""
        Task {
            do {
                try await service.createIngredient(name: name, quantity: qty,
                                                   unit: unit.isEmpty ? "pcs" : unit,
                                                   barcode: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func adjust(_ ing: Ingredient, by delta: Double) {
        Task {
            do { try await service.adjustIngredient(ing, by: delta) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func remove(_ ing: Ingredient) {
        Task {
            do { try await service.deleteIngredient(ing) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func flash(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { toast = nil }
        }
    }
}

// MARK: - Camera

/// Live barcode capture. VisionKit reads the grocery symbologies straight from
/// the camera feed; one scan reports back and closes.
struct BarcodeScannerView: View {
    let onScan: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                ScannerRepresentable(onScan: onScan)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill").font(.largeTitle)
                    Text("Scanning isn't available on this device.")
                        .font(.subheadline)
                    Text("Add the item by hand instead.")
                        .font(.caption).foregroundColor(.secondary)
                }
                .foregroundColor(.white)
                .frame(maxHeight: .infinity)
            }

            HStack {
                Button("Cancel") { onCancel() }
                    .fontWeight(.semibold)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                Spacer()
                Text("Point at the barcode")
                    .font(.caption).fontWeight(.medium)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
            }
            .padding()
        }
    }
}

private struct ScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128, .code39, .qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        try? controller.startScanning()
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScan: (String) -> Void
        private var handled = false

        init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            report(added)
        }

        private func report(_ items: [RecognizedItem]) {
            guard !handled else { return }
            for item in items {
                if case let .barcode(barcode) = item, let value = barcode.payloadStringValue {
                    handled = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onScan(value)
                    return
                }
            }
        }
    }
}
