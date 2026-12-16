import SwiftUI
import PhotosUI
import UIKit

/// Bottom input area: mic (real speech input, fills the draft,
/// never auto-sends), photo (send her a picture), quick draw
/// (draws into the chat), browser (小电脑), web search,
/// capsule text field, send/stop button.
struct ComposerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onQuickDraw: () -> Void
    let onBrowserTap: () -> Void
    let onSearchTap: () -> Void
    let onPhotoPicked: (UIImage) -> Void

    @StateObject private var speechInput = SpeechInputService()
    @State private var draftBeforeRecording = ""
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 6) {
            if speechInput.isRecording {
                Text("在听……说完再点一下麦克风")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else if let errorLine = speechInput.errorLine {
                Text(errorLine)
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    if !speechInput.isRecording {
                        draftBeforeRecording = draft
                    }
                    speechInput.toggle()
                } label: {
                    Image(systemName: speechInput.isRecording ? "mic.fill" : "mic")
                        .font(.system(size: 18))
                        .foregroundStyle(speechInput.isRecording ? .red : theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(speechInput.isRecording ? "停止语音输入" : "语音输入")

                Button(action: onQuickDraw) {
                    Image(systemName: "paintbrush")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("让她画一张")

                PhotosPicker(selection: $photoItem, matching: .images) {
                    Image(systemName: "photo")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("发图片给她")

                Button(action: onBrowserTap) {
                    Image(systemName: "globe")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("小电脑浏览器")

                Button(action: onSearchTap) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("联网查证")

                TextField("和莫栀说话", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(theme.border, lineWidth: 1))
                    .submitLabel(.send)
                    .onSubmit { if !isGenerating { onSend() } }

                if isGenerating {
                    Button(action: onStop) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.red)
                    }
                    .accessibilityLabel("停止生成")
                } else {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(canSend ? theme.accent : theme.secondaryText)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("发送")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.background)
        .onChange(of: speechInput.transcript) { _, transcript in
            guard speechInput.isRecording || !transcript.isEmpty else { return }
            draft = draftBeforeRecording + transcript
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    onPhotoPicked(image)
                }
                photoItem = nil
            }
        }
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }
}
