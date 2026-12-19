import SwiftUI
import LocalAuthentication
import CryptoKit
import UniformTypeIdentifiers

/// JustForMe (0.4.6): the locked folder for
/// private material (iuL 03:48 定名）. Face ID
/// first, PIN fallback; first visit sets the PIN.
/// List names stay neutral （条目 N) — the real
/// filename shows only inside the item. Files
/// live in Documents/JustForMe, never in the
/// library listing.
struct JustForMeView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Environment(\.dismiss) private var dismiss

    @State private var unlocked = false
    @State private var pinDraft = ""
    @State private var pinConfirm = ""
    @State private var pinError: String?
    @State private var items: [URL] = []
    @State private var showImporter = false
    @State private var openedItem: OpenedItem?

    private struct OpenedItem: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private var hasPIN: Bool {
        UserDefaults.standard.string(forKey: "justforme.pinHash") != nil
    }

    private var folderURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JustForMe", isDirectory: true)
    }

    var body: some View {
        NavigationStack {
            Group {
                if unlocked {
                    itemList
                } else if hasPIN {
                    unlockGate
                } else {
                    setupGate
                }
            }
            .background(theme.background)
            .navigationTitle("JustForMe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                if unlocked {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showImporter = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("存入文件")
                    }
                }
            }
            .onAppear {
                if !unlocked && hasPIN {
                    tryBiometrics()
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item]) { result in
                if case .success(let url) = result {
                    importItem(url)
                }
            }
            .sheet(item: $openedItem) { item in
                itemDetail(item.url)
            }
        }
    }

    // MARK: - Gates

    private var setupGate: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock")
                .font(.system(size: 34))
                .foregroundStyle(theme.secondaryText)
            Text("给 JustForMe 设个密码")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("只有你和莫栀知道的四位数字。设好之后，进来要先过面容或密码。")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            SecureField("四位密码", text: $pinDraft)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
            SecureField("再输一次", text: $pinConfirm)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
            if let pinError {
                Text(pinError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Button("设好密码") {
                guard pinDraft.count >= 4 else {
                    pinError = "至少四位。"
                    return
                }
                guard pinDraft == pinConfirm else {
                    pinError = "两次不一样，再输一次。"
                    return
                }
                UserDefaults.standard.set(Self.hash(pinDraft),
                                          forKey: "justforme.pinHash")
                pinDraft = ""
                pinConfirm = ""
                pinError = nil
                unlock()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(24)
    }

    private var unlockGate: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 34))
                .foregroundStyle(theme.secondaryText)
            Text("JustForMe 锁着")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("过一下面容，或者输密码。")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
            Button {
                tryBiometrics()
            } label: {
                Label("用面容 ID 打开", systemImage: "faceid")
            }
            .buttonStyle(.borderedProminent)
            SecureField("密码", text: $pinDraft)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
            if let pinError {
                Text(pinError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Button("用密码打开") {
                if Self.hash(pinDraft)
                    == UserDefaults.standard.string(forKey: "justforme.pinHash") {
                    pinDraft = ""
                    pinError = nil
                    unlock()
                } else {
                    pinError = "密码不对。"
                }
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .padding(24)
    }

    private func tryBiometrics() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                        error: &error) else { return }
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                               localizedReason: "打开 JustForMe") { success, _ in
            if success {
                DispatchQueue.main.async { unlock() }
            }
        }
    }

    private func unlock() {
        unlocked = true
        loadItems()
    }

    private static func hash(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data(pin.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Items

    @ViewBuilder
    private var itemList: some View {
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "lock.open")
                    .font(.system(size: 28))
                    .foregroundStyle(theme.secondaryText)
                Text("这里还空着")
                    .font(.headline)
                    .foregroundStyle(theme.primaryText)
                Text("存进来的东西只有过了锁才看得见，列表里只显示条目编号。点右上角 + 存第一件。")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                Button("存入文件") { showImporter = true }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            List {
                ForEach(Array(items.enumerated()), id: \.element) { index, url in
                    Button {
                        openedItem = OpenedItem(url: url)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: icon(for: url))
                                .foregroundStyle(theme.accent)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                // Neutral list names: the
                                // real filename stays
                                // inside the item.
                                Text("条目 \(index + 1)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primaryText)
                                Text(kindLabel(for: url))
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            try? FileManager.default.removeItem(at: url)
                            loadItems()
                        } label: {
                            Label("删掉", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func itemDetail(_ url: URL) -> some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: icon(for: url))
                    .font(.system(size: 40))
                    .foregroundStyle(theme.accent)
                Text(url.lastPathComponent)
                    .font(.headline)
                    .foregroundStyle(theme.primaryText)
                    .multilineTextAlignment(.center)
                Text(kindLabel(for: url))
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                ShareLink(item: url) {
                    Label("分享出去", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                Spacer()
            }
            .padding(24)
            .background(theme.background)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { openedItem = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func icon(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp": return "photo"
        case "mp3", "m4a", "wav", "aac": return "waveform"
        case "mp4", "mov", "m4v": return "play.rectangle"
        default: return "doc"
        }
    }

    private func kindLabel(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp": return "图片"
        case "mp3", "m4a", "wav", "aac": return "音频"
        case "mp4", "mov", "m4v": return "视频"
        default: return "文件"
        }
    }

    private func loadItems() {
        try? FileManager.default.createDirectory(
            at: folderURL, withIntermediateDirectories: true)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        items = contents.sorted {
            let lhs = (try? $0.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let rhs = (try? $1.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (lhs ?? .distantPast) > (rhs ?? .distantPast)
        }
    }

    private func importItem(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.createDirectory(
            at: folderURL, withIntermediateDirectories: true)
        let destination = folderURL.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: url, to: destination)
        loadItems()
    }
}
