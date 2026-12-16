import SwiftUI
import UIKit

/// Her messages render un-bubbled (plain text, full width, left);
/// his render as right-side bubbles. Same reading rhythm as the
/// PC app. System notices are small centered lines.
struct MessageRow: View {
    @EnvironmentObject private var theme: DayNightTheme
    let message: ChatMessage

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
}
