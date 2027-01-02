import XCTest
@testable import Lightstack

/// Replays a person's private history. Skipped unless `COACH_REPLAY_DATA` points at a file, so CI never needs it.
/// Run with `scripts/coach_replay.sh` (see docs/COACH_REPLAY.md).
@MainActor
final class CoachReplayRunTests: XCTestCase {

    func testReplayHistory() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["COACH_REPLAY_DATA"], !path.isEmpty else {
            throw XCTSkip("COACH_REPLAY_DATA is not set")
        }
        guard FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("COACH_REPLAY_DATA does not point at a file")
        }
        let data = try ReplayData.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        // Read before writing anything, so a baseline is never replaced under our feet.
        let baseline = try environment["COACH_REPLAY_BASELINE"].flatMap { $0.isEmpty ? nil : $0 }.map {
            try CoachReplayReport.decode(Data(contentsOf: URL(fileURLWithPath: $0)))
        }

        let replayable = data.workouts.filter(\.isReplayable)
        let stored = Dictionary(replayable.map { ($0.id, $0.plan ?? []) }, uniquingKeysWith: { first, _ in first })
        let report = CoachReplayReport(
            generatedAt: Date(), workoutsInFile: data.workouts.count,
            shown: CoachPlanScorer.score(data, plans: stored),
            engine: CoachPlanScorer.score(data, plans: CoachReplayEngine.plans(for: data)))

        var markdown = report.markdown
        var console = report.overallTable
        if let baseline {
            var comparison = "## Before and after\n\n" + report.comparisonTable(before: baseline)
            if baseline.workoutsInFile != report.workoutsInFile || baseline.engine.workouts != report.engine.workouts {
                comparison += "\n\nNote: the baseline was made from a different set of workouts."
            }
            markdown += "\n" + comparison + "\n"
            console += "\n\n" + comparison
        }

        let folder = environment["COACH_REPLAY_OUT"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "coach-replay-" + formatter.string(from: report.generatedAt)
        try markdown.write(to: directory.appendingPathComponent(stem + ".md"), atomically: true, encoding: .utf8)
        try CoachReplayReport.encoder().encode(report)
            .write(to: directory.appendingPathComponent(stem + ".json"))

        print("COACH REPLAY BEGIN\nReport: \(directory.appendingPathComponent(stem).path).{md,json}")
        print("Workouts in file: \(report.workoutsInFile). Replayed: \(report.engine.workouts).\n")
        print(console + "\nCOACH REPLAY END")

        if let baseline {
            let worse = report.regressions(from: baseline)
            XCTAssertTrue(worse.isEmpty, "Engine got worse than the baseline:\n" + worse.joined(separator: "\n"))
        }
    }
}
