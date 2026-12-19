import UIKit
import SwiftUI

/// Appearance (0.4.7, iuL 对照修正）: three modes
/// exactly like Muse's 外观页 — 系统 / 浅色 / 深色.
/// The recordings were taken at 4am under the
/// system dark appearance; nothing in the app is
/// hard-coded black. Every surface reads semantic
/// colors from here, so flipping the mode (or the
/// system, in 系统 mode) recolors the whole app:
/// side menu white in light, near-black in dark;
/// her bubble light grey in light, dark grey in
/// dark; his bubble stays Muse blue in both.
final class DayNightTheme: ObservableObject {
    enum Mode: String, CaseIterable {
        case system
        case light
        case dark

        var label: String {
            switch self {
            case .system: return "系统"
            case .light: return "浅色"
            case .dark: return "深色"
            }
        }
    }

    @Published var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue,
                                      forKey: "theme.mode")
            refresh()
        }
    }
    @Published private(set) var isDay: Bool

    /// Chat theme accent (外观页聊天主题色圆）:
    /// first circle is her avatar (default blue),
    /// then plain colors. Drives his bubble and
    /// the replica blue accents.
    @Published var chatThemeIndex: Int {
        didSet {
            UserDefaults.standard.set(chatThemeIndex,
                                      forKey: "theme.chatThemeIndex")
        }
    }

    /// Bumped whenever her avatar image changes
    /// (status-page 编辑头像）, so every MozhiAvatar
    /// on screen re-reads the image at once.
    @Published var avatarVersion = 0

    /// Avatar size / background （虚拟形象外观）.
    @Published var avatarSizeLabel: String {
        didSet {
            UserDefaults.standard.set(avatarSizeLabel,
                                      forKey: "theme.avatarSize")
        }
    }
    @Published var avatarBackgroundLabel: String {
        didSet {
            UserDefaults.standard.set(avatarBackgroundLabel,
                                      forKey: "theme.avatarBackground")
        }
    }

    private var timer: Timer?

    init() {
        let defaults = UserDefaults.standard
        // Migrate the pre-0.4.7 follow-system toggle:
        // following the system stays 系统； the old
        // time-of-day mode becomes 系统 too (iuL
        // 定：主题跟随系统，不按时间猜）.
        if let raw = defaults.string(forKey: "theme.mode"),
           let saved = Mode(rawValue: raw) {
            self.mode = saved
        } else {
            self.mode = .system
        }
        self.chatThemeIndex = defaults.object(
            forKey: "theme.chatThemeIndex") as? Int ?? 0
        self.avatarSizeLabel = defaults.string(
            forKey: "theme.avatarSize") ?? "中"
        self.avatarBackgroundLabel = defaults.string(
            forKey: "theme.avatarBackground") ?? "系统"
        self.isDay = true
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    static var systemIsDark: Bool {
        UITraitCollection.current.userInterfaceStyle == .dark
    }

    func refresh() {
        let day: Bool
        switch mode {
        case .system: day = !Self.systemIsDark
        case .light: day = true
        case .dark: day = false
        }
        if day != isDay { isDay = day }
    }

    deinit { timer?.invalidate() }

    /// nil in 系统 mode: SwiftUI then uses the
    /// system scheme and `isDay` tracks it for the
    /// custom palette. Forced modes pin the scheme.
    var colorScheme: ColorScheme? {
        switch mode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Legacy shim for any pre-0.4.7 call site.
    var followSystem: Bool { mode == .system }

    // MARK: - Semantic palette

    var background: Color {
        isDay ? Color(red: 0.98, green: 0.97, blue: 0.95)
              : Color(red: 0.07, green: 0.07, blue: 0.09)
    }

    /// Side menu surface: white in light, the
    /// near-black of the 4am recordings in dark.
    var drawerBackground: Color {
        isDay ? Color.white
              : Color(red: 0.03, green: 0.03, blue: 0.04)
    }

    /// Cards and grouped rows.
    var card: Color {
        isDay ? Color.white
              : Color(red: 0.13, green: 0.13, blue: 0.15)
    }

    var primaryText: Color {
        isDay ? Color(red: 0.13, green: 0.12, blue: 0.11)
              : Color(red: 0.92, green: 0.91, blue: 0.89)
    }

    var secondaryText: Color {
        isDay ? Color(red: 0.45, green: 0.43, blue: 0.40)
              : Color(red: 0.62, green: 0.60, blue: 0.57)
    }

    /// His right-side bubble: Muse blue in both
    /// modes, tinted by the chat-theme circle.
    var bubble: Color {
        Self.chatThemeColors[chatThemeIndex].bubble(isDay: isDay)
    }

    /// Text on his bubble: white on the colored
    /// themes, dark on the white theme.
    var bubbleText: Color {
        chatThemeIndex == 2
            ? Color(red: 0.15, green: 0.14, blue: 0.13)
            : .white
    }

    /// Her bubble: light grey in light mode, dark
    /// grey in dark — left-aligned, wide.
    var herBubble: Color {
        isDay ? Color(red: 0.93, green: 0.92, blue: 0.90)
              : Color(red: 0.17, green: 0.17, blue: 0.19)
    }

    /// Muse blue: send arrow, back-to-bottom,
    /// links and other replica accents.
    var museBlue: Color {
        Self.chatThemeColors[chatThemeIndex].accent(isDay: isDay)
    }

    /// Selected capsule in the floating tab bar and
    /// the side menu.
    var tabSelected: Color {
        isDay ? Color(red: 0.90, green: 0.89, blue: 0.87)
              : Color(red: 0.28, green: 0.28, blue: 0.31)
    }

    /// Capsule input + toolbar surfaces.
    var surface: Color {
        isDay ? Color.white
              : Color(red: 0.13, green: 0.13, blue: 0.15)
    }

    /// Hairline separators and capsule strokes.
    var border: Color {
        isDay ? Color(red: 0.88, green: 0.86, blue: 0.83)
              : Color(red: 0.25, green: 0.25, blue: 0.27)
    }

    var separator: Color { border }

    var accent: Color {
        // Gardenia-leaf green, muted in both modes.
        isDay ? Color(red: 0.30, green: 0.45, blue: 0.32)
              : Color(red: 0.55, green: 0.72, blue: 0.57)
    }

    // MARK: - Chat theme circles （外观页）

    struct ChatThemeColor {
        let name: String
        let lightBubble: Color
        let darkBubble: Color
        let lightAccent: Color
        let darkAccent: Color

        func bubble(isDay: Bool) -> Color { isDay ? lightBubble : darkBubble }
        func accent(isDay: Bool) -> Color { isDay ? lightAccent : darkAccent }
    }

    /// Circle order matches iuL's recording frame
    /// full-10: avatar first (default), then blue,
    /// white, brown, blue, purple, pink, orange.
    static let chatThemeColors: [ChatThemeColor] = [
        ChatThemeColor(
            name: "莫栀",
            lightBubble: Color(red: 0.20, green: 0.48, blue: 0.98),
            darkBubble: Color(red: 0.16, green: 0.38, blue: 0.92),
            lightAccent: Color(red: 0.18, green: 0.43, blue: 0.93),
            darkAccent: Color(red: 0.35, green: 0.58, blue: 1.00)),
        ChatThemeColor(
            name: "蓝",
            lightBubble: Color(red: 0.20, green: 0.48, blue: 0.98),
            darkBubble: Color(red: 0.16, green: 0.38, blue: 0.92),
            lightAccent: Color(red: 0.18, green: 0.43, blue: 0.93),
            darkAccent: Color(red: 0.35, green: 0.58, blue: 1.00)),
        ChatThemeColor(
            name: "白",
            lightBubble: Color(red: 0.94, green: 0.94, blue: 0.93),
            darkBubble: Color(red: 0.90, green: 0.90, blue: 0.89),
            lightAccent: Color(red: 0.35, green: 0.35, blue: 0.36),
            darkAccent: Color(red: 0.85, green: 0.85, blue: 0.86)),
        ChatThemeColor(
            name: "棕",
            lightBubble: Color(red: 0.62, green: 0.48, blue: 0.36),
            darkBubble: Color(red: 0.55, green: 0.42, blue: 0.31),
            lightAccent: Color(red: 0.55, green: 0.42, blue: 0.31),
            darkAccent: Color(red: 0.72, green: 0.58, blue: 0.44)),
        ChatThemeColor(
            name: "深蓝",
            lightBubble: Color(red: 0.12, green: 0.36, blue: 0.88),
            darkBubble: Color(red: 0.10, green: 0.32, blue: 0.82),
            lightAccent: Color(red: 0.12, green: 0.36, blue: 0.88),
            darkAccent: Color(red: 0.30, green: 0.52, blue: 0.98)),
        ChatThemeColor(
            name: "紫",
            lightBubble: Color(red: 0.62, green: 0.36, blue: 0.92),
            darkBubble: Color(red: 0.55, green: 0.30, blue: 0.86),
            lightAccent: Color(red: 0.55, green: 0.30, blue: 0.86),
            darkAccent: Color(red: 0.72, green: 0.50, blue: 0.98)),
        ChatThemeColor(
            name: "粉",
            lightBubble: Color(red: 0.92, green: 0.24, blue: 0.52),
            darkBubble: Color(red: 0.86, green: 0.20, blue: 0.46),
            lightAccent: Color(red: 0.86, green: 0.20, blue: 0.46),
            darkAccent: Color(red: 0.95, green: 0.42, blue: 0.62)),
        ChatThemeColor(
            name: "橙",
            lightBubble: Color(red: 0.95, green: 0.55, blue: 0.16),
            darkBubble: Color(red: 0.90, green: 0.48, blue: 0.12),
            lightAccent: Color(red: 0.90, green: 0.48, blue: 0.12),
            darkAccent: Color(red: 0.98, green: 0.62, blue: 0.28)),
    ]

    /// Avatar scale from 虚拟形象外观 大小.
    var avatarScale: CGFloat {
        switch avatarSizeLabel {
        case "小": return 0.85
        case "大": return 1.2
        default: return 1.0
        }
    }

    /// Disc color behind her portrait （虚拟形象外观
    /// 背景颜色）: visible as a rim around the
    /// circular crop. 系统 follows the mode.
    var avatarBackgroundColor: Color {
        switch avatarBackgroundLabel {
        case "白色": return .white
        case "黑色": return .black
        case "栀子绿": return accent
        default: return surface
        }
    }
}
