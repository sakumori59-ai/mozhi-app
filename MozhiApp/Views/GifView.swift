import SwiftUI
import UIKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

/// GIF page (spec: 手机 GIF 功能). Three sources — stitch several
/// images, push-in on one image, or convert a video clip — share
/// one parameter set (fps / width / loop), one progress + cancel,
/// and the same finish: preview, size check, save to Photos,
/// or send into the chat.
struct GifView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss

    enum Source: String, CaseIterable, Identifiable {
        case stitch = "多图拼"
        case pushIn = "单图动效"
        case video = "视频转"
        var id: String { rawValue }
    }

    @State private var source: Source
    @State private var images: [UIImage]
    @State private var videoURL: URL?
    @State private var videoName: String?

    @State private var fps = 12
    @State private var width = 720
    @State private var loopMode: GifLoopMode = .pingPong
    @State private var frameCount = 24.0
    @State private var pushInAmount = 0.10

    @State private var imagePickerItems: [PhotosPickerItem] = []
    @State private var videoPickerItem: PhotosPickerItem?
    @State private var showImagePicker = false
    @State private var showVideoPicker = false

    @State private var isMaking = false
    @State private var progress = 0.0
    @State private var makeTask: Task<Void, Never>?
    @State private var resultURL: URL?
    @State private var notice: String?
    @State private var showBigFileConfirm = false

    init(initialImages: [UIImage] = []) {
        _images = State(initialValue: initialImages)
        _source = State(initialValue: initialImages.count == 1 ? .pushIn : .stitch)
    }

    private var options: GifOptions {
        GifOptions(fps: fps, width: width, loopMode: loopMode,
                   frameCount: Int(frameCount), pushIn: pushInAmount)
    }

    private var canMake: Bool {
        switch source {
        case .stitch: return images.count >= 2
        case .pushIn: return !images.isEmpty
        case .video: return videoURL != nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("来源") {
                    Picker("来源", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch source {
                    case .stitch:
                        Button("选图（可多选）") { showImagePicker = true }
                        if images.count < 2 {
                            Text("至少选两张图，她画好的图、相册里的图都行。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        thumbStrip
                    case .pushIn:
                        Button("选一张图") { showImagePicker = true }
                        Text("这是镜头慢慢推近的动效，不是人物真动起来。")
                            .font(.footnote).foregroundStyle(.secondary)
                        thumbStrip
                    case .video:
                        Button("选一段视频") { showVideoPicker = true }
                        if let videoName {
                            Text(videoName).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }

                Section("参数") {
                    Picker("帧率", selection: $fps) {
                        Text("8").tag(8)
                        Text("12").tag(12)
                        Text("15").tag(15)
                    }
                    Picker("宽度", selection: $width) {
                        Text("480").tag(480)
                        Text("720").tag(720)
                    }
                    Picker("循环", selection: $loopMode) {
                        ForEach(GifLoopMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if source != .stitch {
                        HStack {
                            Text("帧数")
                            Slider(value: $frameCount, in: 12...48, step: 1)
                            Text("\(Int(frameCount))").monospacedDigit()
                        }
                    }
                    if source == .pushIn {
                        HStack {
                            Text("推近幅度")
                            Slider(value: $pushInAmount, in: 0.04...0.20, step: 0.01)
                            Text(String(format: "%.0f%%", pushInAmount * 100)).monospacedDigit()
                        }
                    }
                }

                Section {
                    if isMaking {
                        ProgressView(value: progress) {
                            Text("在做 GIF……")
                        }
                        Button("取消", role: .destructive) { makeTask?.cancel() }
                    } else {
                        Button("做 GIF") { make() }
                            .disabled(!canMake)
                    }
                    if let notice {
                        Text(notice).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if let resultURL {
                    Section("做好了") {
                        gifPreview(url: resultURL)
                        Text(String(format: "大小约 %.1f MB", GifMaker.fileSizeMB(resultURL)))
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("存到系统相册") { saveToPhotos() }
                        Button("发到对话") {
                            chatStore.addGIF(path: GifMaker.relativePath(for: resultURL))
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("GIF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .photosPicker(isPresented: $showImagePicker,
                          selection: $imagePickerItems,
                          maxSelectionCount: source == .pushIn ? 1 : 48,
                          matching: .images)
            .photosPicker(isPresented: $showVideoPicker,
                          selection: $videoPickerItem,
                          matching: .videos)
            .onChange(of: imagePickerItems) { _, items in
                loadImages(items)
            }
            .onChange(of: videoPickerItem) { _, item in
                loadVideo(item)
            }
            .alert("这个 GIF 超过 10MB", isPresented: $showBigFileConfirm) {
                Button("还是存", role: .destructive) { performSaveToPhotos() }
                Button("先不存", role: .cancel) {}
            } message: {
                Text("文件比较大，占手机空间。确定要存到系统相册吗？")
            }
        }
    }

    @ViewBuilder
    private var thumbStrip: some View {
        if !images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            Button("清空已选", role: .destructive) {
                images = []
                imagePickerItems = []
            }
        }
    }

    @ViewBuilder
    private func gifPreview(url: URL) -> some View {
        if let animated = GifMaker.animatedImage(at: url) {
            Image(uiImage: animated)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Picking

    private func loadImages(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task {
            var loaded: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    loaded.append(image)
                }
            }
            if !loaded.isEmpty {
                images = source == .pushIn ? [loaded[0]] : loaded
                notice = nil
            }
        }
    }

    private func loadVideo(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            do {
                guard let movie = try await item.loadTransferable(type: MovieFile.self) else {
                    notice = GifError.videoUnreadable.localizedDescription
                    return
                }
                videoURL = movie.url
                videoName = movie.url.lastPathComponent
                notice = nil
            } catch {
                notice = GifError.videoUnreadable.localizedDescription
            }
        }
    }

    // MARK: - Making

    private func make() {
        isMaking = true
        progress = 0
        notice = nil
        resultURL = nil
        let opts = options
        let imgs = images
        let vid = videoURL
        let src = source
        makeTask = Task {
            defer { isMaking = false }
            do {
                let url: URL
                let report: @Sendable (Double) -> Void = { value in
                    Task { @MainActor in progress = value }
                }
                switch src {
                case .stitch:
                    url = try await GifMaker.makeGIF(fromImages: imgs, options: opts, progress: report)
                case .pushIn:
                    guard let first = imgs.first else { throw GifError.noFrames }
                    url = try await GifMaker.makePushInGIF(from: first, options: opts, progress: report)
                case .video:
                    guard let vid else { throw GifError.noFrames }
                    url = try await GifMaker.makeGIF(fromVideo: vid, options: opts, progress: report)
                }
                resultURL = url
            } catch is CancellationError {
                notice = GifError.cancelled.localizedDescription
            } catch {
                notice = (error as? GifError)?.localizedDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: - Saving

    private func saveToPhotos() {
        guard let resultURL else { return }
        if GifMaker.fileSizeMB(resultURL) > 10 {
            showBigFileConfirm = true
        } else {
            performSaveToPhotos()
        }
    }

    private func performSaveToPhotos() {
        guard let resultURL else { return }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                notice = "没拿到相册权限，GIF 还在 app 里，可以发到对话保存。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: resultURL, options: nil)
                }
                notice = "存好了，在系统相册里。"
            } catch {
                notice = "没存上：\(error.localizedDescription)"
            }
        }
    }
}

/// Transferable wrapper that copies a picked video into a temp file
/// the maker can read.
struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("mozhi-video-\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return MovieFile(url: copy)
        }
    }
}
