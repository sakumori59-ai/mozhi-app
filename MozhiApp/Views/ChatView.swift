import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var memoryPackStore: MemoryPackStore
    @EnvironmentObject private var theme: DayNightTheme
    @Binding var showDrawPage: Bool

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
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("莫栀在想……")
                                    .font(.footnote)
                                    .foregroundStyle(theme.secondaryText)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: chatStore.messages.count) { _, _ in
                    if let last = chatStore.messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            Divider().overlay(theme.border)

            ComposerView(draft: $draft,
                         isGenerating: chatStore.isGenerating,
                         onSend: send,
                         onDrawTap: { showDrawPage = true })
        }
        .background(theme.background)
    }

    private func send() {
        let text = draft
        draft = ""
        chatStore.send(text)
    }
}
