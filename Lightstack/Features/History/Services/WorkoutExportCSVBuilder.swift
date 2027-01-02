import Foundation

/// Builds the spreadsheet export: one row per set, RFC 4180, "." decimals in every locale.
enum WorkoutExportCSVBuilder {

    static func header(unit: BodyWeightUnit) -> [String] {
        ["Date", "Routine Day", "Exercise", "Muscle Group", "Set", "Weight (\(unitLabel(unit)))", "Per Arm",
         "Reps", "RIR", "PR", "Superset", "Duration", "Distance (mi)", "Incline (%)", "Set Note",
         "Workout Duration (min)", "Workout Note"]
    }

    static func unitLabel(_ unit: BodyWeightUnit) -> String {
        unit == .kg ? "kg" : "lbs"
    }

    /// Stored pounds as a number in the user's unit: kg to one decimal, lbs as logged (two decimals at most).
    static func weightText(_ lbs: Double, unit: BodyWeightUnit) -> String {
        unit == .kg ? LiftFormat.number(lbs, unit: unit) : decimalText(lbs)
    }

    /// Up to two decimals, no trailing zeros, always "." (`String(format:)` without a locale).
    static func decimalText(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// UTF-8 with a BOM so Excel reads accented characters correctly.
    static func data(_ workouts: [ExportWorkout], unit: BodyWeightUnit, calendar: Calendar) -> Data {
        Data(("\u{FEFF}" + csv(workouts, unit: unit, calendar: calendar)).utf8)
    }

    /// `workouts` must already be in export order (see `WorkoutExportFilter.apply`).
    static func csv(_ workouts: [ExportWorkout], unit: BodyWeightUnit, calendar: Calendar) -> String {
        let day = DateFormatter.exportDay(calendar: calendar)
        var rows = [row(header(unit: unit))]
        for item in workouts {
            let date = day.string(from: item.workout.date)
            for entry in item.exercises {
                let exercise = entry.exercise
                let cardio = exercise.trackingType == .cardio
                for set in entry.sets {
                    rows.append(row([
                        date,
                        item.workout.workoutType.trimmingCharacters(in: .whitespacesAndNewlines),
                        exercise.name,
                        exercise.muscleGroup,
                        String(set.setNumber),
                        cardio ? "" : weightText(set.weightLbs, unit: unit),
                        exercise.isPerArm ? "Yes" : "No",
                        cardio ? "" : String(set.reps),
                        cardio ? "" : (set.rir.map(String.init) ?? ""),
                        set.isPR ? "Yes" : "No",
                        entry.supersetLabel ?? "",
                        cardio ? (set.durationSeconds.map { CardioFormatting.formatDuration($0) } ?? "") : "",
                        cardio ? (set.distanceMiles.map(decimalText) ?? "") : "",
                        cardio ? (set.inclineLevel.map(decimalText) ?? "") : "",
                        set.userFeedback ?? "",
                        item.workout.durationMinutes.map(String.init) ?? "",
                        item.workout.userNote ?? ""
                    ]))
                }
            }
        }
        return rows.map { $0 + "\r\n" }.joined()
    }

    static func escape(_ field: String) -> String {
        // Scalars, not Characters: "\r\n" is a single Character in Swift.
        let needsQuotes = field.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" }
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func row(_ fields: [String]) -> String {
        fields.map(escape).joined(separator: ",")
    }
}

extension DateFormatter {
    /// yyyy-MM-dd, POSIX locale, in the calendar's time zone.
    static func exportDay(calendar: Calendar) -> DateFormatter {
        exportFormatter("yyyy-MM-dd", calendar: calendar)
    }

    static func exportFormatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        formatter.calendar = gregorian
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
