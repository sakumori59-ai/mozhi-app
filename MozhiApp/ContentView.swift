import SwiftUI
import UIKit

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
    /// Live edge-drag distance while opening or
    /// closing the drawer (0.4.11): the content
    /// follows the finger, then snaps.
    @State private var drawerDrag: CGFloat = 0
    /// True while the software keyboard is up:
    /// the tab bar hides and the composer rides
    /// the keyboard (iuL 录屏 full-06).
    @State private var keyboardVisible = false
    /// Drawer/tab-bar 主聊天 hand-off: pop the
    /// chat stack back to the conversation list.
    @State private var popToRootRequest = false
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

    /// Content x-offset: parked at drawerWidth
    /// when open, following the finger mid-drag.
    private var drawerOffset: CGFloat {
        let base: CGFloat = drawerOpen ? drawerWidth : 0
        return min(max(base + drawerDrag, 0), drawerWidth)
    }

    /// Left-edge rightward drag opens the menu.
    /// Starts only within 28pt of the left edge
    /// so message swipe-to-reply and list swipe
    /// actions keep their own territory.
    private var edgeOpenGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard !drawerOpen,
                      value.startLocation.x < 28,
                      value.translation.width > 0 else { return }
                drawerDrag = min(value.translation.width, drawerWidth)
            }
            .onEnded { _ in
                guard !drawerOpen, drawerDrag > 0 else { return }
                if drawerDrag > 80 {
                    openDrawer()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) { drawerDrag = 0 }
                }
            }
    }

    /// Leftward drag on the open menu (or its
    /// revealed strip) closes it.
    private var drawerDragGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard drawerOpen, value.translation.width < 0,
                      abs(value.translation.width) > abs(value.translation.height)
                else { return }
                drawerDrag = max(value.translation.width, -drawerWidth)
            }
            .onEnded { _ in
                guard drawerOpen, drawerDrag < 0 else { return }
                if drawerDrag < -80 {
                    closeDrawer()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) { drawerDrag = 0 }
                }
            }
    }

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
                        // 主聊天 means the list, not
                        // whatever thread was open.
                        if tab == .chat { popToRootRequest = true }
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
                    // Swipe-left anywhere on the menu
                    // closes it; simultaneous so the
                    // menu's own ScrollView still
                    // scrolls vertically (0.4.11).
                    .simultaneousGesture(drawerDragGesture)

                mainContent
                    .frame(width: geo.size.width, height: geo.size.height)
                    .background(theme.background)
                    .clipShape(RoundedRectangle(
                        cornerRadius: drawerOffset > 0 ? 24 : 0))
                    .shadow(color: .black.opacity(drawerOffset > 0 ? 0.25 : 0),
                            radius: 12, x: -4)
                    .offset(x: drawerOffset)
                    // Left-edge swipe opens the menu
                    // from any page, chat included
                    // (0.4.11; the chat page hides
                    // the nav bar, so this is its
                    // way back to the main UI).
                    .simultaneousGesture(edgeOpenGesture)
                    .animation(.easeInOut(duration: 0.26), value: drawerOpen)

                // Tap-catcher over ONLY the revealed
                // strip of content. 0.4.10 put this
                // as an overlay on the offset
                // mainContent; its hit area covered
                // the whole screen, so the menu
                // underneath could not scroll and
                // any tap closed it. Framed and
                // positioned explicitly now.
                if drawerOpen {
                    Color.black.opacity(0.001)
                        .frame(width: max(0, geo.size.width - drawerWidth
                                          - drawerDrag),
                               height: geo.size.height)
                        .offset(x: drawerWidth + drawerDrag)
                        .onTapGesture { closeDrawer() }
                        .gesture(drawerDragGesture)
                }
            }
            .background(theme.drawerBackground.ignoresSafeArea())
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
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
                        popToRootRequest: $popToRootRequest,
                        isChatOpen: $isChatOpen,
                        bottomClearance: keyboardVisible ? 0 : 57)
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
            // Bottom clearance for the floating
            // tab bar: its top edge sits 49pt
            // above the safe-area bottom (62 tall,
            // offset 13 into the home-indicator
            // zone); content clears it by 8pt →
            // 57. This padding alone did NOT
            // reach the pushed ChatView's
            // composer inset in 0.4.10 (the
            // NavigationStack resets it), so the
            // composer carries its own clearance
            // (bottomClearance) and this padding
            // serves the tab pages and the list.
            .safeAreaPadding(.bottom, keyboardVisible ? 0 : 57)

            // full-06 量得：聊天里标签栏也在，
            // 输入胶囊浮在它上方 8pt；标签栏下
            // 缘离物理屏底 21pt（安全区 34 −
            // offset 13). Keyboard up: the bar
            // sinks away and the composer rides
            // the keyboard.
            RootTabBar(selection: $selection) { tab in
                if tab == .chat { popToRootRequest = true }
            }
            .offset(y: keyboardVisible ? 90 : 13)
            .opacity(keyboardVisible ? 0 : 1)
            .allowsHitTesting(!keyboardVisible)
            .animation(.easeInOut(duration: 0.22), value: keyboardVisible)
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
        withAnimation(.easeInOut(duration: 0.26)) {
            drawerOpen = true
            drawerDrag = 0
        }
    }

    private func closeDrawer() {
        withAnimation(.easeInOut(duration: 0.26)) {
            drawerOpen = false
            drawerDrag = 0
        }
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
