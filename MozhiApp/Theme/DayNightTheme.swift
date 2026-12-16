import SwiftUI

/// Day/night by local time, same convention as the PC app:
/// light 06:30–18:30, dark otherwise. Re-evaluated every minute.
final class DayNightTheme: ObservableObject {
    @Published private(set) var isDay: Bool

    private var timer: Timer?

    init(now: Date = Date()) {
        self.isDay = DayNightTheme.isDaytime(now)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let day = DayNightTheme.isDaytime(Date())
            if day != self.isDay { self.isDay = day }
        }
    }

    deinit { timer?.invalidate() }

    static func isDaytime(_ date: Date, calendar: Calendar = .current) -> Bool {
        let minutes = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        return minutes >= 6 * 60 + 30 && minutes < 18 * 60 + 30
    }

    var colorScheme: ColorScheme { isDay ? .light : .dark }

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
