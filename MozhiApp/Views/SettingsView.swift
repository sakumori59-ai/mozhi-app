import SwiftUI

/// Settings stub: memory-pack version + sync, model slot status,
/// theme preview. Real model download/management lands with the
/// llama.cpp wiring (docs/llama-integration-plan.md).
struct SettingsView: View {
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss

    @State private var modelChoice = "Q6"

    var body: some View {
        NavigationStack {
            Form {
                Section("记忆包") {
                    Text(memoryPackStore.statusLine)
                        .font(.subheadline)
                    if let pack = memoryPackStore.pack {
                        LabeledContent("包版本", value: "v\(pack.packVersion)")
                        LabeledContent("事实卡 / 核心卡 / 示例",
                                       value: "\(pack.factCardVersion) / \(pack.coreCardVersion) / \(pack.examplesVersion)")
                        LabeledContent("生成时间", value: pack.generatedAt)
                    }
                    Button {
                        Task { await memoryPackStore.syncNow() }
                    } label: {
                        if memoryPackStore.isSyncing {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("同步中……")
                            }
                        } else {
                            Text("同步最新记忆包")
                        }
                    }
                    .disabled(memoryPackStore.isSyncing)
                }

                Section("模型") {
                    Picker("4B 量化档位", selection: $modelChoice) {
                        Text("Q6（约 3.2GB）").tag("Q6")
                        Text("Q4_K_M（约 2.5GB）").tag("Q4_K_M")
                    }
                    Text("模型文件还没装到手机上。装法见随包说明：下载 GGUF 后放进「文件」App 里莫栀的 Documents，或等内置下载接好。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("外观") {
                    LabeledContent("当前", value: theme.isDay ? "白天（06:30–18:30）" : "夜里")
                    Text("界面跟随时间自动昼夜切换，和电脑版同一套时段。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
