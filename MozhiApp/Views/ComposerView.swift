import SwiftUI

/// Bottom input area: capsule text field, mic button (placeholder
/// until on-device ASR is wired), draw button (opens the draw
/// page), send button. Buttons sit within thumb reach per spec.
struct ComposerView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onDrawTap: () -> Void

    @State private var micHintShown = false

    var body: some View {
        VStack(spacing: 6) {
            if micHintShown {
                Text("语音输入还在接线，先打字陪我。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    micHintShown = true
                } label: {
                    Image(systemName: "mic")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("语音输入（待接线）")

                Button(action: onDrawTap) {
                    Image(systemName: "paintbrush")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accent)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("画图")

                TextField("和莫栀说话", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(theme.border, lineWidth: 1))
                    .submitLabel(.send)
                    .onSubmit(onSend)

                Button(action: onSend) {
                    Image(systemName: isGenerating ? "hourglass" : "arrow.up.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(canSend ? theme.accent : theme.secondaryText)
                }
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.background)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }
}
