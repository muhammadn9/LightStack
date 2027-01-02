import XCTest
@testable import Lightstack

/// The replay's scorer and no-leak rule, on invented data.
@MainActor
final class CoachReplayTests: XCTestCase {

    // MARK: - Builders

    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_750_000_000 + Double(n) * 86_400) }

    private func done(_ name: String, _ sets: [(Double, Int, Int?)], muscle: String = "Chest",
                      order: Int = 0) -> ReplayExercise {
        ReplayExercise(name: name, muscle: muscle, order: order, perArm: false,
                       sets: sets.map { ReplaySet(w: $0.0, r: $0.1, rir: $0.2) })
    }

    private func planned(_ name: String, warmups: [(Double, Int)] = [], _ sets: [(Double, Int)]) -> ReplayPlanLift {
        ReplayPlanLift(name: name, sets: warmups.map { ReplayPlanSet(role: "warmup", w: $0.0, r: $0.1, rir: 5) }
                       + sets.map { ReplayPlanSet(role: "straight", w: $0.0, r: $0.1, rir: 2) })
    }

    private func workout(_ n: Int, type: String = "Push", _ exercises: [ReplayExercise],
                         plan: [ReplayPlanLift]? = nil, targets: [ReplayTarget]? = nil) -> ReplayWorkout {
        ReplayWorkout(id: UUID(), date: day(n), type: type, energy: nil, minutes: 60, exercises: exercises,
                      plan: plan, nextTargets: targets)
    }

    private func stored(_ data: ReplayData) -> [UUID: [ReplayPlanLift]] {
        Dictionary(uniqueKeysWithValues: data.workouts.filter(\.isReplayable).map { ($0.id, $0.plan ?? []) })
    }

    private func assert(_ ratio: ReplayRatio, _ num: Int, _ den: Int, _ name: String,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual([ratio.num, ratio.den], [num, den], name, file: file, line: line)
    }

    private var history: ReplayData {
        let first = workout(1, [done("Chest Press Machine", [(50, 10, 5), (100, 8, 2), (100, 8, 1)])])
        let second = workout(3, [
            done("Chest Press", [(60, 10, 5), (100, 8, 2), (110, 6, 1)]),
            done("Lateral Raise", [(20, 12, 2), (20, 12, 2)], muscle: "Shoulders", order: 1)
        ], plan: [
            // 40: never logged and below the lowest (50). 105 and 121: never logged.
            planned("Chest Press Machine", warmups: [(40, 10)], [(100, 8), (105, 6), (121, 9)]),
            planned("Triceps Pushdown", [(30, 10)])
        ])
        // The planned warm-up was skipped.
        let third = workout(5, [
            done("Chest Press", [(100, 8, 2), (100, 7, 2)]),
            done("Leg Press", [(200, 10, 2)], muscle: "Quads", order: 1)
        ], plan: [
            planned("Chest Press", warmups: [(60, 10)], [(100, 8), (100, 8)]),
            planned("Leg Press", [(180, 10)])
        ])
        return ReplayData(workouts: [third, first, second])
    }

    // MARK: - Metrics

    func testEveryMetricMatchesTheHandCount() {
        let data = history
        let score = CoachPlanScorer.score(data, plans: stored(data))

        XCTAssertEqual(score.workouts, 2)
        assert(score.unseenWeight, 4, 8, "40, 105, 121 and 180 of 8 sets")
        assert(score.belowLowest, 2, 8, "40 and 180")
        assert(score.usableSets, 3, 6, "one of three on day 3, both chest sets and no leg set on day 5")
        XCTAssertEqual(score.topWeightError.n, 3)
        XCTAssertEqual(score.topWeightError.value ?? -1, 0.1, accuracy: 0.0001)   // 0.1, 0, 0.1
        assert(score.setCountMatch, 2, 3, "3 planned vs 2 working on day 3")
        assert(score.warmupCountMatch, 2, 3, "skipped warm-up on day 5")
        assert(score.copied, 2, 4, "the chest press variant repeats; pushdown and leg press are new")
        assert(score.identicalPlans, 0, 2, "identical")
        assert(score.followed, 3, 4, "pushdown was not done")
        assert(score.covered, 3, 4, "lateral raise was not planned")

        XCTAssertEqual(score.lifts.map(\.name), ["Leg Press", "Chest Press Machine"])
        let chest = score.lifts.last
        assert(chest?.unseenWeight ?? ReplayRatio(), 3, 7, "chest unseen")
        assert(chest?.belowLowest ?? ReplayRatio(), 1, 7, "chest below")
        assert(chest?.usableSets ?? ReplayRatio(), 3, 5, "chest usable")
        XCTAssertEqual(chest?.topWeightError.value ?? -1, 0.05, accuracy: 0.0001)
    }

    func testNoPreviousWorkoutAndZeroDenominatorsReadAsNotAvailable() {
        let only = workout(1, [done("Leg Press", [(200, 10, 2)], muscle: "Quads")],
                           plan: [planned("Hack Squat", [(90, 10)])])
        let data = ReplayData(workouts: [only])
        let score = CoachPlanScorer.score(data, plans: stored(data))

        XCTAssertNil(score.copied.value)
        XCTAssertNil(score.identicalPlans.value)
        XCTAssertNil(score.unseenWeight.value, "a lift never logged is not judged")
        XCTAssertNil(score.usableSets.value)
        XCTAssertNil(score.topWeightError.value)
        assert(score.followed, 0, 1, "followed")
        assert(score.covered, 0, 1, "covered")
        XCTAssertEqual(score.unseenWeight.text, "n/a (0/0)")

        let empty = CoachPlanScorer.score(ReplayData(workouts: []), plans: [:])
        XCTAssertNil(empty.followed.value)
        XCTAssertEqual(empty.topWeightError.text, "n/a (n=0)")
    }

    func testAPlanMadeOnlyOfLastTimesLiftsCountsAsIdentical() {
        let data = ReplayData(workouts: [
            workout(1, [done("Seated Cable Row", [(100, 10, 2)], muscle: "Back")]),
            workout(2, type: "Legs", [done("Leg Press", [(200, 10, 2)], muscle: "Quads")]),
            workout(3, type: "push", [done("Cable Row", [(100, 10, 2)], muscle: "Back")],
                    plan: [planned("Cable Row", [(100.5, 10)])])
        ])
        let score = CoachPlanScorer.score(data, plans: stored(data))
        assert(score.identicalPlans, 1, 1, "same type whatever the case")
        assert(score.unseenWeight, 0, 1, "within 0.6 of a logged weight")
        assert(score.usableSets, 1, 1, "usable")
    }

    // MARK: - Baseline

    func testOnlyAnEngineHeadlineMetricWorseByMoreThanTwoPointsFails() {
        let data = history
        let score = CoachPlanScorer.score(data, plans: stored(data))
        let before = CoachReplayReport(generatedAt: day(9), workoutsInFile: 3, shown: score, engine: score)
        XCTAssertEqual(before.regressions(from: before), [])

        var after = before
        after.engine.unseenWeight = ReplayRatio(num: 52, den: 100)     // 50% -> 52%: within tolerance
        after.engine.copied = ReplayRatio(num: 4, den: 4)              // information only
        after.shown.usableSets = ReplayRatio(num: 0, den: 6)           // not the engine
        after.engine.belowLowest = ReplayRatio(num: 0, den: 8)         // better
        XCTAssertEqual(after.regressions(from: before), [])

        after.engine.unseenWeight = ReplayRatio(num: 53, den: 100)     // lower is better
        after.engine.usableSets = ReplayRatio(num: 2, den: 6)          // higher is better
        after.engine.setCountMatch = ReplayRatio()                     // no longer measurable
        XCTAssertEqual(after.regressions(from: before).map { String($0.prefix(while: { $0 != ":" })) },
                       ["1 unseenWeight", "3 usableSets", "5 setCountMatch"])
    }

    // MARK: - Input

    func testDecodesTheFileFormatWithNulls() throws {
        let json = """
        {"workouts":[{"id":"00000000-0000-0000-0000-000000000001","date":"2026-03-02T10:00:00Z","type":"Push",
        "energy":null,"minutes":null,"exercises":[{"name":"Leg Press","muscle":"Quads","order":0,"perArm":false,
        "sets":[{"w":200,"r":10,"rir":null}]}],"plan":null,"nextTargets":[{"name":"Leg Press","w":205,"r":10}]}]}
        """
        let data = try ReplayData.decode(Data(json.utf8))
        XCTAssertEqual(data.workouts.first?.exercises.first?.sets, [ReplaySet(w: 200, r: 10, rir: nil)])
        XCTAssertEqual(data.workouts.first?.isReplayable, false)
    }

    // MARK: - Replay

    func testLaterWorkoutsNeverLeakIntoAnEarlierPlan() {
        func bench(_ weight: Double) -> ReplayExercise {
            done("Barbell Bench Press", [(weight, 8, 2), (weight, 8, 2)])
        }
        let plan = [planned("Barbell Bench Press", [(100, 8)])]
        let first = workout(1, [bench(100)])
        let second = workout(4, [bench(100)], plan: plan)
        let sameMoment = workout(4, type: "Push", [bench(300)])
        let later = workout(8, [bench(200)], plan: plan,
                            targets: [ReplayTarget(name: "Barbell Bench Press", w: 250, r: 8)])

        let alone = CoachReplayEngine.plans(for: ReplayData(workouts: [first, second]))
        let full = CoachReplayEngine.plans(for: ReplayData(workouts: [later, sameMoment, second, first]))

        XCTAssertEqual(alone[second.id]?.isEmpty, false)
        XCTAssertEqual(full[second.id], alone[second.id])
        XCTAssertNil(full[first.id], "no stored plan, so not replayed")
        // The control: history that IS earlier does move the plan.
        let heaviest = { (lifts: [ReplayPlanLift]?) in lifts?.flatMap(\.sets).map(\.w).max() ?? 0 }
        XCTAssertLessThan(heaviest(full[second.id]), 150)
        XCTAssertGreaterThan(heaviest(full[later.id]), 150)
    }
}
