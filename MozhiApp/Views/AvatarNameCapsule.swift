import SwiftUI

/// Replica top-bar metrics, measured off iuL's
/// recordings (0.4.9 量尺轮）: frames are 540px
/// wide, the phone is 390pt, factor 0.722.
/// a-03 / full-16: avatar Ø60pt, capsule
/// single-line 60×33 (r16.5), double-line
/// 101×55 (r20), avatar overlaps the capsule
/// top by 12pt, name 15pt semibold, status
/// 14pt, round buttons Ø48. Header total below
/// the status bar: 86pt single-line, 108pt
/// double-line.
enum ReplicaMetrics {
    static let avatarDiameter: CGFloat = 60
    static let capsuleOverlap: CGFloat = 12
    static let capsuleMinWidth: CGFloat = 60
    static let capsuleSingleHeight: CGFloat = 33
    static let capsuleDoubleHeight: CGFloat = 55
    static let capsuleSingleRadius: CGFloat = 16.5
    static let capsuleDoubleRadius: CGFloat = 20
    static let circleButton: CGFloat = 48
    static let screenMargin: CGFloat = 16
    /// Header content top inset below the safe
    /// area (avatar top sits 5pt under it).
    static let headerTopInset: CGFloat = 5
    /// Buttons align their center with the
    /// avatar center: 5 + 30 − 24 = 11.
    static let headerButtonTopInset: CGFloat = 11
}

/// Two-line circular menu button (iuL 录屏：
/// 左圆形两条线菜单钮 — two strokes, not the
/// three-line hamburger). Ø48 (a-03 量得
/// 45–50), strokes 18×2, gap 5.
struct TwoLineMenuButton: View {
    @EnvironmentObject private var theme: DayNightTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Capsule().frame(width: 18, height: 2)
                Capsule().frame(width: 18, height: 2)
            }
            .foregroundStyle(theme.primaryText)
            .frame(width: ReplicaMetrics.circleButton,
                   height: ReplicaMetrics.circleButton)
            .background(theme.surface, in: Circle())
            .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel("打开侧边菜单")
    }
}

/// Round icon button Ø48 — the ••• / sliders /
/// share circles of the recordings.
struct CircleIconButton: View {
    @EnvironmentObject private var theme: DayNightTheme
    let systemImage: String
    var iconSize: CGFloat = 17
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: ReplicaMetrics.circleButton,
                       height: ReplicaMetrics.circleButton)
                .background(theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel(label)
    }
}

/// Stacked avatar + name capsule (iuL 录屏帧
/// a-03 / full-16, 0.4.9 按量尺重做）: the Ø60
/// avatar presses onto the capsule's top,
/// overlapping it by 12pt. Idle: name only,
/// capsule 33pt tall, pill radius. Working:
/// name + status word inside the same capsule,
/// 55pt tall, radius 20. The capsule hugs its
/// text (horizontal padding 15) with a 60pt
/// minimum width — the avatar's own width.
struct AvatarNameCapsule: View {
    @EnvironmentObject private var theme: DayNightTheme
    let name: String
    let statusText: String
    var working: Bool = false
    var onTap: () -> Void = {}

    private var avatarSize: CGFloat {
        ReplicaMetrics.avatarDiameter * theme.avatarScale
    }

    private var isDoubleLine: Bool { !statusText.isEmpty }

    private var capsuleHeight: CGFloat {
        isDoubleLine ? ReplicaMetrics.capsuleDoubleHeight
                     : ReplicaMetrics.capsuleSingleHeight
    }

    private var capsuleRadius: CGFloat {
        isDoubleLine ? ReplicaMetrics.capsuleDoubleRadius
                     : ReplicaMetrics.capsuleSingleRadius
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .top) {
                VStack(spacing: 1) {
                    Text(name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    if isDoubleLine {
                        Text(statusText)
                            .font(.system(size: 14))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 15)
                // Capsule hugs its text but never
                // past 240pt — a long status line
                // truncates instead of stretching
                // the pill across the bar (0.4.11,
                // iuL 18:42 截图）.
                .frame(minWidth: ReplicaMetrics.capsuleMinWidth,
                       maxWidth: 240,
                       minHeight: capsuleHeight)
                .background(theme.surface,
                            in: RoundedRectangle(cornerRadius: capsuleRadius))
                .overlay(RoundedRectangle(cornerRadius: capsuleRadius)
                    .stroke(theme.border, lineWidth: 1))
                .padding(.top, avatarSize - ReplicaMetrics.capsuleOverlap)

                MozhiAvatar(size: avatarSize, animated: true,
                            thinking: working, working: working)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("看莫栀的状态")
    }
}

/// The replica top bar shared by chat and the
/// tab pages (iuL 录屏）: two-line menu button,
/// centered avatar capsule, trailing circle
/// button(s). Buttons sit with their center on
/// the avatar's center line. The bar is tall
/// (86/108pt) — a system toolbar cannot hold
/// it, so pages mount this in a top safe-area
/// inset and hide the navigation bar.
struct ReplicaTopBar<Trailing: View>: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var chatStore: ChatStore
    @EnvironmentObject private var doorState: DoorStateService
    var onOpenDrawer: () -> Void = {}
    var onAvatarTap: () -> Void = {}
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack(alignment: .top) {
            HStack(alignment: .top, spacing: 8) {
                TwoLineMenuButton { onOpenDrawer() }
                Spacer()
                trailing()
            }
            .padding(.top, ReplicaMetrics.headerButtonTopInset)

            AvatarNameCapsule(
                name: "莫栀",
                statusText: chatStore.isGenerating
                    ? "努力工作中" : doorState.shortStatusLineText,
                working: chatStore.isGenerating) {
                onAvatarTap()
            }
            .padding(.top, ReplicaMetrics.headerTopInset)
        }
        .padding(.horizontal, ReplicaMetrics.screenMargin)
        .padding(.bottom, 6)
        .background(theme.background)
    }
}

extension DoorStateService {
    /// Short form of the status line for tight
    /// spots (top-bar capsule, status-page
    /// header): the full line's failed state
    /// （「服务器没连上 · 状态还没同步」) stretched
    /// the capsule in 0.4.10. Display-only —
    /// DoorStateService itself is untouched.
    var shortStatusLineText: String {
        switch syncState {
        case .online, .idle:
            return statusLineText
        case .syncing:
            return "正在同步"
        case .cachedOffline:
            return "离线 · 本地缓存"
        case .failed:
            return "服务器没连上"
        }
    }
}

extension ReplicaTopBar where Trailing == EmptyView {
    init(onOpenDrawer: @escaping () -> Void = {},
         onAvatarTap: @escaping () -> Void = {}) {
        self.onOpenDrawer = onOpenDrawer
        self.onAvatarTap = onAvatarTap
        self.trailing = { EmptyView() }
    }
}
