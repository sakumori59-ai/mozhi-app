import SwiftUI
import UniformTypeIdentifiers

/// Settings: memory-pack import/sync, model import & selection,
/// read-aloud toggle, files entry, theme state. The model and
/// memory pack both arrive by hand (PC download -> phone import)
/// so the phone only ever downloads the app once.
struct SettingsView: View {
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var speechOutput: SpeechOutputService
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss

    @State private var showModelImporter = false
    @State private var showWhisperImporter = false
    @State private var showPackImporter = false
    @StateObject private var transcribeService = TranscribeService.shared
    @State private var showFiles = false
    @State private var importError: String?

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
                    Button("导入记忆包") { showPackImporter = true }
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
                    Text(modelStore.statusLine)
                        .font(.subheadline)
                    ForEach(modelStore.models) { model in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.name)
                                Text(model.sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if modelStore.currentModel?.name == model.name {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.accent)
                            } else {
                                Button("用这个") { modelStore.select(model) }
                                    .font(.footnote)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { modelStore.delete(model) }
                        }
                    }
                    Button("导入模型文件（.gguf）") { showModelImporter = true }
                    Text("模型在电脑上下载好、传到手机后从这里导入。导入一次，之后更新只有几十 KB 的记忆包。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("语音") {
                    Toggle("她的回复自动念出来", isOn: $speechOutput.isEnabled)
                    Text("系统中文女声，语速按定版节奏。克隆音色接好后自动换。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("听懂视频声音（whisper）") {
                    Text(transcribeService.statusLine)
                        .font(.subheadline)
                    ForEach(transcribeService.whisperModels) { model in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.name)
                                Text(model.sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if transcribeService.currentWhisperModel?.name == model.name {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.accent)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                transcribeService.deleteWhisperModel(model)
                            }
                        }
                    }
                    Button("导入 whisper 模型（ggml-*.bin）") { showWhisperImporter = true }
                    Text("浏览器里点「听听在说什么」时，她抓最近约 30 秒音频在本机转写。模型电脑下好传手机导入（推荐 ggml-small.bin）；没模型时用系统离线识别兜底。音频只在本机处理，转写完即删。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("文件") {
                    Button("我的文件") { showFiles = true }
                    Text("她给你写的笔记、清单都在这里，可预览、勾选、分享导出。")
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
            .fileImporter(isPresented: $showModelImporter,
                          allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { result in
                handleImport(result) { url in modelStore.importModel(from: url) }
            }
            .fileImporter(isPresented: $showPackImporter,
                          allowedContentTypes: [.json]) { result in
                handleImport(result) { url in memoryPackStore.importPack(from: url) }
            }
            .fileImporter(isPresented: $showWhisperImporter,
                          allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data]) { result in
                handleImport(result) { url in transcribeService.importWhisperModel(from: url) }
            }
            .sheet(isPresented: $showFiles) {
                FilesView()
            }
            .alert("导入没成", isPresented: Binding(get: { importError != nil },
                                                    set: { if !$0 { importError = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .onAppear {
                modelStore.refresh()
                transcribeService.refresh()
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>,
                              importAction: (URL) -> String?) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importError = importAction(url)
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}
