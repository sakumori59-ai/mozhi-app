import UIKit
import SwiftUI

/// Appearance (0.4.2): follows the system light/dark
/// setting by default, Muse-app style; the old
/// time-of-day mode (light 06:30–18:30, PC convention)
/// stays as an option in Settings. Re-evaluated on a
/// short timer so a system flip lands within seconds.
final class DayNightTheme: ObservableObject {
    @Published private(set) var isDay: Bool
    @Published var followSystem: Bool {
        didSet {
            UserDefaults.standard.set(followSystem,
                                      forKey: "theme.followSystem")
            refresh()
        }
    }

    private var timer: Timer?

    init(now: Date = Date()) {
        let follow = UserDefaults.standard
            .object(forKey: "theme.followSystem") as? Bool ?? true
        self.followSystem = follow
        self.isDay = follow ? !DayNightTheme.systemIsDark
                            : DayNightTheme.isDaytime(now)
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    static var systemIsDark: Bool {
        UITraitCollection.current.userInterfaceStyle == .dark
    }

    func refresh() {
        let day = followSystem ? !Self.systemIsDark
                               : Self.isDaytime(Date())
        if day != isDay { isDay = day }
    }

    deinit { timer?.invalidate() }

    static func isDaytime(_ date: Date, calendar: Calendar = .current) -> Bool {
        let minutes = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        return minutes >= 6 * 60 + 30 && minutes < 18 * 60 + 30
    }

    /// nil in follow-system mode: SwiftUI then uses
    /// the system scheme, and `isDay` tracks it for
    /// the custom palette.
    var colorScheme: ColorScheme? {
        followSystem ? nil : (isDay ? .light : .dark)
    }

    var background: Color {
        isDay ? Color(red: 0.98, green: 0.97, blue: 0.95)
              : Color(red: 0.07, green: 0.07, blue: 0.09)
    }

    var primaryText: Color {
        isDay ? Color(red: 0.13, green: 0.12, blue: 0.11)
              : Color(red: 0.92, green: 0.91, blue: 0.89)
    }

    var secondaryText: Color {
        isDay ? Color(red: 0.45, green: 0.43, blue: 0.40)
              : Color(red: 0.62, green: 0.60, blue: 0.57)
    }

    /// His right-side bubble.
    var bubble: Color {
        isDay ? Color(red: 0.85, green: 0.90, blue: 0.82)
              : Color(red: 0.20, green: 0.26, blue: 0.21)
    }

    /// Capsule input + toolbar surfaces.
    var surface: Color {
        isDay ? Color.white
              : Color(red: 0.13, green: 0.13, blue: 0.15)
    }

    var border: Color {
        isDay ? Color(red: 0.88, green: 0.86, blue: 0.83)
              : Color(red: 0.25, green: 0.25, blue: 0.27)
    }

    var accent: Color {
        // Gardenia-leaf green, muted in both modes.
        isDay ? Color(red: 0.30, green: 0.45, blue: 0.32)
              : Color(red: 0.55, green: 0.72, blue: 0.57)
    }
}
