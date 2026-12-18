import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Bottom input area (0.4.3, Muse-style clean chat):
/// only 「+」 attach, the multi-line field, voice,
/// and send/stop stay resident. Everything else —
/// camera, photos, files, voice dictation entry,
/// web search — lives in the 「+」 panel. Drawing
/// moved to the 创作 tab, the browser to 陪刷，
/// files to 创作， read-aloud to Settings + long-press.
/// Attachment preview (cancelable), hold-to-talk,
/// and send-lighting logic are unchanged from 0.4.2.
struct ComposerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onSearchTap: () -> Void
    let onPhotoSend: (UIImage, String) -> Void
    let onFileSend: (URL, String) -> Void

    @StateObject private var speechInput = SpeechInputService()
    @State private var draftBeforeRecording = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var pendingImage: UIImage?
    @State private var pendingFileURL: URL?
    @State private var showAttachPanel = false
    @State private var showPhotoPicker = false
    @State private var showCamera = false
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
                plusButton

                TextField("和莫栀说话", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.border, lineWidth: 1))
                    .submitLabel(.send)
                    .onSubmit { if canSend { send() } }

                micButton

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
        .sheet(isPresented: $showAttachPanel) {
            attachPanel
                .presentationDetents([.medium])
        }
        .photosPicker(isPresented: $showPhotoPicker,
                      selection: $photoItem, matching: .images)
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                if let image {
                    pendingImage = image
                    pendingFileURL = nil
                }
            }
            .ignoresSafeArea()
        }
        .onChange(of: speechInput.transcript) { _, transcript in
            guard speechInput.isRecording || !transcript.isEmpty else { return }
            draft = draftBeforeRecording + transcript
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    // Preview first: nothing sends
                    // until he taps send.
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

    /// The 「+」 key: opens the attachment panel.
    private var plusButton: some View {
        Button {
            showAttachPanel = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: 36, height: 36)
                .background(theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel("添加附件")
    }

    /// Muse-style attachment panel: camera, photo
    /// library, files, voice dictation, web search.
    /// Drawing and the browser are tabs now, not here.
    private var attachPanel: some View {
        NavigationStack {
            List {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    panelRow("拍照", icon: "camera") {
                        showAttachPanel = false
                        showCamera = true
                    }
                }
                panelRow("相册图片", icon: "photo") {
                    showAttachPanel = false
                    showPhotoPicker = true
                }
                panelRow("文件", icon: "doc") {
                    showAttachPanel = false
                    showFileImporter = true
                }
                panelRow("语音输入", icon: "mic") {
                    showAttachPanel = false
                    startDictation()
                }
                panelRow("联网搜索", icon: "magnifyingglass") {
                    showAttachPanel = false
                    onSearchTap()
                }
            }
            .listStyle(.plain)
            .navigationTitle("添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { showAttachPanel = false }
                }
            }
        }
    }

    private func panelRow(_ title: String, icon: String,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .foregroundStyle(theme.accent)
                    .frame(width: 30)
                Text(title)
                    .foregroundStyle(theme.primaryText)
                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    /// Panel voice entry: tap-mode dictation — words
    /// fill the draft, never auto-send.
    private func startDictation() {
        guard !speechInput.isRecording else { return }
        draftBeforeRecording = draft
        Task { await speechInput.start() }
    }

    /// Hold-to-talk: press and hold records, release
    /// stops and the words land in the draft. A quick
    /// tap toggles tap-to-start/tap-to-stop mode for
    /// longer dictation.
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

/// Camera capture for the 「+」 panel. The shot
/// lands in the same preview-then-send path as a
/// library photo.
private struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController,
                                context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
                             UINavigationControllerDelegate {
        let onPick: (UIImage?) -> Void

        init(onPick: @escaping (UIImage?) -> Void) {
            self.onPick = onPick
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPick(info[.originalImage] as? UIImage)
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onPick(nil)
            picker.dismiss(animated: true)
        }
    }
}
