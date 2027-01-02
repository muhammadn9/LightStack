import XCTest
import PDFKit
@testable import Lightstack

/// Workout history export: filtering, CSV, PDF, file writing and the full-history snapshot.
final class WorkoutExportTests: XCTestCase {

    private let userId = UUID()

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        return calendar
    }()

    // MARK: - Builders

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private var now: Date { date(2026, 12, 27, 15) }

    private func makeWorkout(_ type: String = "Push", on day: Date, minutes: Int? = nil,
                             note: String? = nil, user: UUID? = nil) -> Workout {
        Workout(id: UUID(), userId: user ?? userId, localId: nil, date: day, workoutType: type,
                durationMinutes: minutes, energyLevel: nil, timeAvailableMinutes: nil, userNote: note,
                setupNote: nil, aiProgressionNote: nil, plannedSessionId: nil, syncStatus: .synced, createdAt: day)
    }

    private func makeExercise(_ name: String, muscle: String = "Chest", order: Int = 0, perArm: Bool = false,
                              superset: UUID? = nil, workoutId: UUID = UUID()) -> Exercise {
        Exercise(id: UUID(), workoutId: workoutId, localId: nil, name: name, muscleGroup: muscle, orderIndex: order,
                 targetSets: nil, targetReps: nil, targetRir: nil, restSeconds: nil, coachNote: nil,
                 syncStatus: .synced, supersetGroupId: superset, isPerArm: perArm)
    }

    private func makeSet(_ number: Int = 1, lbs: Double = 185, reps: Int = 8, rir: Int? = 2, note: String? = nil,
                         pr: Bool = false, seconds: Int? = nil, miles: Double? = nil, incline: Double? = nil,
                         exerciseId: UUID = UUID()) -> WorkoutSet {
        WorkoutSet(id: UUID(), exerciseId: exerciseId, localId: nil, setNumber: number, weightLbs: lbs, reps: reps,
                   rir: rir, userFeedback: note, isPR: pr, syncStatus: .synced, recordedAt: Date(),
                   durationSeconds: seconds, distanceMiles: miles, inclineLevel: incline)
    }

    private func item(_ type: String = "Push", on day: Date, exercises: [String] = ["Bench Press"]) -> ExportWorkout {
        ExportWorkout(workout: makeWorkout(type, on: day), exercises: exercises.enumerated().map {
            ExportExercise(exercise: makeExercise($0.element, order: $0.offset), sets: [makeSet()])
        })
    }

    private func dates(_ range: ExportTimeRange, _ history: [ExportWorkout]) -> [Date] {
        var selection = ExportSelection()
        selection.range = range
        return WorkoutExportFilter.apply(selection, to: history, now: now, calendar: calendar).map(\.workout.date)
    }

    // MARK: - Ranges

    func testLast30DaysIncludesTodayAndThe29DaysBefore() {
        let history = [item(on: date(2026, 11, 27, 23, 59)), item(on: date(2026, 11, 28, 0, 0)),
                       item(on: date(2026, 12, 27, 23, 59)), item(on: date(2026, 12, 28, 0, 0))]
        XCTAssertEqual(dates(.last30Days, history), [date(2026, 11, 28, 0, 0), date(2026, 12, 27, 23, 59)])
    }

    func testThreeAndSixMonthBoundaries() {
        let history = [item(on: date(2026, 6, 26, 23, 59)), item(on: date(2026, 6, 27, 0, 0)),
                       item(on: date(2026, 9, 26, 23, 59)), item(on: date(2026, 9, 27, 0, 0))]
        XCTAssertEqual(dates(.last3Months, history), [date(2026, 9, 27, 0, 0)])
        XCTAssertEqual(dates(.last6Months, history),
                       [date(2026, 6, 27, 0, 0), date(2026, 9, 26, 23, 59), date(2026, 9, 27, 0, 0)])
    }

    func testThisYearAndAllTime() {
        let history = [item(on: date(2025, 12, 31, 23, 59)), item(on: date(2026, 1, 1, 0, 0))]
        XCTAssertEqual(dates(.thisYear, history), [date(2026, 1, 1, 0, 0)])
        XCTAssertEqual(dates(.allTime, history).count, 2)
    }

    func testCustomRangeIncludesBothDaysWhateverTheTimeOfDay() {
        let history = [item(on: date(2026, 3, 9, 23, 59)), item(on: date(2026, 3, 10, 0, 0)),
                       item(on: date(2026, 3, 12, 23, 59)), item(on: date(2026, 3, 13, 0, 0))]
        var selection = ExportSelection()
        selection.range = .custom
        selection.customFrom = date(2026, 3, 10, 18)
        selection.customTo = date(2026, 3, 12, 1)
        let result = WorkoutExportFilter.apply(selection, to: history, now: now, calendar: calendar)
        XCTAssertEqual(result.map(\.workout.date), [date(2026, 3, 10, 0, 0), date(2026, 3, 12, 23, 59)])
    }

    // MARK: - Scope

    func testExerciseScopeExportsOnlyTheChosenExercises() {
        let history = [item(on: date(2026, 12, 1), exercises: ["Bench Press", "Squat"]),
                       item(on: date(2026, 12, 2), exercises: ["  bench PRESS "]),
                       item(on: date(2026, 12, 3), exercises: ["Incline Bench Press"])]
        var selection = ExportSelection()
        selection.scope = .exercises
        selection.exerciseKeys = ["bench press"]
        let result = WorkoutExportFilter.apply(selection, to: history, now: now, calendar: calendar)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.flatMap(\.exercises).map { WorkoutExportFilter.nameKey($0.exercise.name) },
                       ["bench press", "bench press"])
    }

    func testExerciseOptionsMergeCaseAndSpacesOnly() {
        let history = [item(on: date(2026, 12, 1), exercises: ["Bench Press", "Bench Presses"]),
                       item(on: date(2026, 12, 2), exercises: ["bench press "]),
                       item(on: date(2026, 12, 3), exercises: ["Bench Press"])]
        XCTAssertEqual(WorkoutExportFilter.exerciseOptions(in: history).map(\.name), ["Bench Press", "Bench Presses"])
    }

    func testRoutineScopeExportsWholeWorkoutsIgnoringCaseAndSpaces() {
        let history = [item("Push", on: date(2026, 12, 1), exercises: ["Bench Press", "Dip"]),
                       item(" push ", on: date(2026, 12, 2)), item("Push Day", on: date(2026, 12, 3)),
                       item("Pull", on: date(2026, 12, 4))]
        var selection = ExportSelection()
        selection.scope = .routineDays
        selection.routineKeys = ["push"]
        let result = WorkoutExportFilter.apply(selection, to: history, now: now, calendar: calendar)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first?.exercises.count, 2)
        XCTAssertEqual(WorkoutExportFilter.routineOptions(in: history), ["Pull", "Push", "Push Day"])
    }

    func testWorkoutsAndExercisesWithoutSetsAreSkipped() {
        let empty = ExportWorkout(workout: makeWorkout(on: date(2026, 12, 1)), exercises: [
            ExportExercise(exercise: makeExercise("Bench Press"), sets: [])
        ])
        XCTAssertTrue(WorkoutExportFilter.apply(ExportSelection(), to: [empty], now: now, calendar: calendar).isEmpty)
        XCTAssertTrue(WorkoutExportFilter.exerciseOptions(in: [empty]).isEmpty)
    }

    func testSummaryPlurals() {
        XCTAssertEqual(WorkoutExportFilter.summary([item(on: now)]), "1 workout · 1 set")
        XCTAssertEqual(WorkoutExportFilter.summary([]), "0 workouts · 0 sets")
    }

    // MARK: - Snapshot
    // Saving uses the main-queue context, so async tests that save must run on the main actor.

    private func save(_ workout: Workout, _ exercises: [(Exercise, [WorkoutSet])], to storage: LocalStorageService) {
        storage.saveWorkout(workout)
        storage.saveExercises(exercises.map(\.0), workoutId: workout.id)
        for (exercise, sets) in exercises {
            sets.forEach { storage.saveSet($0, exerciseId: exercise.id) }
        }
    }

    @MainActor
    func testSnapshotHasEveryWorkoutPast200AndOnlyThisUsersLoggedOnes() async throws {
        let storage = LocalStorageService(inMemory: true)
        storage.performBatch {
            for i in 0..<230 {
                let day = calendar.date(byAdding: .day, value: -i, to: now) ?? now
                let exercise = makeExercise("Bench Press")
                save(makeWorkout(on: day), [(exercise, [makeSet()])], to: storage)
            }
            save(makeWorkout(on: now, user: UUID()), [(makeExercise("Other User Lift"), [makeSet()])], to: storage)
            save(makeWorkout("Planned", on: now), [(makeExercise("Never Done"), [])], to: storage)
            save(makeWorkout("Blank", on: now), [], to: storage)
        }
        let history = try await WorkoutExportService(localStorage: storage, userId: userId).loadHistory()
        XCTAssertEqual(history.count, 230)
        XCTAssertFalse(history.flatMap(\.exercises).contains { $0.exercise.name != "Bench Press" })
        XCTAssertEqual(history.map(\.workout.date), history.map(\.workout.date).sorted())
    }

    @MainActor
    func testSnapshotOrdersExercisesAndSetsAndLettersSupersets() async throws {
        let storage = LocalStorageService(inMemory: true)
        let first = UUID()
        let second = UUID()
        let exercises = [
            (makeExercise("A2", order: 1, superset: first), [makeSet(2), makeSet(1)]),
            (makeExercise("A1", order: 0, superset: first), [makeSet(1)]),
            (makeExercise("Solo", order: 2), [makeSet(1)]),
            (makeExercise("Empty", order: 3), []),
            (makeExercise("B1", order: 4, superset: second), [makeSet(1)]),
            (makeExercise("B2", order: 5, superset: second), [makeSet(1)])
        ]
        save(makeWorkout(on: now), exercises, to: storage)
        let history = try await WorkoutExportService(localStorage: storage, userId: userId).loadHistory()
        let entries = try XCTUnwrap(history.first).exercises
        XCTAssertEqual(entries.map(\.exercise.name), ["A1", "A2", "Solo", "B1", "B2"])
        XCTAssertEqual(entries.map { $0.supersetLabel ?? "" }, ["A", "A", "", "B", "B"])
        XCTAssertEqual(entries[1].sets.map(\.setNumber), [1, 2])
    }

    // MARK: - CSV

    private func csvRows(_ workouts: [ExportWorkout], unit: BodyWeightUnit = .lb) -> [String] {
        WorkoutExportCSVBuilder.csv(workouts, unit: unit, calendar: calendar)
            .components(separatedBy: "\r\n").filter { !$0.isEmpty }
    }

    func testCSVHeaderRowAndUnitColumn() {
        XCTAssertEqual(csvRows([])[0], "Date,Routine Day,Exercise,Muscle Group,Set,Weight (lbs),Per Arm,Reps,RIR,PR,"
            + "Superset,Duration,Distance (mi),Incline (%),Set Note,Workout Duration (min),Workout Note")
        XCTAssertTrue(csvRows([], unit: .kg)[0].contains("Weight (kg)"))
    }

    func testCSVStrengthCardioNilRIRKilogramsAndSuperset() {
        let workout = ExportWorkout(
            workout: makeWorkout("Push", on: date(2026, 12, 27), minutes: 45, note: "Good day"),
            exercises: [
                ExportExercise(exercise: makeExercise("Curl", muscle: "Biceps", perArm: true),
                               sets: [makeSet(1, lbs: 135, reps: 8, rir: nil, pr: true)], supersetLabel: "A"),
                ExportExercise(exercise: makeExercise("Treadmill", muscle: "Cardio", order: 1),
                               sets: [makeSet(1, lbs: 0, reps: 0, rir: nil, seconds: 1710, miles: 2.4, incline: 3)])
            ])
        let rows = csvRows([workout])
        XCTAssertEqual(rows[1], "2026-12-27,Push,Curl,Biceps,1,135,Yes,8,,Yes,A,,,,,45,Good day")
        XCTAssertEqual(rows[2], "2026-12-27,Push,Treadmill,Cardio,1,,No,,,No,,28:30,2.4,3,,45,Good day")
        XCTAssertTrue(csvRows([workout], unit: .kg)[1].contains(",1,61.2,Yes,"))
    }

    func testCSVQuotingNewlinesAccentsAndBOM() {
        let workout = ExportWorkout(
            workout: makeWorkout("Push, heavy", on: date(2026, 12, 27), note: "line one\r\nline two"),
            exercises: [ExportExercise(exercise: makeExercise("Développé \"wide\""),
                                       sets: [makeSet(note: "felt ok\nmostly")])])
        let text = WorkoutExportCSVBuilder.csv([workout], unit: .lb, calendar: calendar)
        XCTAssertTrue(text.contains("\"Push, heavy\""))
        XCTAssertTrue(text.contains("\"Développé \"\"wide\"\"\""))
        XCTAssertTrue(text.contains("\"felt ok\nmostly\""))
        XCTAssertTrue(text.hasSuffix("\"line one\r\nline two\"\r\n"))
        let data = WorkoutExportCSVBuilder.data([workout], unit: .lb, calendar: calendar)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
    }

    func testCSVOrderIsOldestWorkoutThenExerciseThenSet() {
        let newer = item(on: date(2026, 12, 2), exercises: ["Newer"])
        var older = item(on: date(2026, 12, 1), exercises: ["First", "Second"])
        older.exercises[0] = ExportExercise(exercise: older.exercises[0].exercise, sets: [makeSet(1), makeSet(2)])
        let result = WorkoutExportFilter.apply(ExportSelection(), to: [newer, older], now: now, calendar: calendar)
        let keys = csvRows(result).dropFirst().map { row -> String in
            let fields = row.components(separatedBy: ",")
            return "\(fields[2]) \(fields[4])"
        }
        XCTAssertEqual(keys, ["First 1", "First 2", "Second 1", "Newer 1"])
    }

    /// The formatters take no locale, so a comma-decimal region cannot change them.
    func testDecimalsAlwaysUseAPeriod() {
        XCTAssertEqual(WorkoutExportCSVBuilder.weightText(46.25, unit: .lb), "46.25")
        XCTAssertEqual(WorkoutExportCSVBuilder.weightText(225, unit: .lb), "225")
        XCTAssertEqual(WorkoutExportCSVBuilder.weightText(100, unit: .kg), "45.4")
        XCTAssertEqual(WorkoutExportCSVBuilder.decimalText(2.5), "2.5")
    }

    // MARK: - File

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("export-test-\(UUID().uuidString)")
    }

    func testFileNameAndOldExportsAreRemoved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = [item(on: date(2026, 10, 1)), item(on: date(2026, 12, 20))]
        var selection = ExportSelection()
        let allTime = try WorkoutExportService.writeFile(history, selection: selection, unit: .lb, now: now,
                                                         calendar: calendar, directory: directory)
        XCTAssertEqual(allTime.lastPathComponent, "LightStack-workouts-2026-10-01-to-2026-12-20.csv")

        selection.range = .custom
        selection.customFrom = date(2026, 10, 1)
        selection.customTo = date(2026, 12, 27)
        selection.format = .pdf
        let custom = try WorkoutExportService.writeFile(history, selection: selection, unit: .lb, now: now,
                                                        calendar: calendar, directory: directory)
        XCTAssertEqual(custom.lastPathComponent, "LightStack-workouts-2026-10-01-to-2026-12-27.pdf")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [custom.lastPathComponent])
    }

    func testWriteFailureThrows() throws {
        let blocker = temporaryDirectory()
        try Data().write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        XCTAssertThrowsError(try WorkoutExportService.writeFile(
            [item(on: now)], selection: ExportSelection(), unit: .lb, now: now, calendar: calendar,
            directory: blocker.appendingPathComponent("sub")))
    }

    // MARK: - PDF

    /// A realistic mixed history: supersets, per arm, cardio, PRs, notes.
    private func sampleHistory(count: Int) -> [ExportWorkout] {
        (0..<count).map { i in
            let day = calendar.date(byAdding: .day, value: i - count, to: now) ?? now
            let type = "\(["Push", "Pull", "Legs"][i % 3]) marker-\(i)"
            return ExportWorkout(
                workout: makeWorkout(type, on: day, minutes: 45 + i % 20,
                                     note: i % 4 == 0 ? "Slept well, gym was busy." : nil),
                exercises: [
                    ExportExercise(exercise: makeExercise("Bench Press"),
                                   sets: [makeSet(1, pr: i % 5 == 0), makeSet(2, reps: 7, rir: nil)]),
                    ExportExercise(exercise: makeExercise("Dumbbell Curl", order: 1, perArm: true),
                                   sets: [makeSet(1, lbs: 30, reps: 10, note: "Strict form")], supersetLabel: "A"),
                    ExportExercise(exercise: makeExercise("Pushdown", order: 2),
                                   sets: [makeSet(1, lbs: 50, reps: 12)], supersetLabel: "A"),
                    ExportExercise(exercise: makeExercise("Treadmill", muscle: "Cardio", order: 3),
                                   sets: [makeSet(1, lbs: 0, reps: 0, rir: nil, seconds: 1680, miles: 2.4, incline: 3)])
                ])
        }
    }

    private func pdf(_ workouts: [ExportWorkout], selection: ExportSelection = ExportSelection(),
                     unit: BodyWeightUnit = .lb) throws -> (PDFDocument, Data) {
        let header = WorkoutExportService.pdfHeader(for: workouts, selection: selection, now: now, calendar: calendar)
        let data = WorkoutExportPDFRenderer.render(workouts, header: header,
                                                   groupByExercise: selection.scope == .exercises,
                                                   unit: unit, calendar: calendar)
        return (try XCTUnwrap(PDFDocument(data: data)), data)
    }

    private func text(_ document: PDFDocument) -> String {
        (document.string ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private func attach(_ data: Data, _ name: String) {
        let attachment = XCTAttachment(data: data)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPDFHasExpectedTextOnLetterPagesWithEveryWorkout() throws {
        let history = sampleHistory(count: 30)
        let (document, data) = try pdf(history)
        attach(data, "sample.pdf")
        attach(WorkoutExportCSVBuilder.data(history, unit: .lb, calendar: calendar), "sample.csv")
        XCTAssertGreaterThan(document.pageCount, 3)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 612, height: 792))
        let body = text(document)
        for expected in ["LightStack Training Log", "All workouts", "30 workouts · 150 sets",
                         "185 lbs × 8 · RIR 2 · PR", "per arm", "Superset A", "28:00 · 2.4 mi · 3%",
                         "Strict form", "Page 1 of \(document.pageCount)"] {
            XCTAssertTrue(body.contains(expected), "Missing \(expected)")
        }
        for i in 0..<30 {
            XCTAssertTrue(body.contains("marker-\(i)\n") || body.contains("marker-\(i) "), "Workout \(i) missing")
        }
    }

    func testPDFGroupsByExerciseThenDate() throws {
        var selection = ExportSelection()
        selection.scope = .exercises
        selection.exerciseKeys = ["bench press", "dumbbell curl"]
        let filtered = WorkoutExportFilter.apply(selection, to: sampleHistory(count: 3), now: now, calendar: calendar)
        let (document, data) = try pdf(filtered, selection: selection, unit: .kg)
        attach(data, "sample-by-exercise.pdf")
        let body = text(document)
        XCTAssertTrue(body.contains("Exercises: Bench Press, Dumbbell Curl"))
        XCTAssertTrue(body.contains("83.9 kg × 8"))
        XCTAssertFalse(body.contains("Treadmill"))
        let curlHeading = try XCTUnwrap(body.range(of: "\nDumbbell Curl\n"))
        let lastBench = try XCTUnwrap(body.range(of: "marker-2", options: .literal))
        XCTAssertLessThan(lastBench.lowerBound, curlHeading.lowerBound)
    }

    func testPDFDoesNotTruncateAVeryLongNote() throws {
        let note = (0..<1500).map { "word\($0)" }.joined(separator: " ") + " THE-END"
        let workout = ExportWorkout(
            workout: makeWorkout(on: now, note: note),
            exercises: [ExportExercise(exercise: makeExercise("Bench Press"),
                                       sets: [makeSet(note: "first\n\nsecond paragraph")])])
        let (document, data) = try pdf([workout])
        attach(data, "sample-long-note.pdf")
        XCTAssertGreaterThan(document.pageCount, 1)
        let body = text(document).components(separatedBy: .whitespacesAndNewlines)
        let words = Set(body)
        XCTAssertTrue(words.contains("THE-END"))
        XCTAssertTrue((0..<1500).allSatisfy { words.contains("word\($0)") })
        XCTAssertTrue(words.contains("paragraph"))
    }

    // MARK: - Pagination

    func testHeadingsAreNeverLeftAtTheBottomOfAPage() {
        let body = WorkoutExportPDFRenderer.Block(height: 10)
        let heading = WorkoutExportPDFRenderer.Block(height: 10, keepWithNext: true)
        // Room for four blocks: the two headings after two body lines must move together with their first line.
        let pages = WorkoutExportPDFRenderer.paginate([body, body, heading, heading, body, body], pageHeight: 40)
        XCTAssertEqual(pages, [[0, 1], [2, 3, 4, 5]])
    }

    func testPaginationPlacesEveryBlockOnce() {
        let blocks = (0..<100).map { WorkoutExportPDFRenderer.Block(height: 17, keepWithNext: $0 % 7 == 0) }
        let pages = WorkoutExportPDFRenderer.paginate(blocks, pageHeight: 100)
        XCTAssertEqual(pages.flatMap { $0 }, Array(0..<100))
        XCTAssertTrue(pages.dropLast().allSatisfy { !blocks[$0[$0.count - 1]].keepWithNext })
    }
}
