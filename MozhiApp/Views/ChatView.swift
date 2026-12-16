import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var creationTools: CreationTools
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var showBrowserPage: Bool

    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(chatStore.messages) { message in
                            MessageRow(message: message)
                                .id(message.id)
                        }
                        if chatStore.isGenerating {
                            generatingRow
                                .id("generating")
                        }
                        if chatStore.isDrawing {
                            statusRow(text: "莫栀在画……")
                                .id("drawing")
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: chatStore.messages.count) { _, _ in scrollToBottom(proxy) }
                .onChange(of: chatStore.streamingText) { _, _ in scrollToBottom(proxy) }
                .onChange(of: chatStore.isGenerating) { _, _ in scrollToBottom(proxy) }
            }

            Divider().overlay(theme.border)

            ComposerView(draft: $draft,
                         isGenerating: chatStore.isGenerating,
                         onSend: send,
                         onStop: { chatStore.stopGenerating() },
                         onQuickDraw: { chatStore.drawInChat(prompt: draft) },
                         onBrowserTap: { showBrowserPage = true })
        }
        .background(theme.background)
        .alert(item: $creationTools.pendingWrite) { pending in
            Alert(title: Text(pending.isEdit ? "她想改文件" : "她想写个文件"),
                  message: Text("「\(pending.name)」\n\(pending.preview)"),
                  primaryButton: .default(Text("写入")) {
                      creationTools.confirmPendingWrite()
                  },
                  secondaryButton: .cancel(Text("不要")) {
                      creationTools.rejectPendingWrite()
                  })
        }
    }

    /// Streaming display: while she thinks, the placeholder; once
    /// spoken text starts forming, her partial words stream in.
    /// Think content is never shown.
    @ViewBuilder
    private var generatingRow: some View {
        if chatStore.streamingText.isEmpty {
            statusRow(text: "莫栀在想……")
        } else {
            Text(chatStore.streamingText)
                .font(.body)
                .foregroundStyle(theme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        }
    }

    private func statusRow(text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if chatStore.isGenerating {
                proxy.scrollTo("generating", anchor: .bottom)
            } else if let last = chatStore.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private func send() {
        let text = draft
        draft = ""
        chatStore.send(text)
    }
}
