import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// 资源库 Library (0.4.6 replica, iuL 录屏）:
/// 文件 / 影音内容 segmented capsule. Files: her
/// created files + uploads, MD/TXT-style icons,
/// ⋮ menu （分享/置顶/删除）, sort by 名称/类型/
/// 日期. Media: three-column grid, videos and
/// songs carry a play badge. A 「莫栀塞给你的」
/// section keeps her resource-library picks as
/// tappable links. Both segments have real empty
/// states — never a blank screen.
struct LibraryView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var songLibrary: SongLibrary
    var onOpenDrawer: () -> Void = {}
    var onOpenLink: (String) -> Void = { _ in }

    @State private var segment: Segment = .files
    @State private var sort: SortKind = .date
    @State private var pinnedPaths: Set<String> = []
    @State private var previewFile: CreatedFile?
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var mediaImages: [URL] = []
    @State private var playingSong: Song?

    enum Segment: String, CaseIterable {
        case files = "文件"
        case media = "影音内容"
    }

    enum SortKind: String, CaseIterable {
        case name = "名称"
        case type = "类型"
        case date = "日期"
    }

    var body: some View {
        VStack(spacing: 0) {
            ReplicaPageHeader(
                title: "资源库",
                onOpenDrawer: onOpenDrawer,
                trailing: AnyView(trailingMenus))
            segmentPicker
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch segment {
                    case .files: filesSection
                    case .media: mediaSection
                    }
                    picksSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background(theme.background)
        .onAppear {
            creationTools.refresh()
            songLibrary.refresh()
            loadPins()
            loadMediaImages()
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                importFile(url)
            }
        }
        .photosPicker(isPresented: $showPhotoPicker,
                      selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data),
                   let jpeg = image.jpegData(compressionQuality: 0.9) {
                    let dir = mediaDirectory
                    try? FileManager.default.createDirectory(
                        at: dir, withIntermediateDirectories: true)
                    let url = dir.appendingPathComponent(
                        "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                    try? jpeg.write(to: url)
                    loadMediaImages()
                }
                photoItem = nil
            }
        }
        .sheet(item: $previewFile) { file in
            FilePreviewView(file: file)
        }
        .sheet(item: $playingSong) { _ in
            SongPlayerView()
        }
    }

    /// full-03 量得：右上只有一个 Ø48 的
    /// ••• 钮，排序与上传都收在里面.
    private var trailingMenus: some View {
        Menu {
            Menu {
                ForEach(SortKind.allCases, id: \.self) { kind in
                    Button {
                        sort = kind
                    } label: {
                        Label(kind.rawValue,
                              systemImage: sort == kind ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
            } label: {
                Label("排序方式", systemImage: "arrow.up.arrow.down")
            }
            Divider()
            Button {
                showFileImporter = true
            } label: {
                Label("上传文件", systemImage: "doc.badge.plus")
            }
            Button {
                showPhotoPicker = true
            } label: {
                Label("上传照片", systemImage: "photo.badge.plus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: 48, height: 48)
                .background(theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel("资源库选项")
    }

    /// full-03 量得：分段条高 50.
    private var segmentPicker: some View {
        HStack(spacing: 2) {
            ForEach(Segment.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { segment = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 15,
                                      weight: segment == item ? .semibold : .regular))
                        .foregroundStyle(segment == item
                                         ? theme.primaryText : theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(segment == item ? theme.tabSelected : Color.clear,
                                    in: Capsule())
                }
            }
        }
        .padding(4)
        .background(theme.surface, in: Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Files

    private var sortedFiles: [CreatedFile] {
        let pinned = creationTools.files.filter { pinnedPaths.contains($0.relativePath) }
        let rest = creationTools.files.filter { !pinnedPaths.contains($0.relativePath) }
        func order(_ files: [CreatedFile]) -> [CreatedFile] {
            switch sort {
            case .name:
                return files.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            case .type:
                return files.sorted {
                    ($0.name as NSString).pathExtension
                        < ($1.name as NSString).pathExtension
                }
            case .date:
                return files.sorted { $0.modifiedAt > $1.modifiedAt }
            }
        }
        return order(pinned) + order(rest)
    }

    @ViewBuilder
    private var filesSection: some View {
        if creationTools.files.isEmpty {
            emptyCard(icon: "folder",
                      title: "资源库里还没有文件",
                      detail: "她写的文件、你上传的文件会出现在这里。点右上角 + 先传一个。")
        } else {
            VStack(spacing: 0) {
                ForEach(sortedFiles) { file in
                    fileRow(file)
                    if file.id != sortedFiles.last?.id {
                        Divider().overlay(theme.border)
                    }
                }
            }
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
        }
    }

    private func fileRow(_ file: CreatedFile) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.background)
                    .frame(width: 38, height: 38)
                Text((file.name as NSString).pathExtension.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.museBlue)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(2)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if pinnedPaths.contains(file.relativePath) {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(theme.museBlue)
                    }
                    Text(file.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                }
                Text("\((file.name as NSString).pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            Menu {
                Button {
                    previewFile = file
                } label: {
                    Label("预览", systemImage: "eye")
                }
                Button {
                    togglePin(file.relativePath)
                } label: {
                    Label(pinnedPaths.contains(file.relativePath) ? "取消置顶" : "置顶",
                          systemImage: "pin")
                }
                ShareLink(item: file.url) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    try? FileManager.default.removeItem(at: file.url)
                    creationTools.refresh()
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("文件选项")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { previewFile = file }
    }

    // MARK: - Media

    private var mediaDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MozhiMedia", isDirectory: true)
    }

    @ViewBuilder
    private var mediaSection: some View {
        if songLibrary.songs.isEmpty && mediaImages.isEmpty {
            emptyCard(icon: "photo.on.rectangle",
                      title: "还没有影音内容",
                      detail: "她画的图、唱的歌、你上传的照片会出现在这里。")
        } else {
            // full-03 量得：格距 6、格竖向略高
            // (116.6×130.8)、圆角约 6.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6),
                                GridItem(.flexible(), spacing: 6),
                                GridItem(.flexible(), spacing: 6)],
                      spacing: 6) {
                ForEach(songLibrary.songs) { song in
                    Button {
                        songLibrary.play(song)
                        playingSong = song
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(theme.surface)
                            VStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 25))
                                    .foregroundStyle(theme.primaryText)
                                Text(song.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(2)
                                    .padding(.horizontal, 4)
                            }
                        }
                        .aspectRatio(0.89, contentMode: .fit)
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(theme.border, lineWidth: 1))
                    }
                    .accessibilityLabel("播放 \(song.title)")
                }
                ForEach(mediaImages, id: \.self) { url in
                    if let image = UIImage(contentsOfFile: url.path) {
                        Color.clear
                            .aspectRatio(0.89, contentMode: .fit)
                            .overlay {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private func loadMediaImages() {
        var urls: [URL] = []
        let fm = FileManager.default
        let dirs = [mediaDirectory, creationTools.filesDirectory]
        for dir in dirs {
            let contents = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
            urls += contents.filter {
                ["jpg", "jpeg", "png", "gif", "webp"]
                    .contains($0.pathExtension.lowercased())
            }
        }
        mediaImages = urls.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: - 莫栀塞给你的

    private struct Pick: Identifiable {
        let id: String
        let title: String
        let note: String
        let url: String
    }

    /// Her resource-library picks (2026-12-19 night
    /// round; the full archive lives in the cloud
    /// file 「莫栀塞给你的」).
    private let picks: [Pick] = [
        Pick(id: "pick-snow", title: "《雪夜背影》",
             note: "她口味的第一批：冷、远、留白",
             url: "https://i1.sndcdn.com/artworks-000120706873-t0lwb1-t1080x1080.jpg"),
        Pick(id: "pick-lighthouse", title: "《冬夜灯塔》",
             note: "冬夜里的一点光",
             url: "https://aliimg.changba.com/cache/photo/474a4d38-156d-4725-8999-ebf81897be07_320_320.jpg"),
        Pick(id: "pick-noon", title: "《正午，休息》",
             note: "pixiv 上她一眼相中的午休",
             url: "https://www.pixiv.net/artworks/153186026"),
        Pick(id: "pick-whale", title: "《废墟与鲸骨》",
             note: "废墟和鲸骨，时间的形状",
             url: "https://www.pixiv.net/artworks/153284998"),
        Pick(id: "pick-market", title: "《当我把年轻人的大集搬进村里》",
             note: "B 站视频，想和你一起看",
             url: "https://www.bilibili.com/video/BV1cPkXzzENw/"),
    ]

    private var picksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "gift")
                    .foregroundStyle(theme.accent)
                Text("莫栀塞给你的")
                    .font(.headline)
                    .foregroundStyle(theme.primaryText)
                Spacer()
            }
            ForEach(picks) { pick in
                Button {
                    onOpenLink(pick.url)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pick.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.museBlue)
                                .lineLimit(1)
                            Text(pick.note)
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(12)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Helpers

    private func emptyCard(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(theme.secondaryText)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Text(detail)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
    }

    private func importFile(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let destination = creationTools.filesDirectory
            .appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.createDirectory(
            at: creationTools.filesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: url, to: destination)
        creationTools.refresh()
    }

    private func togglePin(_ path: String) {
        if pinnedPaths.contains(path) {
            pinnedPaths.remove(path)
        } else {
            pinnedPaths.insert(path)
        }
        UserDefaults.standard.set(Array(pinnedPaths), forKey: "library.pinned")
    }

    private func loadPins() {
        pinnedPaths = Set(UserDefaults.standard
            .stringArray(forKey: "library.pinned") ?? [])
    }
}
