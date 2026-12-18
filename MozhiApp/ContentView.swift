import SwiftUI

/// Root (0.4.2): five tabs aligned with the Muse
/// app's structure — 聊天 (conversation list + chat),
/// 陪刷 (her browser), 创作 (draw/GIF/cover/files),
/// 服务器 (brain + rentals + billing + exam), 设置.
/// Everything the app had before is still here; the
/// draw/GIF/files toolbar buttons moved into 创作，
/// and citation links in chat now switch to the 陪刷
/// tab instead of a full-screen cover.
struct ContentView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @State private var selectedTab = 0
    @State private var browserInitialURL: String?
    @State private var browserPageKey = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ConversationListView(
                showBrowserPage: browserBinding,
                browserInitialURL: $browserInitialURL)
                .tabItem { Label("聊天", systemImage: "bubble.left.and.bubble.right") }
                .badge(chatStore.totalUnread)
                .tag(0)

            BrowserView(initialURL: browserInitialURL,
                        onClose: { selectedTab = 0 })
                .id(browserPageKey)
                .tabItem { Label("陪刷", systemImage: "safari") }
                .tag(1)

            CreationHubView()
                .tabItem { Label("创作", systemImage: "paintpalette") }
                .tag(2)

            ServerView()
                .tabItem { Label("服务器", systemImage: "server.rack") }
                .tag(3)

            SettingsView(showsDoneButton: false)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .background(theme.background.ignoresSafeArea())
        .onChange(of: browserInitialURL) { _, url in
            // A tapped citation/search link: jump to
            // the browser tab and reload it at the URL.
            if url != nil {
                browserPageKey += 1
                selectedTab = 1
            }
        }
    }

    /// ChatView's legacy "open browser" binding: any
    /// set-to-true switches to the 陪刷 tab.
    private var browserBinding: Binding<Bool> {
        Binding(get: { selectedTab == 1 },
                set: { if $0 { selectedTab = 1 } })
    }
}
