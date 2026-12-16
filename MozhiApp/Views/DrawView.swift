import SwiftUI

/// Independent draw page (spec: 画图双入口之二). The parameter set
/// mirrors Draw Things: prompt, negative, model, LoRA, steps, CFG,
/// sampler, size, seed. Generation itself is a stub until the
/// CoreML model pack lands; the page already round-trips its
/// parameters so the wiring drops in without UI changes.
/// In-chat drawing (entry one) will call the same DrawService.
struct DrawView: View {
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
                    Button("画一张") { draw() }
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
        }
    }

    private func draw() {
        // Stub: CoreML WAI+LoRA pack conversion is a separate cloud
        // step (spec section 四.4). Parameters above are the final
        // set the real DrawService will consume.
        notice = "画图引擎还在云端转 CoreML 模型包，参数先记在这儿，包到了就能画。画好的图会直接发回对话。"
    }
}
