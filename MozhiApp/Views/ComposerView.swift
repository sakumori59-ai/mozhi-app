import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Bottom input area (usage-logic round, Muse-app
/// logic): multi-line field that grows with the
/// draft, send lights only with content, attachments
/// preview before sending (cancelable), hold-to-talk
/// voice fills the draft on release and never
/// auto-sends. Quick draw, browser （小电脑）, and
/// web search keep their buttons.
struct ComposerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onQuickDraw: () -> Void
    let onBrowserTap: () -> Void
    let onSearchTap: () -> Void
    let onPhotoSend: (UIImage, String) -> Void
    let onFileSend: (URL, String) -> Void

    @StateObject private var speechInput = SpeechInputService()
    @State private var draftBeforeRecording = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var pendingImage: UIImage?
    @State private var pendingFileURL: URL?
    @State private var showFileImporter = false
    @State private var holdStartedAt: Date?

    var body: some View {
        VStack(spacing: 6) {
            if speechInput.isRecording {
                Text("在听……松开就填进输入框，不会自动发")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else if let errorLine = speechInput.errorLine {
                Text(errorLine)
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
            if pendingImage != nil || pendingFileURL != nil {
                attachmentPreview
            }
            HStack(alignment: .bottom, spacing: 8) {
                micButton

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

                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("发文件给她")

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
                    .lineLimit(1...6)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.border, lineWidth: 1))
                    .submitLabel(.send)
                    .onSubmit { if canSend { send() } }

                if isGenerating {
                    Button(action: onStop) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.red)
                    }
                    .accessibilityLabel("停止生成")
                } else {
                    Button(action: send) {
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
                    // Preview first (usage-logic round):
                    // nothing sends until he taps send.
                    pendingImage = image
                    pendingFileURL = nil
                }
                photoItem = nil
            }
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.item]) { (result: Result<URL, Error>) in
            if case .success(let url) = result {
                pendingFileURL = url
                pendingImage = nil
            }
        }
    }

    /// Hold-to-talk (usage-logic round): press and
    /// hold records, release stops and the words land
    /// in the draft. A quick tap toggles the old
    /// tap-to-start/tap-to-stop mode for longer
    /// dictation.
    private var micButton: some View {
        Image(systemName: speechInput.isRecording ? "mic.fill" : "mic")
            .font(.system(size: 18))
            .foregroundStyle(speechInput.isRecording ? .red : theme.accent)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard holdStartedAt == nil else { return }
                        if speechInput.isRecording {
                            // A tap while tap-mode
                            // recording stops it; this
                            // gesture's release is then
                            // a no-op (holdStartedAt
                            // stays nil).
                            speechInput.stop()
                            return
                        }
                        holdStartedAt = Date()
                        draftBeforeRecording = draft
                        Task { await speechInput.start() }
                    }
                    .onEnded { _ in
                        guard let started = holdStartedAt else { return }
                        holdStartedAt = nil
                        // Held: release ends the take
                        // and the words fill the draft.
                        // Tapped (<0.35s): tap-mode —
                        // keep recording until the
                        // next tap.
                        if Date().timeIntervalSince(started) >= 0.35,
                           speechInput.isRecording {
                            speechInput.stop()
                        }
                    }
            )
            .accessibilityLabel(speechInput.isRecording ? "停止语音输入" : "按住说话")
            .accessibilityAddTraits(.isButton)
    }

    /// The pending attachment, shown above the field
    /// with a cancel ✕; send carries it with the
    /// draft as its caption.
    private var attachmentPreview: some View {
        HStack(spacing: 10) {
            if let pendingImage {
                Image(uiImage: pendingImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text("图片待发，写句话当说明也可以")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else if let pendingFileURL {
                Image(systemName: "doc.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pendingFileURL.lastPathComponent)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Text("文件待发")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            Spacer()
            Button {
                pendingImage = nil
                pendingFileURL = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(theme.secondaryText)
            }
            .accessibilityLabel("取消附件")
        }
        .padding(8)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var canSend: Bool {
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
         || pendingImage != nil || pendingFileURL != nil) && !isGenerating
    }

    private func send() {
        if let pendingImage {
            self.pendingImage = nil
            onPhotoSend(pendingImage, draft)
            return
        }
        if let pendingFileURL {
            self.pendingFileURL = nil
            onFileSend(pendingFileURL, draft)
            return
        }
        onSend()
    }
}
