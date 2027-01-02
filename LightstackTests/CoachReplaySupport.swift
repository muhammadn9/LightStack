import Foundation
@testable import Lightstack

// The coach replay: scores workout plans against what was actually lifted. See docs/COACH_REPLAY.md.

// MARK: - Input

struct ReplaySet: Codable, Equatable {
    var w: Double
    var r: Int
    var rir: Int?
}

struct ReplayExercise: Codable, Equatable {
    var name: String
    var muscle: String
    var order: Int?
    var perArm: Bool?
    var sets: [ReplaySet]
}

struct ReplayPlanSet: Codable, Equatable {
    var role: String
    var w: Double
    var r: Int
    var rir: Int?

    var isWarmup: Bool { SetRole(rawValue: role) == .warmup }
}

struct ReplayPlanLift: Codable, Equatable {
    var name: String
    var sets: [ReplayPlanSet]
}

struct ReplayTarget: Codable, Equatable {
    var name: String
    var w: Double
    var r: Int
}

struct ReplayWorkout: Codable, Equatable {
    var id: UUID
    var date: Date
    var type: String
    var energy: Int?
    var minutes: Int?
    var exercises: [ReplayExercise]
    var plan: [ReplayPlanLift]?
    var nextTargets: [ReplayTarget]?

    var hasLoggedSets: Bool { exercises.contains { !$0.sets.isEmpty } }
    /// Scored: had a plan and something was logged.
    var isReplayable: Bool { hasLoggedSets && !(plan ?? []).isEmpty }
    var typeKey: String { type.lowercased() }
}

struct ReplayData: Codable, Equatable {
    var workouts: [ReplayWorkout]

    static func decode(_ data: Data) throws -> ReplayData {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ReplayData.self, from: data)
    }

    /// Oldest first; ties broken by id so every run is the same.
    var chronological: [ReplayWorkout] {
        workouts.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }
}

// MARK: - Engine replay

/// Builds, for every replayable workout, the draft plan the app's engine makes from the EARLIER workouts only.
/// Workouts go into an in-memory store oldest first, and each plan is built before its own date is inserted,
/// so the app's real `CoachContextBuilder`, personal records and `PlanDraftBuilder` run on it unchanged.
@MainActor
enum CoachReplayEngine {

    static func plans(for data: ReplayData) -> [UUID: [ReplayPlanLift]] {
        let stack = OutboxTestStack()
        let storage = stack.storage
        let userId = stack.userId
        let suite = "coach-replay-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        let validation = ValidationService()
        let builder = CoachContextBuilder(
            profileRepository: ProfileRepository(localStorage: storage,
                                                 supabaseService: SupabaseServiceFactory.unreachable(),
                                                 offlineQueueManager: stack.queue),
            workoutRepository: WorkoutRepository(localStorage: storage, offlineQueueManager: stack.queue),
            localStorage: storage,
            validationService: validation,
            defaults: defaults)
        let records = PRRepository(localStorage: storage, offlineQueueManager: stack.queue)

        var result: [UUID: [ReplayPlanLift]] = [:]
        var pending: [ReplayWorkout] = []
        for workout in data.chronological {
            if let first = pending.first, first.date < workout.date {
                pending.forEach { insert($0, userId: userId, storage: storage, records: records) }
                pending = []
            }
            if workout.isReplayable {
                result[workout.id] = plan(for: workout, userId: userId, builder: builder, validation: validation)
            }
            if workout.hasLoggedSets { pending.append(workout) }
        }
        return result
    }

    /// Mirrors the engine half of `WorkoutSessionService.generatePlan`.
    private static func plan(for workout: ReplayWorkout, userId: UUID, builder: CoachContextBuilder,
                             validation: ValidationService) -> [ReplayPlanLift] {
        let type = validation.sanitizeLabel(workout.type)
        let context = builder.buildContext(userId: userId, workoutType: type, now: workout.date)
        let history = ExerciseHistoryIndex(
            sessions: context.recentSessions, exercises: context.recentSessionSets,
            loggedSets: context.recentLoggedSets, bestSets: context.bestSets,
            feedbackFor: ExerciseFeedbackStore.reader(workouts: context.recentSessions, fallback: { _ in nil }))
        let coach = PlanCoachContext(
            focus: .hypertrophy, restPreference: RestPreference.fallbackSeconds,
            nextTargets: CoachReviewStore.nextTargets(from: context.recentReviews),
            recency: context.muscleRecency, now: workout.date)
        let lastExercises = context.recentSessions.first.flatMap { context.recentSessionSets[$0.id] } ?? []
        let draft = PlanDraftBuilder.build(
            lastSessionExercises: lastExercises, history: history,
            energy: workout.energy ?? CoachPreferences.neutralEnergy,
            feedback: nil, coach: coach, timeMinutes: workout.minutes ?? CoachPreferences.fallbackMinutes)
        return draft.map { lift in
            ReplayPlanLift(name: lift.name, sets: lift.result.sets.map {
                ReplayPlanSet(role: $0.role.rawValue, w: $0.weight, r: $0.reps, rir: $0.rir)
            })
        }
    }

    private static func insert(_ source: ReplayWorkout, userId: UUID, storage: LocalStorageService,
                               records: PRRepository) {
        var workout = Workout.create(userId: userId, workoutType: source.type, energyLevel: source.energy,
                                     timeAvailableMinutes: source.minutes, date: source.date)
        workout.durationMinutes = source.minutes
        // The next-session targets live in the coach's review, as in the app.
        let targets = source.nextTargets ?? []
        if !targets.isEmpty || source.plan != nil {
            var document = CoachReviewDocument()
            document.review = SessionReview(
                exercises: targets.map {
                    ExerciseReview(name: $0.name, notes: "", outcome: .hold,
                                   nextTarget: NextTarget(weight: $0.w, reps: $0.r), missAnalysis: nil)
                },
                overallRead: "", recurringFlags: [])
            workout.aiProgressionNote = document.encoded()
        }
        storage.saveWorkout(workout)

        var names = Set<String>()
        for (index, item) in source.exercises.enumerated() where !item.sets.isEmpty {
            let exercise = Exercise.create(
                workoutId: workout.id, name: item.name, muscleGroup: item.muscle, orderIndex: item.order ?? index,
                targetSets: item.sets.count, targetReps: nil, targetRir: nil, restSeconds: nil, coachNote: nil,
                isPerArm: item.perArm ?? false)
            storage.saveExercises([exercise], workoutId: workout.id)
            for (number, set) in item.sets.enumerated() {
                var logged = WorkoutSet.create(exerciseId: exercise.id, setNumber: number + 1,
                                               weightLbs: set.w, reps: set.r, rir: set.rir)
                logged.recordedAt = source.date.addingTimeInterval(Double(index * 600 + number * 120))
                storage.saveSet(logged, exerciseId: exercise.id)
            }
            names.insert(item.name)
        }
        for name in names.sorted() {
            records.recalculatePR(userId: userId, exerciseName: name, uploadChanges: false)
        }
    }
}

// MARK: - Score

struct ReplayRatio: Codable, Equatable {
    var num = 0
    var den = 0
    var value: Double? { den > 0 ? Double(num) / Double(den) : nil }

    mutating func count(_ hit: Bool) {
        den += 1
        if hit { num += 1 }
    }

    var text: String {
        guard let value else { return "n/a (0/0)" }
        return String(format: "%.1f%% (%d/%d)", value * 100, num, den)
    }
}

struct ReplayMedian: Codable, Equatable {
    var value: Double?
    var n: Int

    init(_ values: [Double]) {
        n = values.count
        guard !values.isEmpty else { value = nil; return }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        value = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    var text: String {
        guard let value else { return "n/a (n=0)" }
        return String(format: "%.1f%% (n=%d)", value * 100, n)
    }
}

struct ReplayLiftRow: Codable, Equatable {
    var name: String
    var unseenWeight: ReplayRatio
    var belowLowest: ReplayRatio
    var usableSets: ReplayRatio
    var topWeightError: ReplayMedian

    /// Average of the "share wrong" of whichever of metrics 1-4 this lift has.
    var badness: Double {
        let parts = [unseenWeight.value, belowLowest.value, usableSets.value.map { 1 - $0 }, topWeightError.value]
            .compactMap { $0 }
        return parts.isEmpty ? 0 : parts.reduce(0, +) / Double(parts.count)
    }
}

struct CoachScore: Codable, Equatable {
    var workouts: Int
    var unseenWeight: ReplayRatio
    var belowLowest: ReplayRatio
    var usableSets: ReplayRatio
    var topWeightError: ReplayMedian
    var setCountMatch: ReplayRatio
    var warmupCountMatch: ReplayRatio
    var copied: ReplayRatio
    var identicalPlans: ReplayRatio
    var followed: ReplayRatio
    var covered: ReplayRatio
    /// Worst first.
    var lifts: [ReplayLiftRow]
}

/// Pure: the same rules score the stored plans and the engine's plans.
enum CoachPlanScorer {

    static let weightTolerance = 0.6

    private struct Lift<Item> {
        var name: String
        var sets: [Item]
    }

    private struct Tally {
        var unseen = ReplayRatio()
        var below = ReplayRatio()
        var usable = ReplayRatio()
        var errors: [Double] = []
    }

    /// - Parameter plans: one entry per workout to score (an empty plan counts as "planned nothing").
    static func score(_ data: ReplayData, plans: [UUID: [ReplayPlanLift]]) -> CoachScore {
        let ordered = data.chronological
        let cardio = ordered.flatMap(\.exercises).filter { isCardio($0) }.map(\.name)

        // Every weight ever logged, per lift (name variants merged).
        var known: [(name: String, weights: [Double])] = []
        func liftIndex(_ name: String) -> Int? {
            known.firstIndex { ExerciseNameResolver.isMatch($0.name, name) }
        }
        for exercise in ordered.flatMap(\.exercises) where !isCardio(exercise) && !exercise.sets.isEmpty {
            let weights = exercise.sets.map(\.w)
            if let i = liftIndex(exercise.name) { known[i].weights += weights }
            else { known.append((exercise.name, weights)) }
        }

        var total = Tally()
        var perLift: [String: Tally] = [:]
        var setCount = ReplayRatio(), warmupCount = ReplayRatio()
        var copied = ReplayRatio(), identical = ReplayRatio(), followed = ReplayRatio(), covered = ReplayRatio()
        var previousByType: [String: [String]] = [:]
        var scored = 0

        var index = 0
        while index < ordered.count {
            // Workouts sharing a timestamp never count as each other's "previous".
            var end = index
            while end < ordered.count, ordered[end].date == ordered[index].date { end += 1 }
            let batch = ordered[index..<end]
            index = end

            for workout in batch {
                guard let plan = plans[workout.id] else { continue }
                scored += 1
                let done = merged(workout.exercises.filter { !isCardio($0) && !$0.sets.isEmpty }
                    .sorted { ($0.order ?? 0) < ($1.order ?? 0) }
                    .map { Lift(name: $0.name, sets: $0.sets) })
                let planned = merged(plan.filter { lift in !cardio.contains { ExerciseNameResolver.isMatch($0, lift.name) } }
                    .map { Lift(name: $0.name, sets: $0.sets) })

                var usedDone = Set<Int>()
                for lift in planned {
                    let match = done.indices.first { !usedDone.contains($0) && ExerciseNameResolver.isMatch(done[$0].name, lift.name) }
                    followed.count(match != nil)
                    let history = liftIndex(lift.name)
                    let row = history.map { known[$0].name } ?? lift.name
                    var tally = perLift[row] ?? Tally()

                    if let history {
                        let weights = known[history].weights
                        let lowest = weights.filter { $0 > 0 }.min()
                        for set in lift.sets where set.w > 0 {
                            let unseen = !weights.contains { abs($0 - set.w) <= weightTolerance }
                            let below = lowest.map { set.w < $0 - weightTolerance } ?? false
                            total.unseen.count(unseen); tally.unseen.count(unseen)
                            total.below.count(below); tally.below.count(below)
                        }
                    }

                    if let match {
                        usedDone.insert(match)
                        let logged = done[match].sets
                        let plannedWork = lift.sets.filter { !$0.isWarmup }
                        var taken = Set<Int>()
                        for set in plannedWork {
                            let hit = logged.indices
                                .filter { !taken.contains($0) && abs(logged[$0].w - set.w) <= weightTolerance
                                    && abs(logged[$0].r - set.r) <= 1 }
                                .min { abs(logged[$0].r - set.r) < abs(logged[$1].r - set.r) }
                            if let hit { taken.insert(hit) }
                            total.usable.count(hit != nil); tally.usable.count(hit != nil)
                        }
                        let split = SetStyleDetector.splitWarmups(logged.map { HistorySet($0.w, $0.r, rir: $0.rir) })
                        let plannedTop = plannedWork.map { HistorySet($0.w, $0.r) }.max { $0.e1RM < $1.e1RM }
                        let actualTop = split.working.max { $0.e1RM < $1.e1RM }
                        if let plannedTop, let actualTop, actualTop.weight > 0 {
                            let error = abs(plannedTop.weight - actualTop.weight) / actualTop.weight
                            total.errors.append(error); tally.errors.append(error)
                        }
                        setCount.count(plannedWork.count == split.working.count)
                        warmupCount.count(lift.sets.count - plannedWork.count == split.warmups.count)
                    }
                    perLift[row] = tally
                }
                for i in done.indices { covered.count(usedDone.contains(i)) }

                if let previous = previousByType[workout.typeKey] {
                    let repeats = planned.map { lift in previous.contains { ExerciseNameResolver.isMatch($0, lift.name) } }
                    repeats.forEach { copied.count($0) }
                    if !planned.isEmpty { identical.count(repeats.allSatisfy { $0 }) }
                }
            }

            for workout in batch where workout.hasLoggedSets {
                previousByType[workout.typeKey] = workout.exercises.filter { !$0.sets.isEmpty }.map(\.name)
            }
        }

        let rows = perLift
            .map { name, t in
                ReplayLiftRow(name: name, unseenWeight: t.unseen, belowLowest: t.below, usableSets: t.usable,
                              topWeightError: ReplayMedian(t.errors))
            }
            .filter { $0.unseenWeight.den > 0 || $0.usableSets.den > 0 || $0.topWeightError.n > 0 }
            .sorted { ($1.badness, $0.name) < ($0.badness, $1.name) }

        return CoachScore(workouts: scored, unseenWeight: total.unseen, belowLowest: total.below,
                          usableSets: total.usable, topWeightError: ReplayMedian(total.errors),
                          setCountMatch: setCount, warmupCountMatch: warmupCount, copied: copied,
                          identicalPlans: identical, followed: followed, covered: covered, lifts: rows)
    }

    private static func isCardio(_ exercise: ReplayExercise) -> Bool {
        exercise.muscle.caseInsensitiveCompare("Cardio") == .orderedSame
    }

    /// One entry per lift: name variants within one workout are joined.
    private static func merged<Item>(_ lifts: [Lift<Item>]) -> [Lift<Item>] {
        var result: [Lift<Item>] = []
        for lift in lifts {
            if let i = result.firstIndex(where: { ExerciseNameResolver.isMatch($0.name, lift.name) }) {
                result[i].sets += lift.sets
            } else {
                result.append(lift)
            }
        }
        return result
    }
}

// MARK: - Report

struct CoachReplayReport: Codable, Equatable {
    var generatedAt: Date
    var workoutsInFile: Int
    var shown: CoachScore
    var engine: CoachScore

    static let tolerance = 0.02

    private struct Metric {
        var name: String
        var better: String
        /// -1: lower is better, 1: higher is better, 0: information only (never fails).
        var direction: Double
        var value: (CoachScore) -> Double?
        var text: (CoachScore) -> String
    }

    private static func ratio(_ name: String, _ better: String, _ direction: Double,
                              _ path: KeyPath<CoachScore, ReplayRatio>) -> Metric {
        Metric(name: name, better: better, direction: direction,
               value: { $0[keyPath: path].value }, text: { $0[keyPath: path].text })
    }

    private static var metrics: [Metric] {
        [ratio("1 unseenWeight", "lower", -1, \.unseenWeight),
         ratio("2 belowLowest", "lower", -1, \.belowLowest),
         ratio("3 usableSets", "higher", 1, \.usableSets),
         Metric(name: "4 topWeightError", better: "lower", direction: -1,
                value: { $0.topWeightError.value }, text: { $0.topWeightError.text }),
         ratio("5 setCountMatch", "higher", 1, \.setCountMatch),
         ratio("6 warmupCountMatch", "higher", 1, \.warmupCountMatch),
         ratio("7 copied", "info", 0, \.copied),
         ratio("8 identicalPlans", "info", 0, \.identicalPlans),
         ratio("9 followed", "info", 0, \.followed),
         ratio("10 covered", "info", 0, \.covered)]
    }

    var overallTable: String {
        var lines = ["| Metric | Better | Shown | Engine |", "|---|---|---|---|"]
        for metric in Self.metrics {
            lines.append("| \(metric.name) | \(metric.better) | \(metric.text(shown)) | \(metric.text(engine)) |")
        }
        return lines.joined(separator: "\n")
    }

    func comparisonTable(before: CoachReplayReport) -> String {
        var lines = ["| Metric | Shown before | Shown now | Engine before | Engine now |", "|---|---|---|---|---|"]
        for metric in Self.metrics {
            lines.append("| \(metric.name) | \(metric.text(before.shown)) | \(metric.text(shown)) "
                         + "| \(metric.text(before.engine)) | \(metric.text(engine)) |")
        }
        return lines.joined(separator: "\n")
    }

    /// Headline metrics (1-6) of the engine that got worse by more than 2 points, or stopped being measurable.
    func regressions(from before: CoachReplayReport) -> [String] {
        Self.metrics.compactMap { metric in
            guard metric.direction != 0, let old = metric.value(before.engine) else { return nil }
            if let new = metric.value(engine), (old - new) * metric.direction <= Self.tolerance + 1e-9 { return nil }
            return "\(metric.name): \(metric.text(before.engine)) -> \(metric.text(engine))"
        }
    }

    var markdown: String {
        var out = ["# Coach replay", "",
                   "Workouts in file: \(workoutsInFile). Replayed: \(engine.workouts).", "",
                   "## Overall", "", overallTable, ""]
        for (title, score) in [("shown", shown), ("engine", engine)] {
            out += ["## Per lift, \(title) (worst first)", "",
                    "| Lift | 1 unseen | 2 below lowest | 3 usable | 4 top error |", "|---|---|---|---|---|"]
            out += score.lifts.map {
                "| \($0.name.replacingOccurrences(of: "|", with: "/")) | \($0.unseenWeight.text) "
                    + "| \($0.belowLowest.text) | \($0.usableSets.text) | \($0.topWeightError.text) |"
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static func decode(_ data: Data) throws -> CoachReplayReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CoachReplayReport.self, from: data)
    }
}
