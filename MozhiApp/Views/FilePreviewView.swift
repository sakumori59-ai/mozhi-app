import SwiftUI

/// Document preview for a created file: basic Markdown rendering
/// (headings, lists, code blocks), tappable checklists that write
/// back to the file, an edit mode, and system share/export.
struct FilePreviewView: View {
    @EnvironmentObject private var creationTools: CreationTools
    @Environment(\.dismiss) private var dismiss
    let file: CreatedFile

    @State private var content = ""
    @State private var isEditing = false
    @State private var loadError: String?
    @State private var pdfURL: URL?
    @State private var exportError: String?

    var body: some View {
        NavigationStack {
            Group {
                if isEditing {
                    TextEditor(text: $content)
                        .font(.body.monospaced())
                        .padding(8)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(blocks) { block in
                                blockView(block)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: file.url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("分享导出")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let pdfURL {
                        ShareLink(item: pdfURL) {
                            Image(systemName: "doc.richtext")
                        }
                        .accessibilityLabel("分享 PDF")
                    } else {
                        Button {
                            exportPDF()
                        } label: {
                            Image(systemName: "doc.richtext")
                        }
                        .accessibilityLabel("导出 PDF")
                    }
                    Button(isEditing ? "保存" : "编辑") {
                        if isEditing {
                            _ = try? creationTools.writeDirect(name: file.name, content: content)
                        }
                        isEditing.toggle()
                    }
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear(perform: load)
            .alert("导出没成", isPresented: Binding(get: { exportError != nil },
                                                    set: { if !$0 { exportError = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(exportError ?? "")
            }
        }
    }

    private func exportPDF() {
        if isEditing {
            _ = try? creationTools.writeDirect(name: file.name, content: content)
            isEditing = false
        }
        do {
            pdfURL = try creationTools.exportPDF(file)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func load() {
        do {
            content = try creationTools.readFile(name: file.name)
        } catch {
            loadError = error.localizedDescription
            content = ""
        }
    }

    // MARK: - Markdown blocks

    enum Block: Identifiable {
        case heading(level: Int, text: String, id: Int)
        case paragraph(text: String, id: Int)
        case bullet(text: String, id: Int)
        case checklist(text: String, done: Bool, lineIndex: Int, id: Int)
        case code(text: String, id: Int)

        var id: Int {
            switch self {
            case .heading(_, _, let id): return id
            case .paragraph(_, let id): return id
            case .bullet(_, let id): return id
            case .checklist(_, _, _, let id): return id
            case .code(_, let id): return id
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var nextID = 0
        var inCode = false
        var codeLines: [String] = []
        let lines = content.components(separatedBy: "\n")
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine
            if line.hasPrefix("```") {
                if inCode {
                    result.append(.code(text: codeLines.joined(separator: "\n"), id: nextID))
                    nextID += 1
                    codeLines = []
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if inCode {
                codeLines.append(line)
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("- [ ]") || trimmed.hasPrefix("- [x]") || trimmed.hasPrefix("- [X]") {
                let done = !trimmed.hasPrefix("- [ ]")
                let text = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                result.append(.checklist(text: text, done: done, lineIndex: index, id: nextID))
            } else if trimmed.hasPrefix("### ") {
                result.append(.heading(level: 3, text: String(trimmed.dropFirst(4)), id: nextID))
            } else if trimmed.hasPrefix("## ") {
                result.append(.heading(level: 2, text: String(trimmed.dropFirst(3)), id: nextID))
            } else if trimmed.hasPrefix("# ") {
                result.append(.heading(level: 1, text: String(trimmed.dropFirst(2)), id: nextID))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                result.append(.bullet(text: String(trimmed.dropFirst(2)), id: nextID))
            } else {
                result.append(.paragraph(text: trimmed, id: nextID))
            }
            nextID += 1
        }
        if inCode {
            result.append(.code(text: codeLines.joined(separator: "\n"), id: nextID))
        }
        return result
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let text, _):
            Text(inline(text))
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, level == 1 ? 4 : 8)
        case .paragraph(let text, _):
            Text(inline(text)).font(.body)
        case .bullet(let text, _):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                Text(inline(text)).font(.body)
            }
        case .checklist(let text, let done, let lineIndex, _):
            Button {
                creationTools.toggleChecklistItem(file: file, lineIndex: lineIndex)
                load()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .foregroundStyle(done ? Color.accentColor : Color.secondary)
                    Text(inline(text))
                        .font(.body)
                        .strikethrough(done)
                        .foregroundStyle(done ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
        case .code(let text, _):
            Text(text)
                .font(.footnote.monospaced())
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .textSelection(.enabled)
        }
    }

    /// Inline Markdown (bold/italic/links) via AttributedString,
    /// plain text fallback.
    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}
