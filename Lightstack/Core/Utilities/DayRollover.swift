import SwiftUI
import UIKit

/// Remembers the calendar day a screen last saw, so one that stays in memory can follow midnight.
struct DayRollover: Equatable {
    /// Start of the day last seen.
    private(set) var today: Date

    init(now: Date = Date()) { today = now.startOfDay }

    /// Moves to `now`'s day. Returns the day seen before when it differs, nil on the same day.
    mutating func advance(to now: Date = Date()) -> Date? {
        let day = now.startOfDay
        guard day != today else { return nil }
        defer { today = day }
        return today
    }

    /// Where a screen showing `selected` should be after the day changed from `old` to `new`.
    static func follow(_ selected: Date, from old: Date, to new: Date) -> Date {
        selected == old ? new : selected
    }
}

extension View {
    /// Calls `action` (on the main thread) when the app becomes active or the calendar day changes while
    /// it is open. The action decides whether the day is really a new one.
    func onDayMayHaveChanged(perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in action() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)) { _ in action() }
    }
}
