import SwiftUI

/// A to-do list, kept deliberately thin: a line of text and a date it is due
/// by. Same table as the web's To-Do page, so a task added at the counter is
/// there on the laptop.
struct TodoListView: View {
    @EnvironmentObject var service: SupabaseService

    @State private var title = ""
    @State private var due: Date = Date()
    @State private var hasDue = false
    @State private var editing: TodoItem?
    @FocusState private var titleFocused: Bool

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    private var open: [TodoItem] { service.todos.filter { !$0.is_done } }
    private var done: [TodoItem] { service.todos.filter { $0.is_done } }
    private var overdueCount: Int { open.filter(\.isOverdue).count }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                List {
                    if service.todosUnavailable {
                        Section {
                            VStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 32)).foregroundColor(.orange)
                                Text("Set-up needed").font(.headline)
                                Text("Run supabase/tasks.sql in the Supabase SQL editor, then pull to refresh.")
                                    .font(.caption).foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                        }
                    } else if open.isEmpty && done.isEmpty {
                        Section {
                            VStack(spacing: 10) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 36))
                                    .foregroundColor(.secondary.opacity(0.4))
                                Text("Nothing to do.")
                                    .font(.subheadline).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        }
                    }

                    if !open.isEmpty {
                        Section {
                            ForEach(open) { row($0) }
                        } header: {
                            HStack {
                                Text("To do")
                                if overdueCount > 0 {
                                    Spacer()
                                    Text("\(overdueCount) overdue")
                                        .foregroundColor(.red)
                                        .fontWeight(.semibold)
                                }
                            }
                            .textCase(nil)
                        }
                    }

                    if !done.isEmpty {
                        Section {
                            ForEach(done) { row($0) }
                        } header: { Text("Done ✓") }
                    }

                    // Spacer so the last row clears the input bar.
                    Section { Color.clear.frame(height: 96) }
                        .listRowBackground(Color.clear)
                        .listSectionSeparator(.hidden)
                }
                .listStyle(.insetGrouped)
                .scrollDismissesKeyboard(.immediately)

                inputBar
            }
            .navigationTitle("To-Do")
            .adminBackButton()
            .sheet(item: $editing) { item in
                TodoEditor(item: item) { newTitle, newDue in
                    Task { try? await service.updateTodo(item, title: newTitle, due: newDue) }
                    editing = nil
                } onCancel: {
                    editing = nil
                }
            }
            .task { await service.fetchTodos() }
            .refreshable { await service.fetchTodos() }
        }
    }

    // MARK: - Row

    @ViewBuilder
    private func row(_ item: TodoItem) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { try? await service.toggleTodo(item) }
            } label: {
                Image(systemName: item.is_done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(item.is_done ? .green : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                editing = item
            } label: {
                HStack {
                    Text(item.title)
                        .font(.body)
                        .strikethrough(item.is_done)
                        .foregroundColor(item.is_done ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if let label = dueLabel(item) {
                        Text(label.text)
                            .font(.caption).fontWeight(.medium)
                            .foregroundColor(label.color)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(label.color.opacity(0.12)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { try? await service.deleteTodo(item) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// "Overdue · Aug 21", "Today", "Tomorrow", "Thu Aug 28" — same wording as the web.
    private func dueLabel(_ item: TodoItem) -> (text: String, color: Color)? {
        guard let due = item.due else { return nil }
        if item.is_done {
            return (due.formatted(.dateTime.month(.abbreviated).day()), .secondary)
        }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: due).day ?? 0
        let short = due.formatted(.dateTime.month(.abbreviated).day())
        if days < 0 { return ("Overdue · \(short)", .red) }
        if days == 0 { return ("Today", .orange) }
        if days == 1 { return ("Tomorrow", .secondary) }
        if days <= 6 {
            return (due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), .secondary)
        }
        return (short, .secondary)
    }

    // MARK: - Input bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                HStack {
                    // A deadline is optional; the toggle keeps the picker out of
                    // the way for the many tasks that do not have one.
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { hasDue.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: hasDue ? "calendar.badge.checkmark" : "calendar")
                            Text(hasDue ? due.formatted(.dateTime.month(.abbreviated).day()) : "No deadline")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.caption).fontWeight(.medium)
                        .foregroundColor(hasDue ? .orange : .secondary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(
                            (hasDue ? Color.orange.opacity(0.12) : Color(.secondarySystemBackground))
                        )
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if hasDue {
                        DatePicker("", selection: $due, displayedComponents: .date)
                            .labelsHidden()
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    TextField("What needs doing?", text: $title)
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onSubmit(submit)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(20)

                    Button(action: submit) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(
                                title.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Color(.tertiarySystemBackground)
                                    : .orange
                            )
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }

    private func submit() {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        title = ""
        let dueString = hasDue ? TodoListView.dbDate(due) : nil
        Task { try? await service.addTodo(title: trimmed, due: dueString) }
    }

    /// The date column is a date, not a timestamp — send it as one.
    static func dbDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.timeZone = .current
        return fmt.string(from: date)
    }
}

// MARK: - Editor

private struct TodoEditor: View {
    let item: TodoItem
    let onSave: (String, String?) -> Void
    let onCancel: () -> Void

    @State private var title: String
    @State private var due: Date
    @State private var hasDue: Bool

    init(item: TodoItem, onSave: @escaping (String, String?) -> Void, onCancel: @escaping () -> Void) {
        self.item = item
        self.onSave = onSave
        self.onCancel = onCancel
        _title = State(initialValue: item.title)
        _due = State(initialValue: item.due ?? Date())
        _hasDue = State(initialValue: item.due != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What needs doing?", text: $title, axis: .vertical)
                        .lineLimit(1...4)
                }
                Section {
                    Toggle("Deadline", isOn: $hasDue.animation())
                    if hasDue {
                        DatePicker("Due", selection: $due, displayedComponents: .date)
                    }
                }
            }
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(
                            title.trimmingCharacters(in: .whitespaces),
                            hasDue ? TodoListView.dbDate(due) : nil
                        )
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
