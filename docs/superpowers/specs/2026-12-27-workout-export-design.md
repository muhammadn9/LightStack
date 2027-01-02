# Export workout history

## Entry points
- History tab: export button (`exportWorkoutsButton`) beside Import; hidden when History is empty.
- Settings, Backup section: "Export workout history" (`settings.exportWorkouts`).

Both open the `WorkoutExportView` sheet.

## Options
- Time range: last 30 days, 3 months, 6 months, this year, all time (default), custom (both days inclusive, local calendar; from cannot be after to).
- Include: all workouts, specific exercises (only their sets), or specific routine days (whole workouts). Names match trimmed and case-insensitively; no fuzzy merging. Options come from the full history and selections persist while the sheet is open.
- Format: CSV or PDF.

A live summary ("42 workouts · 610 sets") is shown; Export is disabled with a reason when nothing matches.

## Data
Full logged history for the current user (no 200-workout cap). Workouts and exercises without logged sets are skipped. In-progress workouts appear once they have a set, as in History. The history is snapshotted to value types on a background context; the file is built off the main thread.

## CSV
One row per set: oldest workout first, then exercise order, then set number. UTF-8 with BOM, CRLF, RFC 4180 quoting, "." decimals. Unknown RIR is blank. Columns:
Date, Routine Day, Exercise, Muscle Group, Set, Weight (lbs|kg), Per Arm, Reps, RIR, PR, Superset, Duration, Distance (mi), Incline (%), Set Note, Workout Duration (min), Workout Note.

## PDF
US Letter, black on white, selectable text, page numbers. Header with range, contents and totals. Grouped by workout; grouped by exercise then date for the exercise scope. Headings are never left at the bottom of a page.

## File
`LightStack-workouts-<from>-to-<to>.<csv|pdf>` in a temporary folder that is emptied before each export. The dates are the chosen range's; for all time, the first and last exported workouts. Shared with the iOS share sheet.

## Code
`Features/History/Services/`: `WorkoutExportFilter` (models and filtering), `WorkoutExportCSVBuilder`, `WorkoutExportPDFRenderer`, `WorkoutExportService` (snapshot and file). `Features/History/Views/WorkoutExportView`.
