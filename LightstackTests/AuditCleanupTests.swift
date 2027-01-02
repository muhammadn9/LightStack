import XCTest
@testable import Lightstack

final class AuditCleanupTests: XCTestCase {

    private let userId = UUID()

    // MARK: - Day sheet

    func testDaySheetListsOnlyWorkoutsWithALoggedSet() {
        let storage = LocalStorageService(inMemory: true)
        let logged = makeTestWorkout("Push", userId: userId)
        let planned = makeTestWorkout("Pull", userId: userId)
        for workout in [logged, planned] {
            storage.saveWorkout(workout)
            let exercise = Exercise.create(workoutId: workout.id, name: "Press", muscleGroup: "Chest", orderIndex: 0,
                                           targetSets: 1, targetReps: "5", targetRir: nil, restSeconds: 90, coachNote: nil)
            storage.saveExercises([exercise], workoutId: workout.id)
            if workout.id == logged.id {
                storage.saveSet(WorkoutSet.create(exerciseId: exercise.id, setNumber: 1, weightLbs: 100, reps: 5, rir: nil),
                                exerciseId: exercise.id)
            }
        }
        XCTAssertEqual(storage.fetchLoggedWorkouts(userId: userId, date: Date()).compactMap(\.id), [logged.id])
        XCTAssertNotNil(storage.fetchWorkout(id: planned.id), "nothing is deleted")
    }

    // MARK: - Cleanup after restore

    @MainActor
    func testCleanupDoesNotRunAfterAFailedRestore() async {
        var cleaned = 0
        let failure = await DataHygieneService.restoreThenCleanUp(
            restore: { throw URLError(.notConnectedToInternet) }, cleanUp: { cleaned += 1 })
        XCTAssertEqual(cleaned, 0)
        XCTAssertNotNil(failure)
    }

    @MainActor
    func testCleanupRunsAfterASuccessfulRestore() async {
        var cleaned = 0
        let failure = await DataHygieneService.restoreThenCleanUp(restore: {}, cleanUp: { cleaned += 1 })
        XCTAssertEqual(cleaned, 1)
        XCTAssertNil(failure)
    }

    // MARK: - Lock screen unit

    /// Workout weights are pounds whatever the body-weight unit setting says.
    @MainActor
    func testLockScreenWeightIsLabelledPounds() {
        let previous = UserDefaults.standard.string(forKey: BodyWeightUnit.preferenceKey)
        defer { UserDefaults.standard.set(previous, forKey: BodyWeightUnit.preferenceKey) }
        UserDefaults.standard.set("kg", forKey: BodyWeightUnit.preferenceKey)
        XCTAssertEqual(LiveActivityController.weightUnitLabel, "lb")
    }

    // MARK: - Huge numbers

    func testHugeAmountsFormatWithoutCrashing() {
        XCTAssertEqual(NutritionFormat.amount(1e30), "1000000000000000019884624838656")
        XCTAssertEqual(ServingUnitConverter.format(1e30), "1000000000000000019884624838656")
        XCTAssertEqual(NutritionFormat.amount(2), "2")
        XCTAssertEqual(ServingUnitConverter.format(0.25), "0.25")
    }

    func testAmountsThatRoundToZeroHaveNoMinusSign() {
        for value in [-0.04, -1e-14, -0.0, -0.004] {
            XCTAssertEqual(ServingUnitConverter.format(value), value == -0.04 ? "-0.04" : "0", "\(value)")
        }
        for value in [-0.04, -1e-14, -0.0] {
            XCTAssertEqual(NutritionFormat.amount(value), "0", "\(value)")
        }
        XCTAssertEqual(NutritionFormat.amount(-12), "-12")
        XCTAssertEqual(ServingUnitConverter.format(-12), "-12")
    }
}
