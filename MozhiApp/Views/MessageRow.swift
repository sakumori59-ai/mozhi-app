import SwiftUI
import UIKit

/// Her messages render un-bubbled (plain text, full width, left);
/// his render as right-side bubbles. Same reading rhythm as the
/// PC app. Drawn images and created files render as cards under
/// her text. System notices are small centered lines.
struct MessageRow: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var creationTools: CreationTools
    let message: ChatMessage

    @State private var showFile = false

    var body: some View {
        switch message.role {
        case .mozhi:
            VStack(alignment: .leading, spacing: 8) {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let imagePath = message.imagePath {
                    drawnImage(path: imagePath)
                }
                if let filePath = message.filePath {
                    fileCard(path: filePath)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

        case .iuL:
            HStack {
                Spacer(minLength: 56)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.bubble, in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 3)

        case .system:
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func drawnImage(path: String) -> some View {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(path)
        if let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private func fileCard(path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        Button {
            showFile = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.primaryText)
                    Text("点开预览 · 可勾选清单 · 可分享导出")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 320)
        .sheet(isPresented: $showFile) {
            if let file = creationTools.files.first(where: { $0.relativePath == path }) {
                FilePreviewView(file: file)
            } else {
                Text("这个文件找不到了（可能被删了）。")
                    .padding()
            }
        }
    }
}
