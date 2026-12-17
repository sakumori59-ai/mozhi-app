import SwiftUI
import UniformTypeIdentifiers

/// Settings: memory-pack import/sync, model import & selection,
/// read-aloud toggle, files entry, theme state. The model and
/// memory pack both arrive by hand (PC download -> phone import)
/// so the phone only ever downloads the app once.
///
/// Sections live in separate computed properties: one giant
/// Form expression exceeded the type-checker's time budget
/// (Codemagic round 3). Each section now type-checks alone.
struct SettingsView: View {
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var speechOutput: SpeechOutputService
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss

    @State private var showModelImporter = false
    @State private var showWhisperImporter = false
    @State private var showDemucsImporter = false
    @State private var showRVCImporter = false
    @StateObject private var coverModels = CoverModelStore.shared
    @State private var showPackImporter = false
    @StateObject private var transcribeService = TranscribeService.shared
    @State private var showFiles = false
    @State private var showReminders = false
    @State private var showSongs = false
    @State private var showToday = false
    @State private var showVisionImporter = false
    @StateObject private var visionService = VisionService.shared
    @StateObject private var songLibrary = SongLibrary.shared
    @State private var importError: String?
    @AppStorage(SpeedTier.defaultsKey) private var speedTierRaw = SpeedTier.fast.rawValue
    @State private var lastMetrics: SpeedMetrics?

    var body: some View {
        NavigationStack {
            settingsForm
                .navigationTitle("设置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                    }
                }
                .modifier(ImportersModifier(
                    showModelImporter: $showModelImporter,
                    showPackImporter: $showPackImporter,
                    showWhisperImporter: $showWhisperImporter,
                    showRVCImporter: $showRVCImporter,
                    showDemucsImporter: $showDemucsImporter,
                    showVisionImporter: $showVisionImporter,
                    onImport: { result, action in
                        handleImport(result, importAction: action)
                    },
                    importModel: { modelStore.importModel(from: $0) },
                    importPack: { memoryPackStore.importPack(from: $0) },
                    importWhisper: { transcribeService.importWhisperModel(from: $0) },
                    importRVC: { coverModels.importRVCPackage(from: $0) },
                    importDemucs: { coverModels.importDemucsModel(from: $0) },
                    importVision: { visionService.importVisionFile(from: $0) }
                ))
                .sheet(isPresented: $showFiles) { FilesView() }
                .sheet(isPresented: $showReminders) { RemindersView() }
                .sheet(isPresented: $showSongs) { SongPlayerView() }
                .sheet(isPresented: $showToday) { TodayView() }
                .alert("导入没成", isPresented: importErrorBinding) {
                    Button("知道了", role: .cancel) {}
                } message: {
                    Text(importError ?? "")
                }
                .onAppear(perform: refreshAll)
        }
    }

    private var importErrorBinding: Binding<Bool> {
        Binding(get: { importError != nil },
                set: { if !$0 { importError = nil } })
    }

    private func refreshAll() {
        modelStore.refresh()
        transcribeService.refresh()
        coverModels.refresh()
        visionService.refresh()
        songLibrary.refresh()
        lastMetrics = SpeedMetrics.load()
    }

    private var settingsForm: some View {
        Form {
            memorySection
            modelSection
            speedTierSection
            metricsSection
            voiceSection
            whisperSection
            coverSection
            filesSection
            remindersSection
            songsSection
            visionSection
            appearanceSection
        }
    }

    // MARK: - Sections

    private var memorySection: some View {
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
    }

    private var modelSection: some View {
        Section("聊天模型") {
            Text(modelStore.statusLine)
                .font(.subheadline)
            ForEach(modelStore.models) { model in
                modelRow(model)
            }
            Button("导入模型文件（.gguf）") { showModelImporter = true }
            Text("模型在电脑上下载好、传到手机后从这里导入。导入一次，之后更新只有几十 KB 的记忆包。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func modelRow(_ model: ModelStore.ModelFile) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                Text("\(model.kindLabel) · \(model.sizeText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if modelStore.currentModel?.name == model.name {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
            } else {
                Button("用这个") { modelStore.select(model) }
                    .font(.footnote)
            }
        }
        .swipeActions {
            Button("删除", role: .destructive) { modelStore.delete(model) }
        }
    }

    private var speedTierSection: some View {
        Section("反应速度") {
            Picker("档位", selection: $speedTierRaw) {
                ForEach(SpeedTier.allCases, id: \.rawValue) { tier in
                    Text(tier.label).tag(tier.rawValue)
                }
            }
            .pickerStyle(.segmented)
            Text("快：优先用 Q4 模型（Q4 比 Q6 快约三成，为估算，真机实测后修正），陪刷气泡反应上限 80 token。均衡：用当前选的模型，气泡上限 120 token。聊天回复两档都是完整预算。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var metricsSection: some View {
        Section("速度实测") {
            if let metrics = lastMetrics {
                LabeledContent("上次生成", value: metrics.mode)
                LabeledContent("首字", value: String(format: "%.0f ms", metrics.firstTokenMs))
                LabeledContent("预填充", value: String(format: "%.0f ms", metrics.prefillMs))
                LabeledContent("生成速度", value: String(format: "%.1f tok/s", metrics.tokensPerSecond))
                LabeledContent("前缀缓存", value: metrics.prefixCacheHit ? "命中" : "未命中（已重建）")
                LabeledContent("提示 / 生成", value: "\(metrics.promptTokens) / \(metrics.generatedTokens) token")
            } else {
                Text("还没测过。聊一句或陪刷一次，这里显示这台手机的真实数据。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var voiceSection: some View {
        Section("语音") {
            Toggle("她的回复自动念出来", isOn: $speechOutput.isEnabled)
            Text("系统中文女声，语速按定版节奏。克隆音色接好后自动换。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var whisperSection: some View {
        Section("听懂视频声音（whisper）") {
            Text(transcribeService.statusLine)
                .font(.subheadline)
            ForEach(transcribeService.whisperModels) { model in
                whisperRow(model)
            }
            Button("导入 whisper 模型（ggml-*.bin）") { showWhisperImporter = true }
            Text("浏览器里点「听听在说什么」时，她抓最近约 30 秒音频在本机转写。模型电脑下好传手机导入（推荐 ggml-small.bin）；没模型时用系统离线识别兜底。音频只在本机处理，转写完即删。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func whisperRow(_ model: TranscribeService.WhisperModelFile) -> some View {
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
                    .foregroundStyle(Color.accentColor)
            }
        }
        .swipeActions {
            Button("删除", role: .destructive) {
                transcribeService.deleteWhisperModel(model)
            }
        }
    }

    private var coverSection: some View {
        Section("翻唱模型") {
            Text(coverModels.rvcStatusLine)
                .font(.subheadline)
            Text(coverModels.demucsStatusLine)
                .font(.subheadline)
            Button("导入 RVC 模型包（文件夹）") { showRVCImporter = true }
            Button("导入分轨模型（demucs*.mlmodelc）") { showDemucsImporter = true }
            Text("翻唱在手机上完成：RVC 三件套（contentvec / rmvpe / generator，可带 rvc-index.bin）把人声换成她的声音；整曲模式另需分轨模型先分人声和伴奏，分轨模式不用。模型在电脑上转好 CoreML 后传手机导入，转换方法见 BUILD-REPORT。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var filesSection: some View {
        Section("文件") {
            Button("我的文件") { showFiles = true }
            Button("今日") { showToday = true }
            Text("她给你写的笔记、清单都在这里，可预览、勾选、导出 PDF 分享。「今日」聚合今天的提醒和还没勾完的清单项。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var remindersSection: some View {
        Section("提醒与问候") {
            Button("提醒与早晚问候") { showReminders = true }
            Text("她能在聊天里给你设提醒（先问你点头），每天早上和晚上随机时间主动来找你。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var songsSection: some View {
        Section("她唱的歌") {
            Text(songLibrary.statusLine)
                .font(.subheadline)
            Button("打开播放器") { showSongs = true }
            Text("在聊天里说「唱歌」，她会选一首唱给你听。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var visionSection: some View {
        Section("看懂图片（视觉）") {
            Text(visionService.statusLine)
                .font(.subheadline)
            ForEach(visionService.modelFiles) { file in
                visionRow(file)
            }
            Button("导入视觉文件（.gguf / mmproj）") { showVisionImporter = true }
            Text("在聊天里发图片给她、或在浏览器点「让她看看」，她会走视觉接口。模型没装好前她会照实说看不懂，不假装。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func visionRow(_ file: VisionModelFile) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                Text(file.isProjector ? "投影器 mmproj · \(file.sizeText)" : "视觉模型 · \(file.sizeText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .swipeActions {
            Button("删除", role: .destructive) {
                visionService.delete(file)
            }
        }
    }

    private var appearanceSection: some View {
        Section("外观") {
            LabeledContent("当前", value: theme.isDay ? "白天（06:30–18:30）" : "夜里")
            Text("界面跟随时间自动昼夜切换，和电脑版同一套时段。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Import handling

    private func handleImport(_ result: Result<URL, Error>,
                              importAction: (URL) -> String?) {
        switch result {
        case .success(let url):
            importError = importAction(url)
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

/// The six single-file importers, kept out of SettingsView.body
/// so the body's modifier chain stays shallow. Every closure
/// is annotated Result<URL, Error> (single selection) so the
/// compiler never has to guess between the single- and
/// multi-selection fileImporter overloads.
private struct ImportersModifier: ViewModifier {
    @Binding var showModelImporter: Bool
    @Binding var showPackImporter: Bool
    @Binding var showWhisperImporter: Bool
    @Binding var showRVCImporter: Bool
    @Binding var showDemucsImporter: Bool
    @Binding var showVisionImporter: Bool

    let onImport: (Result<URL, Error>, (URL) -> String?) -> Void
    let importModel: (URL) -> String?
    let importPack: (URL) -> String?
    let importWhisper: (URL) -> String?
    let importRVC: (URL) -> String?
    let importDemucs: (URL) -> String?
    let importVision: (URL) -> String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showModelImporter,
                          allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { (result: Result<URL, Error>) in
                onImport(result, importModel)
            }
            .fileImporter(isPresented: $showPackImporter,
                          allowedContentTypes: [.json]) { (result: Result<URL, Error>) in
                onImport(result, importPack)
            }
            .fileImporter(isPresented: $showWhisperImporter,
                          allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data]) { (result: Result<URL, Error>) in
                onImport(result, importWhisper)
            }
            .fileImporter(isPresented: $showRVCImporter,
                          allowedContentTypes: [.folder,
                                                UTType(filenameExtension: "mlmodelc") ?? .data,
                                                UTType(filenameExtension: "bin") ?? .data]) { (result: Result<URL, Error>) in
                onImport(result, importRVC)
            }
            .fileImporter(isPresented: $showDemucsImporter,
                          allowedContentTypes: [UTType(filenameExtension: "mlmodelc") ?? .folder]) { (result: Result<URL, Error>) in
                onImport(result, importDemucs)
            }
            .fileImporter(isPresented: $showVisionImporter,
                          allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { (result: Result<URL, Error>) in
                onImport(result, importVision)
            }
    }
}
