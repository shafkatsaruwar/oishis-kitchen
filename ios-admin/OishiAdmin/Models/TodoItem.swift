import Foundation

/// A to-do. Named TodoItem rather than Task because Swift concurrency already
/// owns that name and shadowing it makes every `Task { }` in the app ambiguous.
struct TodoItem: Codable, Identifiable {
    let id: UUID
    var title: String
    var due_date: String?
    var is_done: Bool
    let created_at: String

    enum CodingKeys: String, CodingKey {
        case id, title, due_date, is_done, created_at
    }

    /// yyyy-MM-dd read as a local date, so "today" means today here.
    var due: Date? {
        guard let due_date else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.timeZone = .current
        return fmt.date(from: due_date)
    }

    var isOverdue: Bool {
        guard !is_done, let due else { return false }
        return due < Calendar.current.startOfDay(for: Date())
    }
}
