import Foundation
import CoreData

/// Snapshots the user's full logged history and writes export files.
struct WorkoutExportService {

    let localStorage: LocalStorageService
    let userId: UUID

    static var defaultDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("WorkoutExports", isDirectory: true)
    }

    // MARK: - Snapshot

    /// Every logged workout of the user (no cap), as value types. Runs on a background context's queue.
    /// Workouts and exercises without logged sets are left out, like History does.
    func loadHistory() async throws -> [ExportWorkout] {
        let context = localStorage.container.newBackgroundContext()
        let userId = userId
        return try await context.perform {
            let request: NSFetchRequest<CDWorkout> = CDWorkout.fetchRequest()
            request.predicate = NSPredicate(format: "userId == %@", userId as CVarArg)
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
            request.relationshipKeyPathsForPrefetching = ["exercises", "exercises.sets"]
            request.returnsObjectsAsFaults = false
            return try context.fetch(request).compactMap(Self.snapshot)
        }
    }

    private static func snapshot(_ entity: CDWorkout) -> ExportWorkout? {
        let pairs: [(exercise: Exercise, sets: [WorkoutSet])] = (entity.exercises as? Set<CDExercise> ?? [])
            .map { cdExercise in
                let sets = (cdExercise.sets as? Set<CDWorkoutSet> ?? [])
                    .map { WorkoutSet(from: $0) }
                    .sorted { ($0.setNumber, $0.recordedAt) < ($1.setNumber, $1.recordedAt) }
                return (Exercise(from: cdExercise), sets)
            }
            .sorted { ($0.exercise.orderIndex, $0.exercise.name) < ($1.exercise.orderIndex, $1.exercise.name) }

        let labels = supersetLabels(pairs.map(\.exercise))
        let exercises = pairs.filter { !$0.sets.isEmpty }.map {
            ExportExercise(exercise: $0.exercise, sets: $0.sets, supersetLabel: labels[$0.exercise.id])
        }
        guard !exercises.isEmpty else { return nil }
        return ExportWorkout(workout: Workout(from: entity), exercises: exercises)
    }

    /// "A", "B"... for each superset of one workout, in exercise order.
    static func supersetLabels(_ exercises: [Exercise]) -> [UUID: String] {
        var labels: [UUID: String] = [:]
        let supersets = SupersetGroup.pages(from: exercises).filter(\.isSuperset)
        for (index, page) in supersets.enumerated() {
            guard let scalar = UnicodeScalar(65 + index % 26) else { continue }
            page.exerciseIds.forEach { labels[$0] = String(Character(scalar)) }
        }
        return labels
    }

    // MARK: - File

    /// First and last day of the export: the chosen range, or the data's span for all time.
    static func days(of workouts: [ExportWorkout], selection: ExportSelection,
                     now: Date, calendar: Calendar) -> (from: Date, to: Date) {
        let bounds = WorkoutExportFilter.bounds(for: selection, now: now, calendar: calendar)
        let dates = workouts.map(\.workout.date)
        let from = bounds.start ?? dates.min() ?? now
        let to = bounds.end.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) } ?? dates.max() ?? now
        return (from, to)
    }

    static func fileName(from: Date, to: Date, format: ExportFormat, calendar: Calendar) -> String {
        let day = DateFormatter.exportDay(calendar: calendar)
        return "LightStack-workouts-\(day.string(from: from))-to-\(day.string(from: to)).\(format.rawValue)"
    }

    static func pdfHeader(for workouts: [ExportWorkout], selection: ExportSelection,
                          now: Date, calendar: Calendar) -> ExportPDFHeader {
        let span = days(of: workouts, selection: selection, now: now, calendar: calendar)
        let day = DateFormatter.exportFormatter("MMM d, yyyy", calendar: calendar)
        let included: String
        switch selection.scope {
        case .all:
            included = "All workouts"
        case .exercises:
            let names = WorkoutExportFilter.exerciseOptions(in: workouts).map(\.name)
            included = "Exercises: " + names.joined(separator: ", ")
        case .routineDays:
            included = "Routine days: " + WorkoutExportFilter.routineOptions(in: workouts).joined(separator: ", ")
        }
        return ExportPDFHeader(
            dateRange: "\(selection.range.label): \(day.string(from: span.from)) – \(day.string(from: span.to))",
            included: included,
            totals: WorkoutExportFilter.summary(workouts))
    }

    /// Writes `workouts` (already filtered by `selection`) into `directory`, removing earlier exports first.
    /// Safe to call off the main thread.
    static func writeFile(_ workouts: [ExportWorkout], selection: ExportSelection, unit: BodyWeightUnit,
                          now: Date = Date(), calendar: Calendar = WorkoutExportFilter.defaultCalendar,
                          directory: URL = defaultDirectory) throws -> URL {
        let span = days(of: workouts, selection: selection, now: now, calendar: calendar)
        let data: Data
        switch selection.format {
        case .csv:
            data = WorkoutExportCSVBuilder.data(workouts, unit: unit, calendar: calendar)
        case .pdf:
            data = WorkoutExportPDFRenderer.render(
                workouts,
                header: pdfHeader(for: workouts, selection: selection, now: now, calendar: calendar),
                groupByExercise: selection.scope == .exercises,
                unit: unit, calendar: calendar)
        }
        let files = FileManager.default
        if files.fileExists(atPath: directory.path) {
            try files.removeItem(at: directory)
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(
            fileName(from: span.from, to: span.to, format: selection.format, calendar: calendar))
        try data.write(to: url, options: .atomic)
        return url
    }
}
