import SwiftUI

/// Root shell (0.4.6, Muse replica): five tabs
/// （主聊天 / 动态 / 点子 / 目标 / 资源库） under a
/// floating capsule tab bar, plus the side menu
/// sliding in from the left and pushing the content
/// aside. The old 陪刷/创作/服务器/设置 tabs moved
/// into the side menu's 「莫栀的」section — nothing
/// was removed, entries moved. Chat logic (0.4.5
/// server body + door) is untouched underneath.
struct ContentView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore

    @State private var selection: RootTab = .chat
    @State private var drawerOpen = false
    @State private var destination: DrawerDestination?
    @State private var showTogether = false
    @State private var showSearch = false
    @State private var showHelp = false
    @AppStorage("settings.shakeToReport") private var shakeToReport = true
    @State private var browserInitialURL: String?
    @State private var browserPageKey = 0
    /// Drawer → conversation list hand-offs.
    @State private var openConversationRequest: UUID?
    @State private var newConversationRequest = false
    /// True while a chat thread is pushed; the tab
    /// bar hides so the composer owns the bottom.
    @State private var isChatOpen = false

    /// full-01 量得：菜单宽 314pt，内容被推到
    /// 314 处、右侧露 76pt 一截，不缩放.
    private let drawerWidth: CGFloat = 314

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                // Side menu underneath, revealed as the
                // content slides right (iuL 录屏：侧边
                // 菜单从左滑出，聊天区被推到右侧露出一截）.
                SideDrawerView(
                    selection: $selection,
                    onSelectTab: { tab in
                        selection = tab
                        closeDrawer()
                    },
                    onOpenConversation: { id in
                        selection = .chat
                        openConversationRequest = id
                        closeDrawer()
                    },
                    onNewConversation: {
                        selection = .chat
                        newConversationRequest = true
                        closeDrawer()
                    },
                    onDestination: { target in
                        closeDrawer()
                        present(target)
                    },
                    onSearch: {
                        closeDrawer()
                        showSearch = true
                    },
                    onClose: { closeDrawer() })
                    .frame(width: drawerWidth)
                    .frame(maxHeight: .infinity)

                mainContent
                    .frame(width: geo.size.width, height: geo.size.height)
                    .background(theme.background)
                    .clipShape(RoundedRectangle(
                        cornerRadius: drawerOpen ? 24 : 0))
                    .shadow(color: .black.opacity(drawerOpen ? 0.25 : 0),
                            radius: 12, x: -4)
                    .offset(x: drawerOpen ? drawerWidth : 0)
                    .disabled(drawerOpen)
                    .overlay {
                        if drawerOpen {
                            Color.black.opacity(0.001)
                                .onTapGesture { closeDrawer() }
                        }
                    }
                    .animation(.easeInOut(duration: 0.26), value: drawerOpen)
            }
            .background(theme.drawerBackground.ignoresSafeArea())
        }
        .onChange(of: browserInitialURL) { _, url in
            // A tapped citation/search link: open the
            // 小电脑 browser full-screen at the URL.
            if url != nil {
                browserPageKey += 1
                showTogether = true
            }
        }
        .fullScreenCover(isPresented: $showTogether) {
            BrowserView(initialURL: browserInitialURL,
                        onClose: { showTogether = false })
                .id(browserPageKey)
        }
        .sheet(item: $destination) { target in
            destinationSheet(target)
        }
        .sheet(isPresented: $showSearch) {
            SearchView { url in
                browserInitialURL = url
            }
        }
        // 摇晃手机来报告问题 (0.4.8): a shake
        // opens the feedback page when the
        // setting is on.
        .onReceive(NotificationCenter.default.publisher(
            for: .mozhiShakeToReport)) { _ in
            if shakeToReport { showHelp = true }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                HelpSupportView()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("关闭") { showHelp = false }
                        }
                    }
            }
        }
    }

    // MARK: - Main content + floating tab bar

    private var mainContent: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selection {
                case .chat:
                    ConversationListView(
                        showBrowserPage: browserBinding,
                        browserInitialURL: $browserInitialURL,
                        onOpenDrawer: { openDrawer() },
                        openConversationRequest: $openConversationRequest,
                        newConversationRequest: $newConversationRequest,
                        isChatOpen: $isChatOpen)
                case .feed:
                    FeedView(onOpenDrawer: { openDrawer() },
                             onDiscuss: discussInChat)
                case .ideas:
                    IdeasView(onOpenDrawer: { openDrawer() },
                              onDiscuss: discussInChat)
                case .goals:
                    GoalsView(onOpenDrawer: { openDrawer() })
                case .library:
                    LibraryView(onOpenDrawer: { openDrawer() },
                                onOpenLink: { url in
                                    browserInitialURL = url
                                })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaPadding(.bottom, 72)

            // full-06 量得：聊天里标签栏也在，
            // 输入胶囊浮在它上方 8pt；标签栏下
            // 缘离物理屏底 21pt（安全区 34 −
            // offset 13).
            RootTabBar(selection: $selection)
                .offset(y: 13)
        }
    }

    /// ChatView's legacy "open browser" binding: any
    /// set-to-true opens the 小电脑 full-screen.
    private var browserBinding: Binding<Bool> {
        Binding(get: { showTogether },
                set: { if $0 { showTogether = true } })
    }

    /// 动态/点子里的「聊聊 / 就这么做」: land in the
    /// current chat with the topic pre-filled as a
    /// draft — iuL still taps send himself.
    private func discussInChat(_ draft: String) {
        selection = .chat
        if let id = chatStore.currentConversationID {
            chatStore.setDraft(draft, for: id)
            openConversationRequest = id
        }
    }

    // MARK: - Drawer mechanics

    private func openDrawer() {
        withAnimation(.easeInOut(duration: 0.26)) { drawerOpen = true }
    }

    private func closeDrawer() {
        withAnimation(.easeInOut(duration: 0.26)) { drawerOpen = false }
    }

    private func present(_ target: DrawerDestination) {
        if target == .together {
            browserPageKey += 1
            showTogether = true
        } else {
            // Let the drawer finish closing before the
            // sheet rises, so the two animations do
            // not fight.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                destination = target
            }
        }
    }

    @ViewBuilder
    private func destinationSheet(_ target: DrawerDestination) -> some View {
        switch target {
        case .status:
            StatusView(onOpenBrowser: {
                destination = nil
                browserPageKey += 1
                showTogether = true
            })
        case .server:
            ServerView()
        case .justForMe:
            JustForMeView()
        case .together:
            BrowserView(initialURL: browserInitialURL,
                        onClose: { destination = nil })
        case .creation:
            CreationHubView()
        case .crypto:
            CryptoPositionsView()
        case .ears:
            EarsView(onDiscuss: { draft in
                destination = nil
                discussInChat(draft)
            })
        case .dreams:
            DreamsDiaryView()
        case .localBody:
            LocalBodyView()
        case .connectors:
            ConnectorsView(onDestination: { next in
                destination = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    present(next)
                }
            })
        case .settings:
            SettingsView(showsDoneButton: true)
        case .archived:
            ArchivedChatsView(onOpen: { id in
                destination = nil
                selection = .chat
                openConversationRequest = id
            })
        }
    }
}
