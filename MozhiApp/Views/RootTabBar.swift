import SwiftUI

/// The five replica tabs (0.4.6, Muse 规格）:
/// 主聊天 / 动态 / 点子 / 目标 / 资源库.
enum RootTab: Int, CaseIterable, Identifiable {
    case chat
    case feed
    case ideas
    case goals
    case library

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .chat: return "主聊天"
        case .feed: return "动态"
        case .ideas: return "点子"
        case .goals: return "目标"
        case .library: return "资源库"
        }
    }

    /// Spec icons: 聊天（气泡）· 动态（文件）·
    /// 点子（灯泡）· 目标（方框勾）· 资源库（四图形）.
    /// full-06 量得：单气泡轮廓（不是双气泡）.
    var icon: String {
        switch self {
        case .chat: return "bubble.left"
        case .feed: return "doc.text"
        case .ideas: return "lightbulb"
        case .goals: return "checkmark.square"
        case .library: return "square.grid.2x2"
        }
    }
}

/// Floating capsule tab bar (iuL 录屏 full-06
/// 量得，0.4.9): bar 346×62, radius 31; the
/// selected pill is 86×54 — wider than the
/// 62pt slot pitch, exactly as in the frame;
/// icons ≈26pt outline. Bottom edge sits
/// 21pt above the physical screen bottom
/// (ContentView offsets it into the home-
/// indicator zone).
struct RootTabBar: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @Binding var selection: RootTab
    /// Tapping the already-selected tab again
    /// (chat: pop back to the conversation
    /// list, 0.4.11).
    var onReselect: (RootTab) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RootTab.allCases) { tab in
                Button {
                    if selection == tab {
                        onReselect(tab)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selection = tab
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 25, weight: .regular))
                            .foregroundStyle(selection == tab
                                             ? theme.primaryText
                                             : theme.secondaryText)
                            .frame(width: 86, height: 54)
                            .background(selection == tab
                                        ? theme.tabSelected : Color.clear,
                                        in: Capsule())
                        if tab == .chat, chatStore.totalUnread > 0 {
                            Text(chatStore.totalUnread > 99
                                 ? "99+" : "\(chatStore.totalUnread)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.red, in: Capsule())
                                .offset(x: 2, y: -1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 4)
        .frame(width: 346, height: 62)
        .background(theme.surface.opacity(0.96), in: Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }
}
