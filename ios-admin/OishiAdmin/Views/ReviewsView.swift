import SwiftUI

/// Customer reviews. Submitted from the website's Reviews page; publish, hide
/// or delete them here or on the web admin — both write the same status.
struct Review: Codable, Identifiable {
    let id: UUID
    let name: String
    let email: String?
    let reviewText: String
    let rating: Int
    let status: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, email, rating, status
        case reviewText = "review_text"
        case createdAt  = "created_at"
    }
}

struct ReviewsView: View {
    @ObservedObject private var service = SupabaseService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var filter = "all"
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var busyID: UUID?
    @State private var pendingDelete: Review?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)
    private let filters = [("all", "All"), ("approved", "Published"), ("pending", "Pending"), ("rejected", "Hidden")]

    private var filtered: [Review] {
        filter == "all" ? service.reviews : service.reviews.filter { $0.status == filter }
    }

    private var averageRating: Double {
        let published = service.reviews.filter { $0.status == "approved" }
        guard !published.isEmpty else { return 0 }
        return Double(published.reduce(0) { $0 + $1.rating }) / Double(published.count)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !service.reviews.isEmpty { summaryHeader }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filters, id: \.0) { value, label in
                            let count = value == "all"
                                ? service.reviews.count
                                : service.reviews.filter { $0.status == value }.count
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) { filter = value }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(label).font(.caption)
                                        .fontWeight(filter == value ? .bold : .regular)
                                    if count > 0 {
                                        Text("\(count)").font(.caption2).fontWeight(.semibold)
                                    }
                                }
                                .foregroundColor(filter == value ? .white : gold)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(filter == value ? gold : gold.opacity(0.12))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
                .background(Color(.secondarySystemBackground))

                if isLoading && service.reviews.isEmpty {
                    Spacer()
                    ProgressView("Loading reviews…")
                    Spacer()
                } else if filtered.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 48)).foregroundColor(.secondary)
                        Text(service.reviews.isEmpty ? "No reviews yet" : "None in this filter")
                            .font(.headline).foregroundColor(.secondary)
                    }
                    Spacer()
                } else {
                    List(filtered) { review in
                        reviewRow(review)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }
                    .listStyle(.plain)
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Reviews")
            .adminBackButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Couldn't Load Reviews", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unknown error")
            }
            .alert("Delete Review?", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ), presenting: pendingDelete) { review in
                Button("Delete", role: .destructive) { delete(review) }
                Button("Cancel", role: .cancel) {}
            } message: { review in
                Text("This permanently removes the review from \(review.name). This cannot be undone.")
            }
            .task { await load() }
        }
    }

    private var summaryHeader: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.1f", averageRating))
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(gold)
                stars(Int(averageRating.rounded()))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(service.reviews.filter { $0.status == "approved" }.count) published")
                    .font(.subheadline).fontWeight(.medium)
                let pending = service.reviews.filter { $0.status == "pending" }.count
                if pending > 0 {
                    Text("\(pending) waiting for approval")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            Spacer()
        }
        .padding()
        .background(Color(.systemBackground))
    }

    @ViewBuilder
    private func reviewRow(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(review.name).font(.subheadline).fontWeight(.semibold)
                Spacer()
                stars(review.rating)
            }

            Text(review.reviewText)
                .font(.subheadline)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(formattedDate(review.createdAt))
                    .font(.caption2).foregroundColor(.secondary)
                statusBadge(review.status)
                Spacer()
                if busyID == review.id {
                    ProgressView()
                } else {
                    if review.status != "approved" {
                        moderationButton("Publish", color: .green) {
                            setStatus(review, "approved")
                        }
                    }
                    if review.status != "rejected" {
                        moderationButton("Hide", color: .secondary) {
                            setStatus(review, "rejected")
                        }
                    }
                    moderationButton("Delete", color: .red) {
                        pendingDelete = review
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func moderationButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2).fontWeight(.semibold)
                .foregroundColor(color)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func setStatus(_ review: Review, _ status: String) {
        busyID = review.id
        Task {
            do {
                try await service.setReviewStatus(id: review.id, status: status)
            } catch {
                errorMessage = error.localizedDescription
            }
            busyID = nil
        }
    }

    private func delete(_ review: Review) {
        busyID = review.id
        Task {
            do {
                try await service.deleteReview(id: review.id)
            } catch {
                errorMessage = error.localizedDescription
            }
            busyID = nil
        }
    }

    private func stars(_ rating: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.caption2)
                    .foregroundColor(i <= rating ? gold : Color(.tertiaryLabel))
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ status: String) -> some View {
        let color: Color = status == "approved" ? .green : (status == "rejected" ? .gray : .orange)
        Text(status == "approved" ? "Published" : (status == "rejected" ? "Hidden" : "Pending"))
            .font(.caption2).fontWeight(.semibold)
            .foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    private func formattedDate(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        guard let date else { return raw }
        let display = DateFormatter()
        display.dateStyle = .medium
        return display.string(from: date)
    }

    private func load() async {
        isLoading = true
        do {
            try await service.fetchReviews()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
