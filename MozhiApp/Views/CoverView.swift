import SwiftUI
import UniformTypeIdentifiers

/// 翻唱页：导入歌曲 → 她换成自己的声音唱。两种模式：整曲
/// （需分轨模型先分人声/伴奏）与分轨（分别导入双轨）。
/// 参数：音高偏移（默认 +3 半音）、index 强度（默认 0.70）、
/// 人声/伴奏音量。成品进歌单，可播放、分享、发到对话。
struct CoverView: View {
    @EnvironmentObject private var coverService: CoverService
    @EnvironmentObject private var coverModels: CoverModelStore
    @EnvironmentObject private var songLibrary: SongLibrary
    @EnvironmentObject private var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: CoverMode = .stems
    @State private var fullURL: URL?
    @State private var vocalURL: URL?
    @State private var accompanimentURL: URL?
    @State private var params = CoverParams()
    @State private var showImporter = false
    @State private var importerTarget: ImportTarget = .full

    private enum ImportTarget {
        case full, vocal, accompaniment
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("模式") {
                    Picker("模式", selection: $mode) {
                        ForEach(CoverMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(mode == .full
                         ? "导入一首整曲，她先分出人声和伴奏，再把人声换成自己的声音。需要分轨模型。"
                         : "分别导入人声轨和伴奏轨（电脑分好轨的直接用），她把人声换成自己的声音。不需要分轨模型。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("歌曲") {
                    if mode == .full {
                        fileRow(title: "整曲", url: fullURL) {
                            importerTarget = .full
                            showImporter = true
                        }
                    } else {
                        fileRow(title: "人声轨", url: vocalURL) {
                            importerTarget = .vocal
                            showImporter = true
                        }
                        fileRow(title: "伴奏轨", url: accompanimentURL) {
                            importerTarget = .accompaniment
                            showImporter = true
                        }
                    }
                }

                Section("她的声音") {
                    HStack {
                        Text("音高偏移")
                        Spacer()
                        Text("\(params.pitchSemitones >= 0 ? "+" : "")\(Int(params.pitchSemitones)) 半音")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $params.pitchSemitones, in: -12...12, step: 1)
                    HStack {
                        Text("音色贴合（index）")
                        Spacer()
                        Text(String(format: "%.2f", params.indexRate))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $params.indexRate, in: 0...1, step: 0.05)
                    HStack {
                        Text("人声音量")
                        Spacer()
                        Text("\(Int(params.vocalGainDB)) dB").foregroundStyle(.secondary)
                    }
                    Slider(value: $params.vocalGainDB, in: -12...6, step: 1)
                    HStack {
                        Text("伴奏音量")
                        Spacer()
                        Text("\(Int(params.accompanimentGainDB)) dB").foregroundStyle(.secondary)
                    }
                    Slider(value: $params.accompanimentGainDB, in: -24...0, step: 1)
                    Text("默认是电脑上校准过的那套：音高 +3、index 0.70、人声 -3 dB、伴奏 -12 dB。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("模型") {
                    Text(coverModels.rvcStatusLine)
                        .font(.subheadline)
                    Text(coverModels.demucsStatusLine)
                        .font(.subheadline)
                    Text("模型在电脑上转好 CoreML 后，在设置「翻唱模型」里导入。没模型时点开始会如实提示缺哪件。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    if coverService.isConverting {
                        if let stage = coverService.stage {
                            HStack {
                                Text(stage.rawValue)
                                Spacer()
                                Text("\(Int(coverService.stageProgress * 100))%")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: coverService.overallProgress)
                        Button("取消", role: .destructive) {
                            coverService.cancelConversion()
                        }
                    } else {
                        Button {
                            coverService.startConversion(
                                mode: mode, fullURL: fullURL, vocalURL: vocalURL,
                                accompanimentURL: accompanimentURL, params: params)
                        } label: {
                            Label("开始翻唱", systemImage: "mic.fill")
                        }
                        .disabled(!canStart)
                    }
                    Text(coverService.statusLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let result = coverService.lastResult {
                    Section("成品") {
                        Text(result.title)
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 16) {
                            Button {
                                if songLibrary.currentSong == result, songLibrary.isPlaying {
                                    songLibrary.pause()
                                } else {
                                    songLibrary.play(result)
                                }
                            } label: {
                                Label(songLibrary.currentSong == result && songLibrary.isPlaying
                                      ? "暂停" : "播放",
                                      systemImage: songLibrary.currentSong == result && songLibrary.isPlaying
                                      ? "pause.fill" : "play.fill")
                            }
                            ShareLink(item: result.url) {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                chatStore.addCoverResult(result)
                                dismiss()
                            } label: {
                                Label("发到对话", systemImage: "paperplane")
                            }
                        }
                    }
                }
            }
            .navigationTitle("翻唱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.audio]) { result in
                handleImport(result)
            }
            .onAppear {
                coverModels.refresh()
                if !coverModels.hasDemucs {
                    mode = .stems
                }
            }
        }
    }

    private var canStart: Bool {
        switch mode {
        case .full: return fullURL != nil
        case .stems: return vocalURL != nil && accompanimentURL != nil
        }
    }

    @ViewBuilder
    private func fileRow(title: String, url: URL?, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(url?.lastPathComponent ?? "还没选")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(url == nil ? "选择" : "重选") { action() }
                .font(.footnote)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let picked = urls.first else { return }
        guard let imported = coverService.importSource(from: picked) else { return }
        switch importerTarget {
        case .full: fullURL = imported
        case .vocal: vocalURL = imported
        case .accompaniment: accompanimentURL = imported
        }
    }
}
