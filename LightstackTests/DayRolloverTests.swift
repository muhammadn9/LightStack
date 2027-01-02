import XCTest
@testable import Lightstack

/// Screens that stay in memory across midnight.
@MainActor
final class DayRolloverTests: XCTestCase {

    private let user = UUID()
    private var stack: OutboxTestStack!
    private var repo: NutritionRepository!
    private var viewModel: NutritionViewModel!
    private let calendar = Calendar.current
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 6, day: 8, hour: 22)) ?? Date() }
    private var tuesday: Date { day(1) }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday) ?? monday }

    override func setUp() {
        super.setUp()
        stack = OutboxTestStack(userId: user)
        repo = NutritionRepository(localStorage: stack.storage, offlineQueueManager: stack.queue)
        let uid = user
        viewModel = NutritionViewModel(repository: repo, userIdProvider: { uid }, now: monday)
        viewModel.reload()
    }

    func testRollsOverWhileShowingToday() {
        viewModel.dayMayHaveChanged(now: tuesday)
        XCTAssertEqual(viewModel.date, tuesday.startOfDay)
        XCTAssertEqual(viewModel.summary?.date, tuesday.startOfDay)
        XCTAssertEqual(viewModel.today, tuesday.startOfDay)
        viewModel.addWater(ml: 250)
        XCTAssertEqual(repo.waterEntries(userId: user, on: tuesday).count, 1)
    }

    func testStaysOnADayTheUserNavigatedTo() {
        viewModel.setDate(day(-3))
        viewModel.dayMayHaveChanged(now: tuesday)
        XCTAssertEqual(viewModel.date, day(-3).startOfDay)
        XCTAssertEqual(viewModel.today, tuesday.startOfDay)
    }

    func testSameDayChangesNothing() {
        let version = viewModel.dataVersion
        viewModel.dayMayHaveChanged(now: monday.addingTimeInterval(3600))
        XCTAssertEqual(viewModel.dataVersion, version)
        XCTAssertEqual(viewModel.date, monday.startOfDay)
    }

    func testOpenSheetKeepsItsDayUntilItCloses() {
        viewModel.setDayHold("journal", true, now: monday)
        viewModel.dayMayHaveChanged(now: tuesday)
        XCTAssertEqual(viewModel.date, monday.startOfDay)
        viewModel.addWater(ml: 250)
        XCTAssertEqual(repo.waterEntries(userId: user, on: monday).count, 1)

        viewModel.setDayHold("journal", false, now: tuesday)
        XCTAssertEqual(viewModel.date, tuesday.startOfDay)
    }

    func testEveryHoldMustBeReleased() {
        viewModel.setDayHold("journal", true, now: monday)
        viewModel.setDayHold("note", true, now: monday)
        viewModel.setDayHold("journal", false, now: tuesday)
        XCTAssertEqual(viewModel.date, monday.startOfDay)
        viewModel.setNote("long day", on: monday)          // the editor saves before it lets go
        viewModel.setDayHold("note", false, now: tuesday)

        XCTAssertEqual(viewModel.date, tuesday.startOfDay)
        XCTAssertEqual(repo.dayNote(userId: user, on: monday)?.text, "long day")
        XCTAssertNil(repo.dayNote(userId: user, on: tuesday))
        XCTAssertNil(viewModel.summary?.note)
    }

    func testDayMovingBackwardsFollowsToo() {
        viewModel.dayMayHaveChanged(now: day(-1))
        XCTAssertEqual(viewModel.date, day(-1).startOfDay)
        XCTAssertEqual(viewModel.today, day(-1).startOfDay)
    }

    func testRolloverReportsThePreviousDayOnlyWhenItChanged() {
        var rollover = DayRollover(now: monday)
        XCTAssertNil(rollover.advance(to: monday.addingTimeInterval(60)))
        XCTAssertEqual(rollover.advance(to: tuesday), monday.startOfDay)
        XCTAssertEqual(rollover.today, tuesday.startOfDay)
    }

    func testFollowMovesOnlyAScreenThatShowedToday() {
        XCTAssertEqual(DayRollover.follow(monday.startOfDay, from: monday.startOfDay, to: tuesday.startOfDay),
                       tuesday.startOfDay)
        XCTAssertEqual(DayRollover.follow(day(-2), from: monday.startOfDay, to: tuesday.startOfDay), day(-2))
    }
}
