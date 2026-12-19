import SwiftUI

/// Server management page (0.4.2): rental profiles,
/// connectivity/model status, platform power control
/// where an official API exists (RunPod GraphQL,
/// AutoDL Pro API; 算家云 honestly links out), a
/// visible billing meter, and the 12-question exam
/// runner whose sheet exports for blind judging.
struct ServerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = ServerStore.shared
    @StateObject private var brain = ServerBrainService.shared
    @State private var editingProfile: ServerProfile?
    @State private var showNewProfile = false
    @State private var examProfile: ServerProfile?
    @State private var examProgress: (done: Int, total: Int)?
    @State private var examResultFile: CreatedFile?
    @State private var examError: String?
    @State private var showExamFile = false

    var body: some View {
        NavigationStack {
            List {
                brainSection
                billingSummarySection
                ForEach(store.profiles) { profile in
                    profileSection(profile)
                }
                Section {
                    Button {
                        showNewProfile = true
                    } label: {
                        Label("加一个服务器", systemImage: "plus.circle")
                    }
                } footer: {
                    Text("档案里的密钥和平台 Token 只存手机钥匙串，不进同步、不进文件。")
                }
            }
            .navigationTitle("服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 0.4.6: presented from the side menu
                // as a sheet, so it needs a way out.
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showNewProfile) {
                ServerProfileEditor(profile: ServerProfile()) { saved in
                    store.addProfile(saved)
                }
            }
            .sheet(item: $editingProfile) { profile in
                ServerProfileEditor(profile: profile) { saved in
                    store.updateProfile(saved)
                }
            }
            .sheet(isPresented: $showExamFile) {
                if let file = examResultFile {
                    FilePreviewView(file: file)
                }
            }
            .alert("考题没跑成", isPresented: Binding(
                get: { examError != nil },
                set: { if !$0 { examError = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(examError ?? "")
            }
        }
    }

    // MARK: - Brain source

    private var brainSection: some View {
        Section("聊天脑子") {
            Picker("脑子来源", selection: $brain.source) {
                ForEach(BrainSource.allCases, id: \.self) { source in
                    Text(source.label).tag(source)
                }
            }
            if brain.source == .server {
                if brain.config.isConfigured {
                    LabeledContent("当前服务器",
                                   value: "\(brain.config.model)")
                    Text(brain.config.normalizedBase)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                } else {
                    Text("还没填服务器地址和模型名——去设置里的「服务器脑子」，或在下面档案里点「用作脑子」。连不上时会自动回落本地，气泡下会标明。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            } else {
                Text("现在用手机本地模型回话。切到服务器后，提示词和守卫不变，只是换大机器算。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    // MARK: - Billing summary

    private var billingSummarySection: some View {
        Section("花费") {
            LabeledContent("今天已花",
                           value: String(format: "¥%.2f", store.todayCost()))
            ForEach(store.profiles) { profile in
                if let running = store.runningSession(for: profile.id) {
                    HStack {
                        Image(systemName: "timer")
                            .foregroundStyle(theme.accent)
                        Text("\(profile.name) 计时中")
                        Spacer()
                        Text("\(running.durationText()) · ¥\(String(format: "%.2f", running.cost(hourlyPrice: profile.hourlyPrice)))")
                            .foregroundStyle(theme.secondaryText)
                    }
                    .font(.footnote)
                }
            }
            Text("计费按你填的时租价和手动计时算，是给你看的账，不替代平台账单。关机后记得停计时。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        }
    }

    // MARK: - One profile

    @ViewBuilder
    private func profileSection(_ profile: ServerProfile) -> some View {
        Section {
            LabeledContent("平台", value: profile.platform.rawValue)
            LabeledContent("模型", value: profile.model.isEmpty ? "未填" : profile.model)
            LabeledContent("时租价",
                           value: String(format: "¥%.2f/时", profile.hourlyPrice))
            LabeledContent("累计花费",
                           value: String(format: "¥%.2f", store.totalCost(for: profile.id)))

            if let status = store.statusByProfile[profile.id] {
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.reachable ? "连通" : "连不上")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(status.reachable ? theme.accent : .red)
                    Text(status.detail)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    if let latency = status.latencyMs {
                        Text("延迟 \(String(format: "%.0f", latency)) ms"
                             + (status.modelLoaded == true ? "，模型已加载" : ""))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            }

            HStack {
                Button("查状态") {
                    Task { await store.refreshStatus(profile) }
                }
                .disabled(store.busyProfileID == profile.id)
                Spacer()
                Button("用作脑子") {
                    store.useAsBrain(profile)
                }
                Spacer()
                Button("编辑") { editingProfile = profile }
            }
            .font(.footnote)

            // Billing controls
            if store.runningSession(for: profile.id) != nil {
                Button("停计时（已关机）", role: .destructive) {
                    store.stopBilling(profile.id)
                }
            } else {
                Button("开始计时（已开机）") {
                    store.startBilling(profile.id)
                }
            }

            // Platform power
            Text(profile.platform.powerControlNote)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            if profile.platform == .runpod || profile.platform == .autodl {
                Button("刷新实例列表") {
                    Task { await store.refreshInstances(profile) }
                }
                .disabled(store.busyProfileID == profile.id)
                ForEach(store.instancesByProfile[profile.id] ?? []) { instance in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(instance.name.isEmpty ? instance.id : instance.name)
                                .font(.footnote)
                            Text(instance.status)
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Button("开机") {
                            Task { await store.setPower(profile, instance: instance, on: true) }
                        }
                        Button("关机") {
                            Task { await store.setPower(profile, instance: instance, on: false) }
                        }
                    }
                    .font(.footnote)
                    .disabled(store.busyProfileID == profile.id)
                }
            }
            if let console = profile.platform.consoleURL,
               let url = URL(string: console) {
                Link("打开\(profile.platform.rawValue)控制台", destination: url)
                    .font(.footnote)
            }
            if let error = store.platformErrorByProfile[profile.id] {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Exam
            if let progress = examProgress, examProfile?.id == profile.id {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("考题跑到第 \(progress.done)/\(progress.total) 题……")
                        .font(.footnote)
                }
            } else {
                Button("跑 12 题考卷") {
                    runExam(profile)
                }
                .disabled(examProgress != nil)
            }

            Button("删掉这个档案", role: .destructive) {
                store.deleteProfile(profile.id)
            }
        } header: {
            Text(profile.name.isEmpty ? "未命名服务器" : profile.name)
        }
    }

    private func runExam(_ profile: ServerProfile) {
        examProfile = profile
        examProgress = (0, ExamRunner.questions.count)
        Task {
            let answers = await ExamRunner.run(profile: profile) { done, total in
                Task { @MainActor in examProgress = (done, total) }
            }
            examProgress = nil
            let markdown = ExamRunner.markdown(profile: profile, answers: answers)
            do {
                let file = try CreationTools.shared.writeExport(
                    content: markdown, namePrefix: "exam")
                examResultFile = file
                showExamFile = true
            } catch {
                examError = "考卷文件没写成：\(error.localizedDescription)"
            }
        }
    }
}

/// Profile editor: name, platform, endpoint, model,
/// hourly price, brain API key, platform token.
/// Secrets go straight to the Keychain on save.
struct ServerProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: ServerProfile
    var onSave: (ServerProfile) -> Void

    @State private var apiKeyInput = ""
    @State private var platformTokenInput = ""
    @State private var priceText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("档案") {
                    TextField("名字（如：家里电脑 / 算家云4090）", text: $profile.name)
                    Picker("平台", selection: $profile.platform) {
                        ForEach(ServerPlatform.allCases, id: \.self) { platform in
                            Text(platform.rawValue).tag(platform)
                        }
                    }
                    HStack {
                        Text("时租价 ¥/时")
                        Spacer()
                        TextField("3.08", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }
                Section("模型接口（借脑子用）") {
                    Picker("接口类型", selection: $profile.apiKind) {
                        ForEach(ServerAPIKind.allCases, id: \.self) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    TextField("地址（如 http://192.168.1.5:11434）",
                              text: $profile.baseURL)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    TextField("模型名（如 qwen3.5:9b-q4_K_M）", text: $profile.model)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                    SecureField("API Key（没有就空着）", text: $apiKeyInput)
                }
                if profile.platform == .runpod || profile.platform == .autodl {
                    Section("平台 Token（开关机用）") {
                        SecureField(profile.platform == .runpod
                                    ? "RunPod API Key" : "AutoDL 开发者 Token",
                                    text: $platformTokenInput)
                        Text(profile.platform.powerControlNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(profile.name.isEmpty ? "加服务器" : "编辑服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存下") { save() }
                }
            }
            .onAppear {
                priceText = profile.hourlyPrice > 0
                    ? String(profile.hourlyPrice) : ""
                apiKeyInput = KeychainStore.get(
                    account: profile.brainConfig.keychainAccount) ?? ""
                platformTokenInput = KeychainStore.get(
                    account: profile.platformTokenAccount) ?? ""
            }
        }
    }

    private func save() {
        profile.hourlyPrice = Double(priceText) ?? 0
        KeychainStore.set(apiKeyInput.isEmpty ? nil : apiKeyInput,
                          account: profile.brainConfig.keychainAccount)
        KeychainStore.set(platformTokenInput.isEmpty ? nil : platformTokenInput,
                          account: profile.platformTokenAccount)
        onSave(profile)
        dismiss()
    }
}
