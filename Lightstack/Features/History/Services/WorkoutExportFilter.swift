import Foundation

/// One exercise of a workout as it will be exported (only exercises with logged sets).
struct ExportExercise {
    let exercise: Exercise
    /// Sorted by set number.
    let sets: [WorkoutSet]
    /// "A", "B"... per workout; nil when the exercise is not part of a superset.
    var supersetLabel: String? = nil
}

/// A value snapshot of one logged workout.
struct ExportWorkout {
    let workout: Workout
    /// In exercise order.
    var exercises: [ExportExercise]

    var setCount: Int { exercises.reduce(0) { $0 + $1.sets.count } }
}

enum ExportTimeRange: String, CaseIterable {
    case last30Days, last3Months, last6Months, thisYear, allTime, custom

    var label: String {
        switch self {
        case .last30Days: return "Last 30 days"
        case .last3Months: return "3 months"
        case .last6Months: return "6 months"
        case .thisYear: return "This year"
        case .allTime: return "All time"
        case .custom: return "Custom"
        }
    }
}

enum ExportScope: String, CaseIterable {
    case all, exercises, routineDays

    var label: String {
        switch self {
        case .all: return "All workouts"
        case .exercises: return "Specific exercises"
        case .routineDays: return "Specific routine days"
        }
    }
}

enum ExportFormat: String, CaseIterable {
    case csv, pdf

    var label: String { self == .csv ? "Spreadsheet (CSV)" : "PDF" }
}

/// Everything the user chose in the export sheet.
struct ExportSelection {
    var range: ExportTimeRange = .allTime
    var customFrom: Date = Date()
    var customTo: Date = Date()
    var scope: ExportScope = .all
    /// `WorkoutExportFilter.nameKey` values.
    var exerciseKeys: Set<String> = []
    var routineKeys: Set<String> = []
    var format: ExportFormat = .csv
}

struct ExportExerciseOption: Identifiable, Equatable {
    let key: String
    let name: String
    var id: String { key }
}

/// Pure filtering of an exported history.
enum WorkoutExportFilter {

    /// Calendar days are Gregorian in the device's time zone.
    static var defaultCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Same comparison History uses for workout types: trimmed, case-insensitive.
    static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Half-open interval `[start, end)`; nil means unbounded.
    static func bounds(for selection: ExportSelection, now: Date, calendar: Calendar) -> (start: Date?, end: Date?) {
        func dayAfter(_ date: Date) -> Date? {
            calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
        }
        let today = calendar.startOfDay(for: now)
        let start: Date?
        switch selection.range {
        case .allTime:
            return (nil, nil)
        case .custom:
            return (calendar.startOfDay(for: selection.customFrom), dayAfter(selection.customTo))
        case .last30Days:
            start = calendar.date(byAdding: .day, value: -29, to: today)
        case .last3Months:
            start = calendar.date(byAdding: .month, value: -3, to: today)
        case .last6Months:
            start = calendar.date(byAdding: .month, value: -6, to: today)
        case .thisYear:
            start = calendar.date(from: calendar.dateComponents([.year], from: today))
        }
        return (start, dayAfter(now))
    }

    /// The workouts and sets to export, oldest first.
    static func apply(_ selection: ExportSelection, to history: [ExportWorkout],
                      now: Date = Date(), calendar: Calendar = defaultCalendar) -> [ExportWorkout] {
        let (start, end) = bounds(for: selection, now: now, calendar: calendar)
        let matching: [ExportWorkout] = history.compactMap { item in
            let date = item.workout.date
            if let start, date < start { return nil }
            if let end, date >= end { return nil }

            var result = item
            result.exercises = item.exercises.filter { !$0.sets.isEmpty }
            switch selection.scope {
            case .all:
                break
            case .exercises:
                result.exercises = result.exercises.filter { selection.exerciseKeys.contains(nameKey($0.exercise.name)) }
            case .routineDays:
                guard selection.routineKeys.contains(nameKey(item.workout.workoutType)) else { return nil }
            }
            return result.exercises.isEmpty ? nil : result
        }
        return matching.sorted {
            ($0.workout.date, $0.workout.createdAt) < ($1.workout.date, $1.workout.createdAt)
        }
    }

    /// One entry per exercise name (ignoring case and surrounding spaces), shown as the most common spelling.
    static func exerciseOptions(in history: [ExportWorkout]) -> [ExportExerciseOption] {
        var spellings: [String: [String: Int]] = [:]
        for exercise in history.flatMap(\.exercises) where !exercise.sets.isEmpty {
            let trimmed = exercise.exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            spellings[trimmed.lowercased(), default: [:]][trimmed, default: 0] += 1
        }
        return spellings.compactMap { key, counts in
            counts.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }
                .map { ExportExerciseOption(key: key, name: $0.key) }
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func routineOptions(in history: [ExportWorkout]) -> [String] {
        HistoryViewModel.availableTypes(in: history.map(\.workout))
    }

    /// "42 workouts · 610 sets"
    static func summary(_ workouts: [ExportWorkout]) -> String {
        let sets = workouts.reduce(0) { $0 + $1.setCount }
        return "\(workouts.count) workout\(workouts.count == 1 ? "" : "s") · \(sets) set\(sets == 1 ? "" : "s")"
    }
}
