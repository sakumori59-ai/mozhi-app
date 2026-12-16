import SwiftUI

/// "我的文件": everything she created (notes, checklists,
/// articles, code snippets) under Documents/MozhiFiles/.
struct FilesView: View {
    @EnvironmentObject private var creationTools: CreationTools
    @Environment(\.dismiss) private var dismiss

    @State private var selected: CreatedFile?
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showToday = false

    var body: some View {
        NavigationStack {
            List {
                if creationTools.files.isEmpty {
                    Text("还没有文件。和她说「帮我写一份清单」，她写好会出现在这里。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(creationTools.files) { file in
                    Button {
                        selected = file
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name)
                                    .foregroundStyle(.primary)
                                Text("\(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)) · \(file.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        creationTools.delete(creationTools.files[index])
                    }
                }
            }
            .navigationTitle("我的文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        newFileName = ""
                        showNewFile = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建文件")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showToday = true
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("今日")
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showToday) {
                TodayView()
            }
            .alert("新建文件", isPresented: $showNewFile) {
                TextField("文件名（如 购物清单.md）", text: $newFileName)
                Button("创建") {
                    let name = CreationTools.sanitizedName(newFileName)
                    if let file = try? creationTools.writeDirect(name: name, content: "# \(name)\n\n") {
                        selected = file
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(item: $selected) { file in
                FilePreviewView(file: file)
            }
            .onAppear { creationTools.refresh() }
        }
    }
}
