import SwiftUI
import UIKit

/// Independent draw page (spec: 画图双入口之二). The parameter set
/// mirrors Draw Things: prompt, negative, model, LoRA, steps, CFG,
/// sampler, size, seed. Generation runs through DrawEngine
/// (placeholder until the CoreML pack lands); the result previews
/// here and can be sent into the chat.
struct DrawView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var prompt = ""
    @State private var negative = "lowres, bad anatomy, bad hands, text, watermark"
    @State private var model = "WAI"
    @State private var lora = "Xerganea"
    @State private var loraWeight = 0.7
    @State private var steps = 28.0
    @State private var cfg = 6.0
    @State private var sampler = "euler_ancestral"
    @State private var size = "512×768"
    @State private var seed = ""
    @State private var notice: String?
    @State private var isGenerating = false
    @State private var lastResult: DrawResult?
    @State private var showGif = false

    private let engine: DrawEngine = PlaceholderDrawEngine()

    var body: some View {
        NavigationStack {
            Form {
                Section("提示词") {
                    TextField("想画什么", text: $prompt, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("负向词", text: $negative, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("模型") {
                    Picker("底模", selection: $model) {
                        Text("WAI（人物/动漫）").tag("WAI")
                        Text("RealVisXL（静物/写实）").tag("RealVisXL")
                    }
                    Picker("LoRA", selection: $lora) {
                        Text("Xerganea").tag("Xerganea")
                        Text("无").tag("无")
                    }
                    HStack {
                        Text("LoRA 权重")
                        Slider(value: $loraWeight, in: 0...1, step: 0.05)
                        Text(String(format: "%.2f", loraWeight))
                            .monospacedDigit()
                    }
                }
                Section("参数") {
                    HStack {
                        Text("步数")
                        Slider(value: $steps, in: 10...50, step: 1)
                        Text("\(Int(steps))").monospacedDigit()
                    }
                    HStack {
                        Text("CFG")
                        Slider(value: $cfg, in: 1...12, step: 0.5)
                        Text(String(format: "%.1f", cfg)).monospacedDigit()
                    }
                    Picker("采样器", selection: $sampler) {
                        Text("euler_ancestral").tag("euler_ancestral")
                        Text("dpmpp_2m karras").tag("dpmpp_2m")
                    }
                    Picker("尺寸", selection: $size) {
                        Text("512×768").tag("512×768")
                        Text("832×1216").tag("832×1216")
                        Text("1024×1024").tag("1024×1024")
                    }
                    TextField("种子（留空随机）", text: $seed)
                        .keyboardType(.numberPad)
                }
                Section {
                    Button {
                        draw()
                    } label: {
                        if isGenerating {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("在画……")
                            }
                        } else {
                            Text("画一张")
                        }
                    }
                    .disabled(isGenerating || prompt.trimmingCharacters(in: .whitespaces).isEmpty)

                    if let lastResult {
                        previewImage(path: lastResult.imagePath)
                        Button("发到对话") {
                            chatStore.addDrawnImage(lastResult, caption: lastResult.note)
                            dismiss()
                        }
                        Button("把这张做成 GIF") { showGif = true }
                    }
                    Button("做 GIF（多图拼 / 视频转）") { showGif = true }
                    if let notice {
                        Text(notice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("画图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showGif) {
                GifView(initialImages: lastResultImages)
            }
        }
    }

    private var lastResultImages: [UIImage] {
        guard let lastResult else { return [] }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(lastResult.imagePath)
        guard let image = UIImage(contentsOfFile: url.path) else { return [] }
        return [image]
    }

    @ViewBuilder
    private func previewImage(path: String) -> some View {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        if let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func draw() {
        let parts = size.split(separator: "×").compactMap { Int($0) }
        let params = DrawParams(
            prompt: prompt,
            negative: negative,
            model: model,
            lora: lora,
            loraWeight: loraWeight,
            steps: Int(steps),
            cfg: cfg,
            sampler: sampler,
            width: parts.first ?? 512,
            height: parts.last ?? 768,
            seed: Int(seed))
        isGenerating = true
        notice = nil
        Task {
            defer { isGenerating = false }
            do {
                let result = try await engine.generate(params: params)
                lastResult = result
                notice = result.note
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}
