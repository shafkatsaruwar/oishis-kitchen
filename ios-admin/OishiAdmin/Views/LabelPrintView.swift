import SwiftUI
import CoreImage

struct LabelPrintView: View {
    /// nil when printing a standalone batch — prep, freezer stock, market trays.
    let order: Order?
    @ObservedObject private var menu = MenuService.shared
    @Environment(\.dismiss) private var dismiss

    /// One line of the run. Seeded from the order's items, or built by hand.
    struct Pick: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var note: String?
        var count: Int
        /// What this dish's scan code rings up at, held as typed so "12." is not
        /// reformatted under the cursor. Seeded from the menu when there is a price.
        var priceText: String = ""

        init(name: String, note: String?, count: Int, price: Double? = nil) {
            self.name = name
            self.note = note
            self.count = count
            self.priceText = price.map { String(format: "%.2f", $0) } ?? ""
        }

        /// "12.5", " 12 " and "12,50" are prices; "", "0" and "abc" are not. A scan
        /// code must never ring up at $0, so all of those read as no price.
        static func parse(_ text: String) -> Double? {
            // The box already shows a "$", but a typed one is still a price.
            let cleaned = text
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespaces)
            guard let value = Double(cleaned), value.isFinite, value > 0 else { return nil }
            return value
        }

        /// Nil until there is a usable price.
        var price: Double? { Self.parse(priceText) }
    }

    @State private var picks: [Pick] = []
    @State private var showPaperCheck = false
    @State private var showDishPicker = false
    @State private var customName = ""
    @State private var customPrice = ""
    private enum AddField { case name, price }
    @FocusState private var addFocus: AddField?

    private var canAddCustom: Bool {
        !customName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Adds the dish typed in by hand, with its price if one was typed.
    private func addCustomDish() {
        let name = customName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let price = Pick.parse(customPrice)
        picks.append(Pick(name: name, note: nil, count: 1, price: price))
        // A price typed in is for the scan code, so the code goes on. Left off, the
        // price would be ignored and the labels would print with nothing to scan.
        if price != nil { includeScanCode = true }
        customName = ""
        customPrice = ""
        addFocus = nil
    }
    @State private var batchDate: Date? = nil
    @State private var batchTime: Date? = nil
    /// Mela mode: put a scan code on every label so the register can ring the
    /// box up by scanning the sticker.
    @State private var includeScanCode = false
    /// Slots (0-based, left-to-right then down) already peeled off the sheet in the printer
    @State private var usedSlots: Set<Int> = []

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    /// The price, wherever it shows — the box it is typed in and the sticker it prints
    /// on. One colour used for nothing else, so a red number is always the price.
    private let crimson = Color(red: 0.863, green: 0.078, blue: 0.235)
    private let labelsPerPage = 10 // 2 cols × 5 rows, Avery 5163 / 8163 compatible

    /// 4" × 2" at 72 DPI — one label.
    private let labelSize = CGSize(width: 288, height: 144)

    typealias LabelContent = (name: String, note: String?, date: String?, time: String?,
                              qr: String?, orderNumber: String?, price: String?)

    /// What a scan code on the label carries. Name and price travel with the
    /// box, so a label printed this morning sells at this morning's price even
    /// if the menu changes — the sticker is the price tag.
    static func scanPayload(name: String, price: Double) -> String {
        // The bar is the separator the register splits on, so it cannot be in a name.
        "OK|\(name.replacingOccurrences(of: "|", with: "-"))|\(String(format: "%.2f", price))"
    }

    init(order: Order? = nil) {
        self.order = order
    }

    private var isStandalone: Bool { order == nil }

    /// Printed above the pickup block, same as the web label. Nil on a
    /// standalone run, where the line is simply absent rather than empty.
    private var labelOrderNumber: String? { order?.orderNumber }

    private var totalLabels: Int { picks.reduce(0) { $0 + $1.count } }

    /// Date and time printed on every label of this run.
    private var labelDate: String? {
        if let order { return order.pickupDate }
        guard let batchDate else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: batchDate)
    }

    private var labelTime: String? {
        if let order { return order.pickupTime.flatMap { $0.isEmpty ? nil : $0 } }
        guard let batchTime else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: batchTime)
    }

    /// Slots still free on the part-used sheet already in the printer.
    private var freeOnFirstSheet: Int { labelsPerPage - usedSlots.count }

    private var sheetIsFull: Bool { usedSlots.count >= labelsPerPage }

    private var pagesNeeded: Int {
        guard totalLabels > 0 else { return 0 }
        if totalLabels <= freeOnFirstSheet { return 1 }
        let remainder = totalLabels - freeOnFirstSheet
        return 1 + Int(ceil(Double(remainder) / Double(labelsPerPage)))
    }

    /// Which slot on the first sheet receives which label of this run — drives the
    /// numbers shown in the sheet map.
    private var firstSheetAssignment: [Int: Int] {
        var map: [Int: Int] = [:]
        var placed = 0
        for slot in 0..<labelsPerPage where !usedSlots.contains(slot) {
            guard placed < totalLabels else { break }
            placed += 1
            map[slot] = placed
        }
        return map
    }

    var body: some View {
        NavigationStack {
            List {
                // Instructions
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "printer.fill")
                            .font(.title2)
                            .foregroundColor(gold)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(isStandalone ? "Print a label batch" : "Set labels per dish")
                                .font(.subheadline).fontWeight(.semibold)
                            Text(isStandalone
                                 ? "Not tied to an order. Prints on 4\"×2\" label sheets (Avery 5163 / 8163), 10 per page."
                                 : "One label per dish. Prints on 4\"×2\" label sheets (Avery 5163 / 8163), 10 per page.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }

                // Per-dish label counts
                Section("DISHES") {
                    ForEach($picks) { $pick in
                        pickRow($pick)
                    }
                    .onDelete { picks.remove(atOffsets: $0) }

                    if isStandalone {
                        Button {
                            showDishPicker = true
                        } label: {
                            Label("Add from menu", systemImage: "plus.circle.fill")
                                .foregroundColor(gold)
                        }

                        HStack(spacing: 10) {
                            // Return on the keyboard walks name -> price -> added, so a dish
                            // can be keyed in without reaching for the button.
                            TextField("Or type any name", text: $customName)
                                .font(.subheadline)
                                .focused($addFocus, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { addFocus = .price }
                            // The price goes in with the name, so a dish typed by hand
                            // scans at the right price the first time.
                            HStack(spacing: 2) {
                                Text("$").foregroundColor(.secondary)
                                TextField("Price", text: $customPrice)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .fontWeight(.heavy)
                                    .foregroundColor(crimson)
                                    .frame(width: 64)
                                    .focused($addFocus, equals: .price)
                                    .submitLabel(.done)
                                    .onSubmit { addCustomDish() }
                            }
                            .font(.subheadline)
                            // Borderless, so only the button itself takes the tap and not
                            // the whole row, and a real finger-sized target: it used to be
                            // a 26-point word sitting right beside the price box.
                            Button("Add") { addCustomDish() }
                                .buttonStyle(.borderless)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(canAddCustom ? gold : Color(.tertiaryLabel))
                                .frame(minWidth: 48, minHeight: 44)
                                .contentShape(Rectangle())
                                .disabled(!canAddCustom)
                        }
                    }
                }

                // Optional pickup stamp for a standalone batch
                if isStandalone {
                    Section("PICKUP DATE & TIME (OPTIONAL)") {
                        Toggle("Print a pickup date", isOn: Binding(
                            get: { batchDate != nil },
                            set: { batchDate = $0 ? Date() : nil }
                        )).tint(gold)
                        if batchDate != nil {
                            DatePicker("Date", selection: Binding(
                                get: { batchDate ?? Date() },
                                set: { batchDate = $0 }
                            ), displayedComponents: .date)
                        }

                        Toggle("Print a pickup time", isOn: Binding(
                            get: { batchTime != nil },
                            set: { batchTime = $0 ? Date() : nil }
                        )).tint(gold)
                        if batchTime != nil {
                            DatePicker("Time", selection: Binding(
                                get: { batchTime ?? Date() },
                                set: { batchTime = $0 }
                            ), displayedComponents: .hourAndMinute)
                        }
                    }
                }

                if isStandalone {
                    Section("SELL AT A STALL") {
                        Toggle("Print a scan code", isOn: $includeScanCode).tint(gold)
                        if includeScanCode {
                            Text("Each dish rings up at the price in its own box above, so a Half Tray and a Full Tray can differ. The price prints big and red on the label. Stick a label on each box, then tap Scan label on the Register.")
                                .font(.caption).foregroundColor(.secondary)
                            if !pricesComplete {
                                Label("Every dish needs a price before it can print.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).fontWeight(.semibold).foregroundColor(.red)
                            }
                        }
                    }
                }

                // Sheet map — skip labels already peeled off
                Section("SHEET IN THE PRINTER") {
                    Text("Tap any labels you've already used. Printing starts at the first free one.")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    // Plain stacks rather than a LazyVGrid: lazy containers inside a
                    // List row can measure as zero height and take the section with them.
                    VStack(spacing: 8) {
                        ForEach(0..<(labelsPerPage / 2), id: \.self) { row in
                            HStack(spacing: 8) {
                                slotCell(row * 2)
                                slotCell(row * 2 + 1)
                            }
                        }
                    }
                    .padding(.vertical, 6)

                    if sheetIsFull {
                        Label("This sheet is full — load a fresh one and clear the map.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }

                    if !usedSlots.isEmpty {
                        Button("Clear — fresh sheet") { usedSlots.removeAll() }
                            .font(.caption)
                            .foregroundColor(gold)
                    }
                }

                // Label preview
                Section("LABEL PREVIEW") {
                    labelPreviewCard()
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }

                // Summary
                Section {
                    HStack {
                        Text("Total labels")
                        Spacer()
                        Text("\(totalLabels)")
                            .font(.headline).foregroundColor(gold)
                    }
                    HStack {
                        Text("Sheets needed")
                        Spacer()
                        Text(pagesNeeded == 0 ? "—" : "\(pagesNeeded) sheet\(pagesNeeded == 1 ? "" : "s")")
                            .foregroundColor(.secondary)
                    }
                    if !usedSlots.isEmpty && !sheetIsFull {
                        HStack {
                            Text("Starts at position")
                            Spacer()
                            Text("\((0..<labelsPerPage).first { !usedSlots.contains($0) }.map { $0 + 1 } ?? 1)")
                                .foregroundColor(.secondary).monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("Print Labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showPaperCheck = true } label: {
                        Label("Print", systemImage: "printer.fill")
                            .fontWeight(.semibold)
                    }
                    .foregroundColor(canPrint ? gold : Color(.tertiaryLabel))
                    .disabled(!canPrint)
                }
            }
            .alert("Label paper loaded?", isPresented: $showPaperCheck) {
                Button("Cancel", role: .cancel) {}
                Button("Proceed") { printLabels() }
            } message: {
                Text(printConfirmationMessage)
            }
            .onAppear {
                guard picks.isEmpty, let order else { return }
                // One per dish, not one per portion — eight containers of
                // biryani go out under one label, so seeding from the order
                // quantity meant dialling it back down every time.
                picks = order.items.map {
                    Pick(name: $0.name,
                         note: $0.specialInstructions.flatMap { n in n.isEmpty ? nil : n },
                         count: 1)
                }
            }
            .sheet(isPresented: $showDishPicker) {
                LabelDishPicker(menu: menu) { name, note, price in
                    picks.append(Pick(name: name, note: note, count: 1, price: price))
                }
            }
            .task {
                if isStandalone && menu.items.isEmpty { await menu.fetchItems() }
            }
        }
    }

    private var canPrint: Bool { totalLabels > 0 && !sheetIsFull && pricesComplete }

    private var printConfirmationMessage: String {
        let labelWord = totalLabels == 1 ? "label" : "labels"
        let sheetWord = pagesNeeded == 1 ? "sheet" : "sheets"
        var message = "This prints \(totalLabels) \(labelWord) on \(pagesNeeded) \(sheetWord)."
        if let firstFree = (0..<labelsPerPage).first(where: { !usedSlots.contains($0) }), !usedSlots.isEmpty {
            message += " Skipping \(usedSlots.count) used, starting at position \(firstFree + 1)."
        }
        message += " Load your 4\"×2\" label sheets (Avery 5163 / 8163) before continuing — plain paper will waste the job."
        return message
    }

    // MARK: - Sheet map cell

    @ViewBuilder
    private func slotCell(_ slot: Int) -> some View {
        let isUsed = usedSlots.contains(slot)
        let labelNumber = firstSheetAssignment[slot]

        Button {
            if isUsed { usedSlots.remove(slot) } else { usedSlots.insert(slot) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isUsed ? Color(.tertiarySystemFill)
                                 : (labelNumber != nil ? gold.opacity(0.18) : Color(.secondarySystemBackground)))
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isUsed ? Color(.separator) : (labelNumber != nil ? gold : Color(.separator)),
                        style: StrokeStyle(lineWidth: 1, dash: isUsed ? [3, 3] : [])
                    )

                if isUsed {
                    Image(systemName: "xmark")
                        .font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary)
                } else if let number = labelNumber {
                    Text("\(number)")
                        .font(.caption).fontWeight(.bold).monospacedDigit()
                        .foregroundColor(gold)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 42)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Dish Row

    @ViewBuilder
    private func pickRow(_ pick: Binding<Pick>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(pick.wrappedValue.name).font(.body)
                    // In order mode the note is the customer's spice choice, so it
                    // stays read-only — a label shouldn't contradict what was ordered.
                    if !isStandalone, let note = pick.wrappedValue.note, !note.isEmpty {
                        Text(note).font(.caption).foregroundColor(.secondary).italic()
                    }
                }

                Spacer()

                // Custom +/- stepper so the count is large and readable
                HStack(spacing: 12) {
                    Button {
                        pick.wrappedValue.count = max(0, pick.wrappedValue.count - 1)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title3)
                            .foregroundColor(pick.wrappedValue.count > 0 ? gold : Color(.tertiaryLabel))
                    }
                    .buttonStyle(.plain)

                    Text("\(pick.wrappedValue.count)")
                        .font(.title3).fontWeight(.bold)
                        .monospacedDigit()
                        .frame(minWidth: 28, alignment: .center)

                    Button {
                        pick.wrappedValue.count = min(200, pick.wrappedValue.count + 1)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundColor(gold)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Each dish has its own price, so each row carries its own box. Red until
            // it holds a real price, because an empty one would ring up at nothing.
            if isStandalone && includeScanCode {
                HStack(spacing: 6) {
                    Text("Price").font(.subheadline).foregroundColor(.secondary)
                    Spacer()
                    Text("$").foregroundColor(.secondary)
                    TextField("0.00", text: pick.priceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                        // Big, heavy and crimson, the way it prints on the label.
                        .font(.title3.weight(.heavy))
                        .foregroundColor(crimson)
                        .frame(width: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(pick.wrappedValue.price == nil ? Color.red : Color.clear, lineWidth: 1.5))
                }
            }

            if isStandalone {
                TextField("Note under the name (optional)", text: Binding(
                    get: { pick.wrappedValue.note ?? "" },
                    set: { pick.wrappedValue.note = $0.isEmpty ? nil : $0 }
                ))
                .font(.caption)
                .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.vertical, 4)
    }


    // MARK: - Preview Card (scaled-down label)

    @ViewBuilder
    private func labelPreviewCard() -> some View {
        // Rendered with the same `drawLabel` used for printing, so the preview is
        // pixel-for-pixel what comes out of the printer.
        let first = picks.first
        Image(uiImage: renderLabelImage((
            name: first?.name ?? "Dish Name",
            note: first.flatMap(labelNote(for:)),
            date: labelDate,
            time: labelTime,
            qr: scanPayload(for: first),
            orderNumber: labelOrderNumber,
            price: first.flatMap(labelPrice(for:))
        )))
        .resizable()
        .aspectRatio(labelSize.width / labelSize.height, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)

        Text("Actual label: 4\" × 2\" — fits standard Avery 5163/8163 sheets")
            .font(.caption2)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 4)
    }

    /// The scan code for a line, when the batch is being priced for a stall.
    private func scanPayload(for pick: Pick?) -> String? {
        guard includeScanCode, let pick, let price = pick.price else { return nil }
        // The full name, size included. The label prints without the tray size, but
        // the ticket the scan builds should say what was sold.
        return Self.scanPayload(name: pick.name.trimmingCharacters(in: .whitespaces), price: price)
    }

    /// Under the name. On a stall label that is the tray size ahead of any note typed
    /// in. The price is not part of it: it gets its own big line (`labelPrice`).
    private func labelNote(for pick: Pick) -> String? {
        guard includeScanCode, pick.price != nil else { return pick.note }
        let parts: [String?] = [Self.traySize(pick.name), pick.note]
        let line = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// What the sticker shows as its price — the same number the scan code rings up.
    /// Stall labels only; a label for the freezer has no price on it.
    private func labelPrice(for pick: Pick) -> String? {
        guard includeScanCode, let price = pick.price else { return nil }
        return String(format: "$%.2f", price)
    }

    /// "Half Tray" or "Full Tray" when the dish name carries one. The printed name
    /// drops it, and two trays at two prices must still be told apart on the sticker.
    private static func traySize(_ name: String) -> String? {
        guard let range = name.range(of: #"(Full|Half) Tray"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        return String(name[range])
    }

    /// A scan code must never ring up at $0, so with codes on, every dish that is
    /// going to print needs a price of its own.
    private var pricesComplete: Bool {
        !includeScanCode || picks.filter { $0.count > 0 }.allSatisfy { $0.price != nil }
    }

    private func renderLabelImage(_ label: LabelContent) -> UIImage {
        UIGraphicsImageRenderer(size: labelSize).image { ctx in
            drawLabel(label, in: CGRect(origin: .zero, size: labelSize), ctx: ctx.cgContext)
        }
    }

    // MARK: - Print

    private func printLabels() {
        let pdfData = generateLabelPDF()

        let pc = UIPrintInteractionController.shared
        let pi = UIPrintInfo(dictionary: nil)
        pi.outputType  = .general
        pi.orientation = .portrait
        pi.jobName     = order.map { "Oishi Labels · Order #\($0.orderNumber)" } ?? "Oishi Labels"
        pc.printInfo   = pi
        pc.printingItem = pdfData

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = scene.keyWindow?.rootViewController else { return }
        var topVC = rootVC
        while let p = topVC.presentedViewController { topVC = p }

        pc.present(from: topVC.view.bounds, in: topVC.view, animated: true)
    }

    // MARK: - PDF Generation

    private func generateLabelPDF() -> Data {
        // Exact sheet measurements (at 72 DPI):
        // Label: 4"×2", Sheet: 8.5"×11", Top/Bottom: 0.5", Left/Right: 0.15", H-gap: 0.2", V-gap: 0"
        let pageW: CGFloat  = 612    // 8.5"
        let pageH: CGFloat  = 792    // 11"
        let lblW            = labelSize.width   // 4"
        let lblH            = labelSize.height  // 2"
        let cols            = 2
        let rows            = 5
        let leftMargin: CGFloat = 10.8  // 0.15"
        let topMargin: CGFloat  = 36    // 0.5"
        let colGap: CGFloat     = 14.4  // 0.2" horizontal spacing

        // Flatten to one array of labels
        var labels: [LabelContent] = []
        for pick in picks {
            let payload = scanPayload(for: pick)
            for _ in 0..<pick.count {
                labels.append((pick.name, labelNote(for: pick), labelDate, labelTime, payload,
                               labelOrderNumber, labelPrice(for: pick)))
            }
        }

        let renderer = UIGraphicsPDFRenderer(
            bounds: CGRect(x: 0, y: 0, width: pageW, height: pageH)
        )
        return renderer.pdfData { ctx in
            var idx = 0
            var isFirstPage = true
            while idx < labels.count {
                ctx.beginPage()
                for slot in 0..<(rows * cols) {
                    guard idx < labels.count else { break }
                    // Slots already peeled off the sheet in the printer are left
                    // blank so the run lands on the labels that are still there
                    if isFirstPage && usedSlots.contains(slot) { continue }

                    let row = slot / cols
                    let col = slot % cols
                    let x = leftMargin + CGFloat(col) * (lblW + colGap)
                    let y = topMargin  + CGFloat(row) * lblH
                    drawLabel(labels[idx],
                              in: CGRect(x: x, y: y, width: lblW, height: lblH),
                              ctx: ctx.cgContext)
                    idx += 1
                }
                isFirstPage = false
            }
        }
    }

    /// Layout: gold capsule across the top, logo boxed on the left, dish name and
    /// note filling the middle, pickup date in its own box on the right.
    /// Renders a payload as a crisp QR for print.
    private static func qrImage(_ payload: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        // Scale up before rasterising or the print comes out blurry
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// The tray size matters on the invoice, not on the container — labels read
    /// "Chicken Biryani", not "Chicken Biryani (Full Tray)".
    private static func cleanLabelName(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s*\((?:Full|Half) Tray\)\s*"#,
                                  with: " ",
                                  options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    private func drawLabel(_ label: LabelContent, in r: CGRect, ctx: CGContext) {
        let label: LabelContent = (name: Self.cleanLabelName(label.name), note: label.note,
                                   date: label.date, time: label.time, qr: label.qr,
                                   orderNumber: label.orderNumber, price: label.price)
        let goldUI   = UIColor(red: 0.788, green: 0.659, blue: 0.298, alpha: 1)
        // Same crimson as the price box in the list. Nothing else on the label uses it.
        let crimsonUI = UIColor(red: 0.863, green: 0.078, blue: 0.235, alpha: 1)
        let hairline = UIColor(white: 0.87, alpha: 1)
        let subtle   = UIColor(white: 0.55, alpha: 1)
        let pad: CGFloat = 9

        // Card
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(r)
        ctx.setStrokeColor(hairline.cgColor)
        ctx.setLineWidth(0.6)
        ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 9).cgPath)
        ctx.strokePath()

        // Gold capsule
        let barH: CGFloat = 7
        let barRect = CGRect(x: r.minX + pad, y: r.minY + 5, width: r.width - pad * 2, height: barH)
        ctx.setFillColor(goldUI.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: barH / 2).cgPath)
        ctx.fillPath()

        let contentTop    = barRect.maxY + 7
        let contentBottom = r.maxY - pad
        let contentH      = contentBottom - contentTop

        // Logo, boxed, left
        let logoSide = min(66, contentH)
        let logoRect = CGRect(x: r.minX + pad,
                              y: contentTop + (contentH - logoSide) / 2,
                              width: logoSide, height: logoSide)
        ctx.setStrokeColor(hairline.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: logoRect, cornerRadius: 6).cgPath)
        ctx.strokePath()
        UIImage(named: "OishiLogo")?.draw(in: logoRect.insetBy(dx: 3, dy: 3))

        // A scan code owns the right side when the batch is priced for a stall
        var textRight = r.maxX - pad
        if let payload = label.qr, let qr = Self.qrImage(payload) {
            let side: CGFloat = min(62, contentH)
            let box = CGRect(x: r.maxX - pad - side,
                             y: contentTop + (contentH - side) / 2,
                             width: side, height: side)
            qr.draw(in: box)
            textRight = box.minX - 8
        } else if label.date != nil || label.time != nil || label.orderNumber != nil {
            let capAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9), .foregroundColor: subtle
            ]
            let valAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: subtle
            ]

            // Heavier and darker than the pickup text, and first in the block:
            // matching a container back to an order is what this corner is for.
            let orderAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                .foregroundColor: UIColor(white: 0.29, alpha: 1)
            ]

            var lines: [(NSString, [NSAttributedString.Key: Any])] = []
            if let number = label.orderNumber {
                lines.append(("#\(number)" as NSString, orderAttrs))
            }
            if label.date != nil || label.time != nil {
                lines.append(("Pickup" as NSString, capAttrs))
            }
            if let date = label.date { lines.append((date as NSString, valAttrs)) }
            if let time = label.time { lines.append((time as NSString, valAttrs)) }

            let sizes = lines.map { $0.0.size(withAttributes: $0.1) }
            let lineGap: CGFloat = 2
            let blockW = sizes.map(\.width).max() ?? 0
            let blockH = sizes.map(\.height).reduce(0, +) + lineGap * CGFloat(lines.count - 1)

            var y = contentTop + (contentH - blockH) / 2
            for (line, attrs) in lines {
                let size = line.size(withAttributes: attrs)
                line.draw(at: CGPoint(x: r.maxX - pad - size.width, y: y), withAttributes: attrs)
                y += size.height + lineGap
            }

            textRight = r.maxX - pad - blockW - 12
        }

        // Dish name + note, left-aligned in the middle column
        let textLeft  = logoRect.maxX + 10
        let textWidth = max(40, textRight - textLeft)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byWordWrapping

        let noteAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.italicSystemFont(ofSize: 10),
            .foregroundColor: subtle,
            .paragraphStyle: paragraph
        ]
        let noteStr    = label.note.map { $0 as NSString }
        let noteHeight = noteStr.map {
            $0.boundingRect(with: CGSize(width: textWidth, height: 40),
                            options: [.usesLineFragmentOrigin],
                            attributes: noteAttrs, context: nil).height
        } ?? 0

        // The price, when there is one: the biggest and boldest thing on the sticker,
        // in a colour of its own, so nobody has to hunt for it. It is sized first and
        // the name gives way to it, not the other way round.
        let priceStr = label.price.map { $0 as NSString }
        var priceAttrs: [NSAttributedString.Key: Any] = [:]
        var priceSize = CGSize.zero
        if let priceStr {
            for size in stride(from: CGFloat(34), through: 16, by: -2) {
                priceAttrs = [
                    .font: UIFont.systemFont(ofSize: size, weight: .heavy),
                    .foregroundColor: crimsonUI
                ]
                priceSize = priceStr.size(withAttributes: priceAttrs)
                if priceSize.width <= textWidth { break }
            }
        }
        let priceBlock: CGFloat = priceStr == nil ? 0 : priceSize.height + 2
        let noteBlock: CGFloat  = noteHeight > 0 ? noteHeight + 3 : 0

        // Shrink the name until it fits the column in at most two lines
        let nameStr = label.name as NSString
        var nameAttrs: [NSAttributedString.Key: Any] = [:]
        var nameHeight: CGFloat = 0
        for size in stride(from: CGFloat(28), through: 12, by: -2) {
            nameAttrs = [
                .font: UIFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph
            ]
            nameHeight = nameStr.boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin],
                attributes: nameAttrs, context: nil
            ).height
            if nameHeight <= size * 2.4 && nameHeight + priceBlock + noteBlock <= contentH { break }
        }

        let blockH = nameHeight + priceBlock + noteBlock
        let nameY  = contentTop + (contentH - blockH) / 2
        nameStr.draw(in: CGRect(x: textLeft, y: nameY, width: textWidth, height: nameHeight),
                     withAttributes: nameAttrs)

        var nextY = nameY + nameHeight
        if let priceStr {
            priceStr.draw(at: CGPoint(x: textLeft, y: nextY + 2), withAttributes: priceAttrs)
            nextY += priceBlock
        }
        if let noteStr {
            noteStr.draw(in: CGRect(x: textLeft, y: nextY + 3,
                                    width: textWidth, height: noteHeight),
                         withAttributes: noteAttrs)
        }
    }
}

// MARK: - Dish picker for standalone batches

/// Picks a dish off the live menu for a label batch. Read-only over the menu —
/// nothing here changes what customers see.
private struct LabelDishPicker: View {
    @ObservedObject var menu: MenuService
    let onPick: (String, String?, Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    /// Categories opened by hand. Empty to start with, so every category is closed
    /// and the picker is a short list of headings, not one long scroll. This is a
    /// sheet, so each time it is shown it starts closed again.
    @State private var expanded: Set<String> = []

    private let spiceLabels = ["No Spice", "Mild", "Medium", "Spicy", "Extra Hot"]

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let price: Double
    }

    /// One entry per size, named and priced the way the Register rings it, so a
    /// label for a Half Tray carries the Half Tray price. A dish with no sizes is a
    /// single entry at its own price.
    private func entries(for item: MenuItem) -> [Entry] {
        var out: [Entry] = []
        for opt in item.options ?? [] {
            out.append(Entry(id: "opt:\(opt.name)", name: "\(item.name) - \(opt.name)", price: opt.price))
        }
        for tray in item.trayOptions ?? [] {
            out.append(Entry(id: "tray:\(tray.name):\(tray.label)",
                             name: "\(tray.name) (\(tray.label))", price: tray.price))
        }
        if out.isEmpty { out.append(Entry(id: "base", name: item.name, price: item.price)) }
        return out
    }

    private var groups: [MenuService.CategoryGroup] {
        menu.categories.compactMap { group in
            let items = group.items.filter {
                searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText)
            }
            guard !items.isEmpty else { return nil }
            var g = group
            g.items = items
            return g
        }
    }

    /// Typing in the search box is asking to see dishes, so matches are shown open
    /// under a plain heading. Clear it and each category goes back to how it was.
    private var isSearching: Bool { !searchText.isEmpty }

    private func toggle(_ group: MenuService.CategoryGroup) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if expanded.contains(group.name) {
                expanded.remove(group.name)
            } else {
                expanded.insert(group.name)
            }
        }
    }

    /// The category as the first row of its card: tap anywhere on it to open or close.
    private func categoryRow(_ group: MenuService.CategoryGroup) -> some View {
        let open = expanded.contains(group.name)
        return Button { toggle(group) } label: {
            HStack(spacing: 8) {
                Text("\(group.icon) \(group.name)")
                    .font(.headline)
                    .foregroundColor(.primary)
                Spacer()
                Text("\(group.items.count)")
                    .font(.subheadline).foregroundColor(.secondary)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.name), \(group.items.count) \(group.items.count == 1 ? "dish" : "dishes")")
        .accessibilityValue(open ? "Open" : "Closed")
        .accessibilityHint(open ? "Closes this category" : "Opens this category")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func dishRows(_ group: MenuService.CategoryGroup) -> some View {
        ForEach(group.items) { item in
            ForEach(entries(for: item)) { entry in
                Button {
                    let spice = min(max(item.spiceLevel, 0), 4)
                    onPick(entry.name,
                           item.spiceLevel > 0 ? "Spice Level: \(spiceLabels[spice])" : nil,
                           entry.price)
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.name).foregroundColor(.primary)
                        Spacer()
                        Text(String(format: "$%.2f", entry.price))
                            .foregroundColor(.secondary).monospacedDigit()
                        Image(systemName: "plus.circle.fill")
                            .foregroundColor(Color(red: 0.788, green: 0.659, blue: 0.298))
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups) { group in
                    if isSearching {
                        Section("\(group.icon) \(group.name)") {
                            dishRows(group)
                        }
                    } else {
                        Section {
                            categoryRow(group)
                            if expanded.contains(group.name) {
                                dishRows(group)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "Search dishes")
            .navigationTitle("Add Dish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .overlay {
                if menu.isLoading && menu.items.isEmpty {
                    ProgressView("Loading menu…")
                }
            }
        }
    }
}
