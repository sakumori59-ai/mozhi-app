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
    /// False when hosted as the 设置 tab (0.4.2): the
    /// sheet-style 完成 button only shows in sheets.
    var showsDoneButton = true
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var modelStore: ModelStore
    @EnvironmentObject private var speechOutput: SpeechOutputService
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss

    /// Dangerous operations wait for a second tap
    /// (usage-logic round): each holds the pending
    /// target until iuL confirms.
    @State private var confirmClearLearn = false
    @State private var confirmDeleteModel: ModelStore.ModelFile?
    @State private var confirmDeleteWhisper: TranscribeService.WhisperModelFile?
    @State private var confirmDeleteVision: VisionModelFile?
    @State private var confirmDeleteVoicePack = false
    @State private var confirmClearToken = false
    @State private var confirmClearFishKey = false
    @State private var confirmClearChat = false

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
    @AppStorage("chat.structuredThink") private var structuredThink = true
    @State private var lastMetrics: SpeedMetrics?
    @State private var benchmark: SpeedBenchmark?
    @StateObject private var moodService = MoodService.shared
    @StateObject private var syncService = SyncService.shared
    @StateObject private var learnService = LearnService.shared
    @StateObject private var fishSpeech = FishSpeechService.shared
    @StateObject private var voicePack = VoicePackService.shared
    @StateObject private var serverBrain = ServerBrainService.shared
    @State private var serverKeyInput = ""
    @State private var showVoicePackImporter = false
    @State private var githubTokenInput = ""
    @State private var fishKeyInput = ""
    @State private var fishReferenceInput = ""
    @State private var secretSavedNote: String?

    var body: some View {
        NavigationStack {
            settingsForm
                .navigationTitle("设置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if showsDoneButton {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { dismiss() }
                        }
                    }
                }
                .modifier(ImportersModifier(
                    showModelImporter: $showModelImporter,
                    showPackImporter: $showPackImporter,
                    showWhisperImporter: $showWhisperImporter,
                    showRVCImporter: $showRVCImporter,
                    showDemucsImporter: $showDemucsImporter,
                    showVisionImporter: $showVisionImporter,
                    showVoicePackImporter: $showVoicePackImporter,
                    onImport: { result, action in
                        handleImport(result, importAction: action)
                    },
                    importModel: { modelStore.importModel(from: $0) },
                    importPack: { memoryPackStore.importPack(from: $0) },
                    importWhisper: { transcribeService.importWhisperModel(from: $0) },
                    importRVC: { coverModels.importRVCPackage(from: $0) },
                    importDemucs: { coverModels.importDemucsModel(from: $0) },
                    importVision: { visionService.importVisionFile(from: $0) },
                    importVoicePack: { voicePack.importPack(from: $0) }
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
                .modifier(DangerConfirmationsModifier(
                    confirmClearLearn: $confirmClearLearn,
                    confirmDeleteModel: $confirmDeleteModel,
                    confirmDeleteWhisper: $confirmDeleteWhisper,
                    confirmDeleteVision: $confirmDeleteVision,
                    confirmDeleteVoicePack: $confirmDeleteVoicePack,
                    confirmClearToken: $confirmClearToken,
                    confirmClearFishKey: $confirmClearFishKey,
                    confirmClearChat: $confirmClearChat,
                    onClearLearn: { learnService.clearAll() },
                    onDeleteModel: { modelStore.delete($0) },
                    onDeleteWhisper: { transcribeService.deleteWhisperModel($0) },
                    onDeleteVision: { visionService.delete($0) },
                    onDeleteVoicePack: { voicePack.deletePack() },
                    onClearToken: {
                        KeychainStore.delete(.githubToken)
                        syncService.refreshTokenState()
                        secretSavedNote = "令牌已清除，自动同步关了。"
                    },
                    onClearFishKey: {
                        KeychainStore.delete(.fishAPIKey)
                        secretSavedNote = "Fish API Key 已清除，朗读回到系统女声。"
                    },
                    onClearChat: { chatStore.clearCurrentConversation() }
                ))
                .onAppear(perform: refreshAll)
        }
    }

    private var importErrorBinding: Binding<Bool> {
        Binding(get: { importError != nil },
                set: { if !$0 { importError = nil } })
    }

    /// Fish key saves the moment it is typed
    /// (usage-logic round); the field clears once
    /// the key is in the Keychain.
    private func saveFishKey() {
        let key = fishKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if KeychainStore.set(key, for: .fishAPIKey) {
            fishKeyInput = ""
            secretSavedNote = fishSpeech.isConfigured
                ? "存好了，她的回话会用克隆音色念。"
                : "Key 存好了，还差音色 ID，朗读先用系统女声。"
        }
    }

    private func refreshAll() {
        modelStore.refresh()
        transcribeService.refresh()
        coverModels.refresh()
        visionService.refresh()
        voicePack.refresh()
        songLibrary.refresh()
        lastMetrics = SpeedMetrics.load()
        benchmark = SpeedBenchmark.load()
        syncService.refreshTokenState()
        fishReferenceInput = KeychainStore.get(.fishReferenceID) ?? ""
    }

    private var settingsForm: some View {
        Form {
            chatSection
            memorySection
            syncSection
            learnSection
            modelSection
            serverBrainSection
            speedTierSection
            thinkSection
            metricsSection
            moodSection
            voiceSection
            localVoiceSection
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

    /// Current thread management (usage-logic
    /// round): clearing is behind a confirmation.
    private var chatSection: some View {
        Section {
            if let current = chatStore.conversations
                .first(where: { $0.id == chatStore.currentConversationID }) {
                LabeledContent("当前对话", value: current.title)
            }
            LabeledContent("消息数", value: "\(chatStore.messages.count) 条")
            Button("清空当前对话", role: .destructive) {
                confirmClearChat = true
            }
            .disabled(chatStore.messages.isEmpty || chatStore.isGenerating)
        } header: {
            Text("对话")
        } footer: {
            Text("清空只删当前对话的聊天记录，对话本身和置顶都留着；她的长期记忆在记忆包里，不受影响。删了找不回来，所以会再问你一次。")
        }
    }

    private var memorySection: some View {
        Section {
            Text(memoryPackStore.statusLine)
                .font(.subheadline)
            if let pack = memoryPackStore.pack {
                LabeledContent("包版本", value: "v\(pack.packVersion)")
                LabeledContent("事实卡 / 核心卡 / 示例",
                               value: "\(pack.factCardVersion) / \(pack.coreCardVersion) / \(pack.examplesVersion)")
                LabeledContent("生成时间", value: pack.generatedAt)
            }
            Button("导入记忆包") { showPackImporter = true }
        } header: {
            Text("记忆包")
        } footer: {
            Text("记忆包是她的长期记忆和说话样子，云端的她整理好后通过同步换进来；也可以手动导入。换包不用重装 app，聊天记录不动。")
        }
    }

    private var syncSection: some View {
        Section("自动同步") {
            Text(syncService.statusLine)
                .font(.subheadline)
            LabeledContent("上次同步", value: syncService.lastSyncText)
            if let pack = memoryPackStore.pack {
                LabeledContent("当前记忆包", value: "v\(pack.packVersion)")
            }
            if syncService.hasToken {
                Button {
                    Task { await syncService.syncNow() }
                } label: {
                    if syncService.isSyncing {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("同步中……")
                        }
                    } else {
                        Text("立即同步")
                    }
                }
                .disabled(syncService.isSyncing)
                Button("清除同步令牌", role: .destructive) {
                    confirmClearToken = true
                }
            } else {
                SecureField("GitHub 同步令牌", text: $githubTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("保存令牌") {
                    let token = githubTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !token.isEmpty else { return }
                    if KeychainStore.set(token, for: .githubToken) {
                        githubTokenInput = ""
                        syncService.refreshTokenState()
                        secretSavedNote = "令牌存好了，正在同步。"
                        Task { await syncService.syncNow() }
                    } else {
                        secretSavedNote = "令牌没存进去，再试一次。"
                    }
                }
            }
            if let secretSavedNote {
                Text(secretSavedNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("令牌只存在这台手机的钥匙串里。打开 app 时她自动查私有仓里的新记忆包、校验后换上；聊天里值得记的事会回传给云端的她合并。没填令牌时这节关着，手动导入照常。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// What she taught herself on this phone (0.3.7):
    /// local rules formed from his corrections, her own
    /// misses, and phrases he keeps using. Provisional
    /// until the cloud distills them into the pack.
    private var learnSection: some View {
        Section("她学到的") {
            if learnService.ruleCount == 0 {
                Text("还没学到新接法。你纠正她、或者她接不住你的短话时，她会自己记下来，攒够两次就生成一条临时接法，下次同类的话当场改。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent("临时接法", value: "\(learnService.ruleCount) 条")
                ForEach(learnService.recentRules) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.label)
                        Text(rule.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("清空她学到的", role: .destructive) {
                    confirmClearLearn = true
                }
                Text("这些是她在这台手机上自己攒的临时接法，只影响她怎么接话。同步时它们会回传给云端的她，审过后并入正式分类和记忆包。清空只清手机上的临时接法和计数，同步记录还在。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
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
                Text(model.quantLabel.isEmpty
                     ? "\(model.kindLabel) · \(model.sizeText)"
                     : "\(model.kindLabel) · \(model.quantLabel) · \(model.sizeText)")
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
            Button("删除", role: .destructive) { confirmDeleteModel = model }
        }
    }

    /// Server brain (0.4.2): borrow a bigger model
    /// from the home PC or a rented GPU. Prompt
    /// assembly and guards are identical on both
    /// brains; an unreachable server falls back to
    /// local with a visible note on the bubble.
    private var serverBrainSection: some View {
        Section("服务器脑子") {
            Picker("脑子来源", selection: $serverBrain.source) {
                ForEach(BrainSource.allCases, id: \.self) { source in
                    Text(source.label).tag(source)
                }
            }
            Picker("接口类型", selection: Binding(
                get: { serverBrain.config.kind },
                set: { serverBrain.config.kind = $0 })) {
                ForEach(ServerAPIKind.allCases, id: \.self) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            TextField("地址（如 http://192.168.1.5:11434）",
                      text: Binding(get: { serverBrain.config.baseURL },
                                    set: { serverBrain.config.baseURL = $0 }))
                .autocapitalization(.none)
                .autocorrectionDisabled()
            TextField("模型名（如 qwen3.5:9b-q4_K_M）",
                      text: Binding(get: { serverBrain.config.model },
                                    set: { serverBrain.config.model = $0 }))
                .autocapitalization(.none)
                .autocorrectionDisabled()
            SecureField("API Key（没有就空着）", text: $serverKeyInput)
                .onSubmit { serverBrain.setAPIKey(serverKeyInput) }
            HStack {
                Button(serverBrain.testing ? "测着呢……" : "测试连接") {
                    serverBrain.setAPIKey(serverKeyInput)
                    Task { await serverBrain.testConnection() }
                }
                .disabled(serverBrain.testing)
                Spacer()
                if serverBrain.hasAPIKey {
                    Text("Key 已存钥匙串")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let test = serverBrain.lastTest {
                VStack(alignment: .leading, spacing: 3) {
                    Text(test.reachable ? "通了" : "连不上")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(test.reachable ? .green : .red)
                    Text(test.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let latency = test.latencyMs {
                        Text("延迟 \(String(format: "%.0f", latency)) ms"
                             + (test.modelLoaded == true ? "，模型已加载" : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Text("家里电脑填局域网或 Tailscale 地址；租卡的 vLLM/llama.cpp 服务选 OpenAI 兼容。服务器没连上时这句自动用本地回，气泡下会标明。")
                .font(.caption)
                .foregroundStyle(.secondary)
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
            Text("快：优先用 Q4 模型，陪刷气泡反应上限 60 token。均衡：用当前选的模型，气泡上限 120 token。真机实测（2026-12-17）：Q6 生成约 9.4 tok/s、Q4 约快三成，这是手机芯片的档位；首字按第一个看得见的字计时（0.3.5 起普通轮不再先想一段才开口），主要看下面的缓存后首字。聊天回复两档都是完整预算。打开 app 时她会先把模型和前缀缓存预热好，第一句不用等冷启动。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var thinkSection: some View {
        Section("先想再说") {
            Toggle("回话前先过清单", isOn: $structuredThink)
            Text("开：她回话前先在心里过一遍清单——你这句是哪类、前面聊到哪、她上一句说了什么、这句要接住哪个点——想完再开口，回完还会核对有没有接住那个点。清单是代码照分类定好的，她只补接点那一格，不会瞎想也不会漏出来；代价是每句多等约一秒。关：直接开口，就是 0.3.9 的样子。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var metricsSection: some View {
        Section {
            metricsRows
        } header: {
            Text("速度实测")
        } footer: {
            Text("这里全是这台手机的真实计时，没有估算。首字指第一个看得见的字；缓存命中时第一句不用等冷启动。")
        }
    }

    private var metricsRows: some View {
        Group {
            if let benchmark {
                if let warmup = benchmark.warmupMs {
                    LabeledContent("打开预热",
                                   value: String(format: "%.0f ms%@", warmup,
                                                 benchmark.warmupCacheHit == true ? "（缓存命中）" : "（重建缓存）"))
                }
                if let cold = benchmark.coldFirstTokenMs {
                    LabeledContent("冷启动首字", value: String(format: "%.0f ms", cold))
                }
                if let cached = benchmark.cachedFirstTokenMs {
                    LabeledContent("缓存后首字", value: String(format: "%.0f ms", cached))
                }
            }
            if let metrics = lastMetrics {
                LabeledContent("上次生成", value: metrics.mode)
                // 首字 = first visible token (0.3.5), the
                // wait iuL actually perceives; the raw
                // first-token timing stays internal.
                LabeledContent("首字", value: String(format: "%.0f ms", metrics.firstVisibleTokenMs ?? metrics.firstTokenMs))
                LabeledContent("预填充", value: String(format: "%.0f ms", metrics.prefillMs))
                LabeledContent("生成速度", value: String(format: "%.1f tok/s", metrics.tokensPerSecond))
                LabeledContent("前缀缓存", value: metrics.prefixCacheHit ? "命中" : "未命中（已重建）")
                LabeledContent("提示 / 生成", value: "\(metrics.promptTokens) / \(metrics.generatedTokens) token")
            } else if benchmark == nil {
                Text("还没测过。聊一句或陪刷一次，这里显示这台手机的真实数据。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var moodSection: some View {
        Section("她的状态") {
            LabeledContent("现在", value: moodService.statusWord)
            Text(moodService.statusLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("她的脾气会随互动变：你夸她、逗她、陪刷刷到喜欢的，她会兴奋一点；等太久没理她，她会有点闷。状态只体现在她说话的语气里，这里只显示状态词。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var voiceSection: some View {
        Section("语音") {
            Toggle("她的回复自动念出来", isOn: $speechOutput.isEnabled)
            Text(speechOutput.voiceStatusLine)
                .font(.subheadline)
            Text(fishSpeech.statusLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if KeychainStore.get(.fishAPIKey) == nil {
                SecureField("Fish Audio API Key", text: $fishKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { saveFishKey() }
                    .onChange(of: fishKeyInput) { _, _ in saveFishKey() }
            } else {
                HStack {
                    Text("Fish API Key 已保存")
                    Spacer()
                    Button("清除", role: .destructive) {
                        confirmClearFishKey = true
                    }
                    .font(.footnote)
                }
            }
            TextField("克隆音色 ID（reference_id）", text: $fishReferenceInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: fishReferenceInput) { _, value in
                    // Settings apply as typed
                    // (usage-logic round): no save
                    // button to forget.
                    let reference = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    _ = KeychainStore.set(reference.isEmpty ? nil : reference,
                                          for: .fishReferenceID)
                    secretSavedNote = fishSpeech.isConfigured
                        ? "存好了，她的回话会用克隆音色念。"
                        : "还差一项没填，朗读先用系统女声。"
                }
            Button("试听一句") {
                speechOutput.speak("宝宝，我在呢。这句是用我的声音念的，你听听像不像。")
            }
            Text("Key 和音色 ID 只存在这台手机的钥匙串里。克隆音色在线合成、最近 20 条缓存，语速按定版节奏快 8%；没网或合成失败时自动换系统女声，不会哑着。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var localVoiceSection: some View {
        Section("本地音色（离线）") {
            Text(voicePack.statusLine)
                .font(.subheadline)
            if let info = voicePack.packInfoLine {
                LabeledContent("音色包", value: info)
            }
            if voicePack.isSynthesizing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在用她的声音合成……")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Button("导入本地音色包（文件夹）") { showVoicePackImporter = true }
            if voicePack.isReady {
                Button("试听一句（本地音色）") {
                    Task {
                        _ = await voicePack.play("宝宝，我在呢。这句是本地音色念的，断网也能念。")
                    }
                }
                Button("删除音色包", role: .destructive) {
                    confirmDeleteVoicePack = true
                }
            }
            Text("这是电脑本地 GPT-SoVITS 克隆音色转成的手机包，合成全在本机、不用网。朗读优先用它，其次 Fish 在线克隆，最后系统女声。音色包在电脑上转好后传手机，从这里导入文件夹（zip 先在「文件」里解压）。")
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
                confirmDeleteWhisper = model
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
                confirmDeleteVision = file
            }
        }
    }

    private var appearanceSection: some View {
        Section("外观") {
            Toggle("跟随系统深色/浅色", isOn: $theme.followSystem)
            LabeledContent("当前", value: theme.isDay ? "浅色" : "深色")
            Text(theme.followSystem
                 ? "跟手机系统走，系统切深色她就切深色。"
                 : "按时间昼夜切换：06:30–18:30 浅色，其余深色，和电脑版同一套时段。")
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

/// The single-file importers, kept out of SettingsView.body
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
    @Binding var showVoicePackImporter: Bool

    let onImport: (Result<URL, Error>, (URL) -> String?) -> Void
    let importModel: (URL) -> String?
    let importPack: (URL) -> String?
    let importWhisper: (URL) -> String?
    let importRVC: (URL) -> String?
    let importDemucs: (URL) -> String?
    let importVision: (URL) -> String?
    let importVoicePack: (URL) -> String?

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
            .fileImporter(isPresented: $showVoicePackImporter,
                          allowedContentTypes: [.folder]) { (result: Result<URL, Error>) in
                onImport(result, importVoicePack)
            }
    }
}

/// Second-tap confirmations for every destructive
/// settings action (usage-logic round), kept out of
/// SettingsView.body like the importers. Each dialog
/// says in plain words what will be lost.
private struct DangerConfirmationsModifier: ViewModifier {
    @Binding var confirmClearLearn: Bool
    @Binding var confirmDeleteModel: ModelStore.ModelFile?
    @Binding var confirmDeleteWhisper: TranscribeService.WhisperModelFile?
    @Binding var confirmDeleteVision: VisionModelFile?
    @Binding var confirmDeleteVoicePack: Bool
    @Binding var confirmClearToken: Bool
    @Binding var confirmClearFishKey: Bool
    @Binding var confirmClearChat: Bool

    let onClearLearn: () -> Void
    let onDeleteModel: (ModelStore.ModelFile) -> Void
    let onDeleteWhisper: (TranscribeService.WhisperModelFile) -> Void
    let onDeleteVision: (VisionModelFile) -> Void
    let onDeleteVoicePack: () -> Void
    let onClearToken: () -> Void
    let onClearFishKey: () -> Void
    let onClearChat: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("清空她学到的？",
                                isPresented: $confirmClearLearn,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) { onClearLearn() }
                Button("算了", role: .cancel) {}
            } message: {
                Text("她在这台手机上攒的临时接法和计数会清零；已经同步回云端的记录还在。")
            }
            .confirmationDialog("删掉这个模型？",
                                isPresented: Binding(
                                    get: { confirmDeleteModel != nil },
                                    set: { if !$0 { confirmDeleteModel = nil } }),
                                titleVisibility: .visible) {
                Button("删掉", role: .destructive) {
                    if let model = confirmDeleteModel { onDeleteModel(model) }
                    confirmDeleteModel = nil
                }
                Button("算了", role: .cancel) { confirmDeleteModel = nil }
            } message: {
                Text("「\(confirmDeleteModel?.name ?? "")」会从手机上删掉，要用得重新导入。")
            }
            .confirmationDialog("删掉这个 whisper 模型？",
                                isPresented: Binding(
                                    get: { confirmDeleteWhisper != nil },
                                    set: { if !$0 { confirmDeleteWhisper = nil } }),
                                titleVisibility: .visible) {
                Button("删掉", role: .destructive) {
                    if let model = confirmDeleteWhisper { onDeleteWhisper(model) }
                    confirmDeleteWhisper = nil
                }
                Button("算了", role: .cancel) { confirmDeleteWhisper = nil }
            } message: {
                Text("「\(confirmDeleteWhisper?.name ?? "")」删掉后，听视频声音会回到系统识别兜底。")
            }
            .confirmationDialog("删掉这个视觉文件？",
                                isPresented: Binding(
                                    get: { confirmDeleteVision != nil },
                                    set: { if !$0 { confirmDeleteVision = nil } }),
                                titleVisibility: .visible) {
                Button("删掉", role: .destructive) {
                    if let file = confirmDeleteVision { onDeleteVision(file) }
                    confirmDeleteVision = nil
                }
                Button("算了", role: .cancel) { confirmDeleteVision = nil }
            } message: {
                Text("「\(confirmDeleteVision?.name ?? "")」删掉后她就看不懂图片了，要重新导入。")
            }
            .confirmationDialog("删除音色包？",
                                isPresented: $confirmDeleteVoicePack,
                                titleVisibility: .visible) {
                Button("删掉", role: .destructive) { onDeleteVoicePack() }
                Button("算了", role: .cancel) {}
            } message: {
                Text("本地克隆音色会删掉，朗读回到 Fish 在线或系统女声；音色包文件还在电脑上，可以重新导入。")
            }
            .confirmationDialog("清除同步令牌？",
                                isPresented: $confirmClearToken,
                                titleVisibility: .visible) {
                Button("清除", role: .destructive) { onClearToken() }
                Button("算了", role: .cancel) {}
            } message: {
                Text("自动同步会关掉，记忆包不再自动更新；手动导入照常。")
            }
            .confirmationDialog("清除 Fish API Key？",
                                isPresented: $confirmClearFishKey,
                                titleVisibility: .visible) {
                Button("清除", role: .destructive) { onClearFishKey() }
                Button("算了", role: .cancel) {}
            } message: {
                Text("在线克隆音色会关掉，朗读回到系统女声（本地音色包在的话优先用它）。")
            }
            .confirmationDialog("清空当前对话？",
                                isPresented: $confirmClearChat,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) { onClearChat() }
                Button("算了", role: .cancel) {}
            } message: {
                Text("这个对话的聊天记录会全部删掉，找不回来；她的长期记忆不受影响。")
            }
    }
}
