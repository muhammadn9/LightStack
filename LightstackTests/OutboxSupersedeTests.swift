import XCTest
@testable import Lightstack

/// A delete supersedes earlier pending writes of the same record, so a retried or revived upload
/// can never bring a deleted record back.
@MainActor
final class OutboxSupersedeTests: XCTestCase {

    private var dir: URL!
    private var remote: FakeRemote!
    private var owner: TestBox<UUID?>!
    private var clock: TestBox<Date>!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var storage: LocalStorageService!
    private let userA = UUID()
    private let userB = UUID()

    override func setUp() {
        super.setUp()
        dir = makeTempDirectory()
        remote = FakeRemote()
        owner = TestBox(userA)
        clock = TestBox(Date(timeIntervalSince1970: 1_800_000_000))
        suiteName = "supersede-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        storage = LocalStorageService(inMemory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeManager() -> OfflineQueueManager {
        let ownerBox = owner!
        let clockBox = clock!
        return OfflineQueueManager(
            remote: remote, directory: dir, now: { clockBox.value },
            ownerProvider: { ownerBox.value }, defaults: defaults, autoFlush: false
        )
    }

    private func advance() { clock.value = clock.value.addingTimeInterval(2 * 86_400) }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<1000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Timed out waiting for \(what)")
    }

    private func failEverything() { remote.script = { _, _ in QueueTestError.offline } }
    private func succeed() { remote.script = nil }

    private func workoutTree() -> (Workout, Exercise, WorkoutSet) {
        let w = makeTestWorkout("Push", userId: userA)
        let e = Exercise.create(workoutId: w.id, name: "Bench Press", muscleGroup: "Chest", orderIndex: 0,
                                targetSets: 3, targetReps: "5", targetRir: nil, restSeconds: 90, coachNote: nil)
        let s = WorkoutSet.create(exerciseId: e.id, setNumber: 1, weightLbs: 100, reps: 5, rir: nil)
        return (w, e, s)
    }

    private func repository(_ queue: OfflineQueueManager) -> WorkoutRepository {
        WorkoutRepository(localStorage: storage, offlineQueueManager: queue)
    }

    /// Queue a workout tree and let its first upload fail (offline).
    private func queueTreeOffline(_ repo: WorkoutRepository, _ queue: OfflineQueueManager,
                                  _ w: Workout, _ e: Exercise, _ s: WorkoutSet) async {
        failEverything()
        repo.createWorkout(w)
        repo.saveExercises([e], workoutId: w.id)
        repo.saveSet(s, exerciseId: e.id)
        await queue.waitForSubmissions()
        await queue.flush()
    }

    private func pendingTypes(_ queue: OfflineQueueManager) async -> [QueuedOperationType] {
        await queue.waitForSubmissions()
        return await queue.queuedOperations().map(\.type)
    }

    // MARK: - Sets, exercises, workouts

    func testDeletedSetIsNotRecreatedByARetriedInsert() async {
        let q = makeManager()
        let repo = repository(q)
        let (w, e, s) = workoutTree()
        repo.createWorkout(w)
        repo.saveExercises([e], workoutId: w.id)
        await q.waitForSubmissions()
        await q.flush()

        failEverything()
        repo.saveSet(s, exerciseId: e.id)
        await q.waitForSubmissions()
        await q.flush()                 // insert fails, backs off

        succeed()
        repo.deleteSet(s)
        await q.waitForSubmissions()
        await q.flush()                 // delete runs while the insert is still waiting
        advance()
        await q.flush()

        XCTAssertNil(remote.sets[s.id], "the deleted set came back")
        XCTAssertTrue(remote.tombstones.contains("set:\(s.id.uuidString)"))
        let left = await pendingTypes(q)
        XCTAssertEqual(left, [])
    }

    func testDeletedSetStaysDeletedAfterDeadLetterRevival() async {
        let q = makeManager()
        let repo = repository(q)
        let (w, e, s) = workoutTree()
        repo.createWorkout(w)
        repo.saveExercises([e], workoutId: w.id)
        await q.waitForSubmissions()
        await q.flush()

        remote.script = { type, _ in type == .insertSet ? QueueTestError.postgres("22001") : nil }
        repo.saveSet(s, exerciseId: e.id)
        await q.waitForSubmissions()
        await q.flush()                 // dead-lettered

        succeed()
        repo.deleteSet(s)
        await q.waitForSubmissions()
        await q.flush()
        advance()
        await q.reviveDueFailedOperations()
        await q.retryFailed()
        await q.flush()

        XCTAssertNil(remote.sets[s.id])
        let failedLeft = await q.failedCount
        XCTAssertEqual(failedLeft, 0)
    }

    func testDeletingAWorkoutDropsItsPendingExercisesAndSets() async {
        let q = makeManager()
        let repo = repository(q)
        let (w, e, s) = workoutTree()
        await queueTreeOffline(repo, q, w, e, s)

        repo.deleteWorkout(w)
        let left = await pendingTypes(q)
        XCTAssertFalse(left.contains(.insertWorkout))
        XCTAssertFalse(left.contains(.insertExercises))
        XCTAssertFalse(left.contains(.insertSet))
        XCTAssertTrue(left.contains(.deleteWorkout), "the delete itself stays queued")

        succeed()
        advance()
        await q.flush()
        XCTAssertTrue(remote.workouts.isEmpty && remote.exercises.isEmpty && remote.sets.isEmpty)
    }

    func testDeletingAnExerciseKeepsTheOtherMembersOfTheBatch() async {
        let q = makeManager()
        let repo = repository(q)
        let (w, e, s) = workoutTree()
        let other = Exercise.create(workoutId: w.id, name: "Fly", muscleGroup: "Chest", orderIndex: 1,
                                    targetSets: 3, targetReps: "10", targetRir: nil, restSeconds: 90, coachNote: nil)
        failEverything()
        repo.createWorkout(w)
        repo.saveExercises([e, other], workoutId: w.id)
        repo.saveSet(s, exerciseId: e.id)
        await q.waitForSubmissions()
        await q.flush()

        repo.deleteExercise(e.id)
        await q.waitForSubmissions()
        succeed()
        advance()
        await q.flush()

        XCTAssertNil(remote.exercises[e.id])
        XCTAssertNil(remote.sets[s.id])
        XCTAssertNotNil(remote.exercises[other.id])
        XCTAssertNotNil(remote.workouts[w.id])
    }

    // MARK: - In flight, restart, ordering

    func testInsertThatFailsAfterItsDeleteArrivedIsNotRetried() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        await q.enqueue(.insertSet, payload: s)
        remote.script = { type, _ in type == .insertSet ? QueueTestError.offline : nil }
        remote.armSuspension()
        let flush = Task { await q.flush() }
        await waitUntil("insert in flight") { self.remote.isSuspended }
        await q.enqueue(.deleteSet, payload: s)
        remote.release()
        await flush.value
        succeed()
        advance()
        await q.flush()

        XCTAssertEqual(remote.calls.filter { $0.hasPrefix("insertSet") }.count, 1)
        XCTAssertTrue(remote.calls.contains("deleteSet:"))
        XCTAssertNil(remote.sets[s.id])
    }

    func testInsertThatIsRefusedAfterItsDeleteArrivedIsNotDeadLettered() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        await q.enqueue(.insertSet, payload: s)
        remote.script = { type, _ in type == .insertSet ? QueueTestError.postgres("22001") : nil }
        remote.armSuspension()
        let flush = Task { await q.flush() }
        await waitUntil("insert in flight") { self.remote.isSuspended }
        await q.enqueue(.deleteSet, payload: s)
        remote.release()
        await flush.value

        let failedLeft = await q.failedCount
        XCTAssertEqual(failedLeft, 0)
    }

    func testDeleteArrivingWhileTheInsertSucceedsStillRuns() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        await q.enqueue(.insertSet, payload: s)
        remote.armSuspension()
        let flush = Task { await q.flush() }
        await waitUntil("insert in flight") { self.remote.isSuspended }
        await q.enqueue(.deleteSet, payload: s)
        remote.release()
        await flush.value

        XCTAssertNil(remote.sets[s.id])
        XCTAssertEqual(remote.calls, ["insertSet:", "deleteSet:"])
    }

    func testAnOlderInsertArrivingAfterItsDeleteIsDropped() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        guard let data = try? JSONEncoder().encode(s) else { return XCTFail("encode") }
        let insertSequence = q.sequencer.next()
        let deleteSequence = q.sequencer.next()
        await q.enqueueEncoded(.deleteSet, data: data, recordKey: nil, sequence: deleteSequence, flush: false)
        await q.enqueueEncoded(.insertSet, data: data, recordKey: s.id.uuidString, sequence: insertSequence, flush: false)

        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.deleteSet])
    }

    func testAnUpsertMadeAfterTheDeleteIsKept() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        await q.enqueue(.deleteSet, payload: s)
        await q.enqueue(.insertSet, payload: s)
        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.deleteSet, .insertSet])
    }

    func testAnotherUsersWritesAreLeftAlone() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        await q.enqueue(.insertSet, payload: s)
        owner.value = userB
        await q.enqueue(.deleteSet, payload: s)
        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.insertSet, .deleteSet])
    }

    /// A queue saved by an earlier build (or before the app died) holding both the write and its delete.
    func testRestartPurgesAWriteThatItsQueuedDeleteSupersedes() async throws {
        let (_, _, s) = workoutTree()
        let payload = try JSONEncoder().encode(s)
        let insert = QueuedOperation(type: .insertSet, payload: payload, ownerUserId: userA, sequence: 1,
                                     recordKey: s.id.uuidString)
        let delete = QueuedOperation(type: .deleteSet, payload: payload, ownerUserId: userA, sequence: 2)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode([insert, delete]).write(to: dir.appendingPathComponent("queue.json"))

        let q = makeManager()
        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.deleteSet])
    }

    func testRestartPurgesLegacyEntriesWithoutSequenceByPosition() async throws {
        let (_, _, s) = workoutTree()
        let payload = try JSONEncoder().encode(s)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let insert = QueuedOperation(type: .insertSet, payload: payload, ownerUserId: userA, enqueuedAt: stamp)
        let delete = QueuedOperation(type: .deleteSet, payload: payload, ownerUserId: userA, enqueuedAt: stamp)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode([insert, delete]).write(to: dir.appendingPathComponent("queue.json"))

        let q = makeManager()
        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.deleteSet])
    }

    // MARK: - Every other upsert / delete pair

    func testEveryOtherDeleteSupersedesItsPendingUpsert() async {
        let q = makeManager()
        let stamp = clock.value
        let plan = MonthPlan.create(userId: userA, title: "P", targetGoal: nil, startDate: stamp, endDate: stamp, aiOverview: nil)
        let session = PlannedSession.create(monthPlanId: plan.id, userId: userA, plannedDate: stamp, workoutType: "Push",
                                            focusNote: nil, isRestDay: false)
        let food = NutritionFood.make(userId: userA, name: "Egg", nutrients: NutrientValues(kcal: 70), now: stamp)
        let gone = NutritionFood.make(userId: userA, name: "Oats", nutrients: NutrientValues(kcal: 100), now: stamp)
        let collection = FoodCollection(id: UUID(), userId: userA, kind: .meal, name: "M", servingsYield: 1,
                                        cookedWeightGrams: nil, lastUsedAt: nil, createdAt: stamp, updatedAt: stamp)
        let item = FoodCollectionItem(id: UUID(), userId: userA, collectionId: collection.id, foodId: gone.id, servings: 1,
                                      sortOrder: 0, createdAt: stamp, updatedAt: stamp)
        let target = NutritionTarget(id: UUID(), userId: userA, effectiveDate: stamp, kcal: 2000, protein: 150, carbs: 200,
                                     fat: 60, kcalOverridden: false, createdAt: stamp, updatedAt: stamp)
        let water = WaterEntry(id: UUID(), userId: userA, date: stamp, amountMl: 250, createdAt: stamp, updatedAt: stamp)
        let weighIn = WeighIn(id: UUID(), userId: userA, date: stamp, weightLbs: 180, createdAt: stamp, updatedAt: stamp)
        var entry = FoodEntry.make(from: food, servings: 1, on: stamp, now: stamp)
        entry.foodId = nil

        failEverything()
        await q.enqueue(.insertMonthPlan, payload: plan)
        await q.enqueue(.insertPlannedSessions, payload: [session])
        await q.enqueue(.updatePlannedSession, payload: session)
        await q.enqueue(.upsertFood, payload: gone)
        await q.enqueue(.upsertFoodCollection, payload: collection)
        await q.enqueue(.upsertFoodCollectionItem, payload: item)
        await q.enqueue(.upsertNutritionTarget, payload: target)
        await q.enqueue(.upsertWaterEntry, payload: water)
        await q.enqueue(.upsertWeighIn, payload: weighIn)
        await q.enqueue(.upsertFoodEntry, payload: entry)

        await q.enqueue(.deleteMonthPlan, payload: DeleteMonthPlanPayload(planId: plan.id))
        await q.enqueue(.deleteFoodCollection, payload: DeleteNutritionRecordPayload(id: collection.id))
        await q.enqueue(.deleteFood, payload: DeleteNutritionRecordPayload(id: gone.id))
        await q.enqueue(.deleteNutritionTarget, payload: DeleteNutritionRecordPayload(id: target.id))
        await q.enqueue(.deleteWaterEntry, payload: DeleteNutritionRecordPayload(id: water.id))
        await q.enqueue(.deleteWeighIn, payload: DeleteNutritionRecordPayload(id: weighIn.id))
        await q.enqueue(.deleteFoodEntry, payload: DeleteNutritionRecordPayload(id: entry.id))

        let left = await pendingTypes(q)
        XCTAssertEqual(left, [.deleteMonthPlan, .deleteFoodCollection, .deleteFood, .deleteNutritionTarget,
                              .deleteWaterEntry, .deleteWeighIn, .deleteFoodEntry])
    }

    /// The cloud rows of a personal record are deleted by name and cutoff, not by id.
    func testPersonalRecordDeleteSupersedesTheOlderPendingInsert() async {
        let q = makeManager()
        let old = PersonalRecord.create(userId: userA, exerciseName: "Squat", weightLbs: 200, reps: 5, workoutId: nil)
        let kept = PersonalRecord.create(userId: userA, exerciseName: "Squat", weightLbs: 210, reps: 5, workoutId: nil)
        remote.script = { type, _ in type == .insertPersonalRecord ? QueueTestError.offline : nil }
        await q.enqueue(.insertPersonalRecord, payload: old)
        await q.enqueue(.insertPersonalRecord, payload: kept)
        await q.flush()
        succeed()
        await q.enqueue(.deletePersonalRecords, payload: DeletePersonalRecordsPayload(
            exerciseName: "Squat", keepId: kept.id, cutoff: Date().addingTimeInterval(60)))
        await q.flush()
        advance()
        await q.flush()

        XCTAssertNil(remote.personalRecords[old.id])
        XCTAssertNotNil(remote.personalRecords[kept.id])
    }

    func testSummaryDeleteAlsoDropsADeadLetteredSummaryUpsert() async {
        let q = makeManager()
        let summary = AIContextSummary.create(userId: userA, workoutType: "Push", summaryText: "x", sessionsCovered: 1)
        remote.script = { _, _ in QueueTestError.postgres("22001") }
        await q.enqueue(.upsertContextSummary, payload: summary)
        await q.flush()
        succeed()
        q.submitDeleteContextSummaries(types: ["Push"])
        await q.waitForSubmissions()
        await q.flush()
        await q.retryFailed()
        await q.flush()

        XCTAssertTrue(remote.summaries.isEmpty)
    }

    func testRestoreTombstonesAlsoDiscardDeadLetteredUpserts() async {
        let q = makeManager()
        let (_, _, s) = workoutTree()
        remote.script = { _, _ in QueueTestError.postgres("22001") }
        await q.enqueue(.insertSet, payload: s)
        await q.flush()
        var deleted = OfflineQueueManager.DeletedRecords()
        deleted.sets = [s.id]
        await q.discardPendingUpserts(for: userA, deleted: deleted)

        let failedLeft = await q.failedCount
        XCTAssertEqual(failedLeft, 0)
    }

    // MARK: - Rest days

    private func restDayStack() -> (OfflineQueueManager, RestDayRepository) {
        let q = makeManager()
        return (q, RestDayRepository(localStorage: storage, offlineQueueManager: q))
    }

    private func sync(_ q: OfflineQueueManager) async {
        await q.waitForSubmissions()
        await q.flush()
    }

    func testRestDayMarkUnmarkMarkBeforeSyncEndsUpInTheCloud() async {
        let (q, repo) = restDayStack()
        repo.addRestDay(userId: userA, date: clock.value)
        repo.removeRestDay(userId: userA, date: clock.value)
        repo.addRestDay(userId: userA, date: clock.value)
        await sync(q)

        XCTAssertEqual(remote.restDays.keys.map { $0 }, storage.fetchRestDays(userId: userA).compactMap(\.id))
        XCTAssertEqual(remote.restDays.count, 1)
    }

    func testRestDayMarkUnmarkBeforeSyncLeavesNothing() async {
        let (q, repo) = restDayStack()
        repo.addRestDay(userId: userA, date: clock.value)
        repo.removeRestDay(userId: userA, date: clock.value)
        await sync(q)

        XCTAssertTrue(remote.restDays.isEmpty)
    }

    func testRestDayUnmarkMarkOfASyncedDayEndsUpInTheCloud() async {
        let (q, repo) = restDayStack()
        repo.addRestDay(userId: userA, date: clock.value)
        await sync(q)
        XCTAssertEqual(remote.restDays.count, 1)

        repo.removeRestDay(userId: userA, date: clock.value)
        repo.addRestDay(userId: userA, date: clock.value)
        await sync(q)

        XCTAssertEqual(remote.restDays.keys.map { $0 }, storage.fetchRestDays(userId: userA).compactMap(\.id))
        XCTAssertEqual(remote.restDays.count, 1)
    }

    func testRestDayMarkedAgainWhileTheUnmarkKeepsFailingIsNotWipedLater() async {
        let (q, repo) = restDayStack()
        repo.addRestDay(userId: userA, date: clock.value)
        await sync(q)
        failEverything()
        repo.removeRestDay(userId: userA, date: clock.value)
        await sync(q)
        succeed()
        repo.addRestDay(userId: userA, date: clock.value)
        await sync(q)
        advance()
        await sync(q)

        XCTAssertEqual(remote.restDays.count, 1)
    }
}
