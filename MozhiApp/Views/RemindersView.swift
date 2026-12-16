import SwiftUI

/// Her reminders + daily greeting switches. She proposes
/// reminders in chat (iuL confirms); iuL can also add his own
/// here directly.
struct RemindersView: View {
    @EnvironmentObject private var reminderService: ReminderService
    @Environment(\.dismiss) private var dismiss

    @State private var showNew = false
    @State private var newText = ""
    @State private var newDate = Date().addingTimeInterval(3600)

    var body: some View {
        NavigationStack {
            Form {
                Section("通知") {
                    Text(reminderService.statusLine)
                        .font(.subheadline)
                    if reminderService.authorization == .notDetermined {
                        Button("允许通知") {
                            Task { await reminderService.requestAuthorization() }
                        }
                    }
                }

                Section("早晚来找你") {
                    Toggle("早上问候（8:00–11:00 里随机）",
                           isOn: $reminderService.morningGreetingEnabled)
                    Toggle("晚上问候（19:00–21:30 里随机）",
                           isOn: $reminderService.eveningGreetingEnabled)
                    Text("到点她会发一条通知，点开进聊天，她主动跟你说话。时间每天随机，不固定。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("提醒") {
                    let upcoming = reminderService.listReminders()
                    if upcoming.isEmpty {
                        Text("还没有提醒。和她说「明天九点提醒我……」，她会先问你点头再设。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(upcoming) { reminder in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reminder.text)
                                Text(reminder.fireDate.formatted(date: .abbreviated, time: .shortened)
                                     + (reminder.proposedByHer ? " · 她设的" : ""))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .swipeActions {
                            Button("删掉", role: .destructive) {
                                reminderService.cancelReminder(id: reminder.id)
                            }
                        }
                    }
                    Button("自己加一条") { showNew = true }
                }
            }
            .navigationTitle("提醒与问候")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showNew) {
                NavigationStack {
                    Form {
                        TextField("提醒什么", text: $newText)
                        DatePicker("什么时候", selection: $newDate,
                                   in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    }
                    .navigationTitle("新提醒")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showNew = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("设上") {
                                let text = newText.trimmingCharacters(in: .whitespaces)
                                if !text.isEmpty {
                                    Task {
                                        _ = await reminderService.addReminder(
                                            text: text, fireDate: newDate,
                                            proposedByHer: false)
                                    }
                                }
                                newText = ""
                                showNew = false
                            }
                            .disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .task { await reminderService.refreshAuthorization() }
        }
    }
}
