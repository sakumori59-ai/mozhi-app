import SwiftUI

/// "今日": today's open items in one place — unfinished
/// checklist lines across her files plus today's reminders.
/// Tapping a checklist line toggles it in its file.
struct TodayView: View {
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var reminderService: ReminderService
    @Environment(\.dismiss) private var dismiss

    struct OpenItem: Identifiable {
        var id: String { "\(file.name)#\(lineIndex)" }
        let file: CreatedFile
        let lineIndex: Int
        let text: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section("今天的提醒") {
                    let todays = todaysReminders
                    if todays.isEmpty {
                        Text("今天没有提醒。和她说「提醒我……」就能加。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(todays) { reminder in
                        HStack {
                            Image(systemName: "bell")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reminder.text)
                                Text(reminder.fireDate.formatted(date: .omitted, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("还没做完的") {
                    let items = openItems
                    if items.isEmpty {
                        Text("清单都勾完了，今天清清爽爽。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items) { item in
                        Button {
                            creationTools.toggleChecklistItem(file: item.file,
                                                              lineIndex: item.lineIndex)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "square")
                                    .foregroundStyle(Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.text)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Text(item.file.name)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("今日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { creationTools.refresh() }
        }
    }

    private var todaysReminders: [MozhiReminder] {
        reminderService.listReminders().filter {
            Calendar.current.isDateInToday($0.fireDate)
        }
    }

    private var openItems: [OpenItem] {
        var items: [OpenItem] = []
        for file in creationTools.files where file.isChecklist {
            guard let text = try? creationTools.readFile(name: file.name) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("- [ ]") {
                    let itemText = String(trimmed.dropFirst(5))
                        .trimmingCharacters(in: .whitespaces)
                    items.append(OpenItem(file: file, lineIndex: index, text: itemText))
                }
            }
        }
        return items
    }
}
