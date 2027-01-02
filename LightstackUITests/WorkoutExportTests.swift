import XCTest

/// Export sheet: opening it, filtering, and reaching the share sheet.
/// Seed: Push (yesterday, 2 exercises, 4 sets), Arm Day (3 days ago, 4 sets), Core Day (today, 5 sets).
final class WorkoutExportTests: LightstackUITestCase {

    private var summary: XCUIElement { app.staticTexts["export.summary"] }
    private var exportButton: XCUIElement { app.buttons["export.button"] }
    private var shareSheet: XCUIElement { app.otherElements["ActivityListView"] }

    private func openFromHistory() {
        openTab("History")
        tap(app.buttons["exportWorkoutsButton"])
        waitFor(summary, "Export sheet did not load")
    }

    private func expectSummary(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: summary)
        XCTAssertEqual(XCTWaiter().wait(for: [match], timeout: 10), .completed,
                       "Summary was '\(summary.label)', expected '\(text)'", file: file, line: line)
    }

    private func exportAndCheckShareSheet(_ name: String, fileExtension: String) {
        tap(exportButton)
        waitFor(shareSheet, "Share sheet did not appear")
        let fileName = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'LightStack-workouts-'")).firstMatch
        waitFor(fileName, "Share sheet does not show the export file")
        waitUntilHittable(shareSheet)
        shot(name)
    }

    func testEverythingAsCSVFromHistory() {
        launchApp(colorScheme: "light")
        openTab("History")
        waitFor(app.buttons["exportWorkoutsButton"])
        shot("export-00-history-button")
        openFromHistory()
        expectSummary("3 workouts · 13 sets")
        XCTAssertTrue(app.buttons["export.range.allTime"].isSelected)
        shot("export-01-sheet-light")
        exportAndCheckShareSheet("export-02-share-csv", fileExtension: "csv")
    }

    func testCancelAndReopen() {
        launchApp()
        openFromHistory()
        tap(app.buttons["export.scope.routineDays"])
        tap(app.buttons["export.cancel"])
        XCTAssertTrue(app.buttons["export.cancel"].waitForNonExistence(timeout: 10))
        tap(app.buttons["exportWorkoutsButton"])
        expectSummary("3 workouts · 13 sets")
        XCTAssertTrue(app.buttons["export.scope.all"].isSelected)
    }

    func testOpenFromSettings() {
        launchApp(colorScheme: "dark")
        openSettings()
        let row = scrollUntilHittable(app.buttons["settings.exportWorkouts"])
        waitUntilHittable(row)
        shot("export-03a-settings-row")
        tap(row)
        waitFor(summary)
        expectSummary("3 workouts · 13 sets")
        shot("export-03-sheet-dark-from-settings")
        tap(app.buttons["export.cancel"])
        waitFor(app.buttons["settings.exportWorkouts"])
    }

    func testSpecificExercisesOnly() {
        launchApp(colorScheme: "dark")
        openFromHistory()
        tap(app.buttons["export.scope.exercises"])
        waitFor(app.staticTexts["export.reason"])
        XCTAssertFalse(exportButton.isEnabled)

        tap(app.buttons["export.chooseExercises"])
        let search = waitFor(app.searchFields["Search exercises"])
        type("bench", into: search)
        tap(app.buttons["export.exercise.Bench Press"])
        XCTAssertTrue(app.buttons["export.exercise.Bench Press"].isSelected)
        XCTAssertFalse(app.buttons["export.exercise.Leg Press"].exists)
        shot("export-04-exercise-picker")
        // The search's own cancel button, then back to the sheet.
        dismissSearch()
        tap(app.navigationBars["Exercises"].buttons.element(boundBy: 0))

        expectSummary("1 workout · 2 sets")
        // The selection survives a change of time range.
        tap(app.buttons["export.range.last30Days"])
        expectSummary("1 workout · 2 sets")
        shot("export-05-exercises-selected")
        exportAndCheckShareSheet("export-06-share-exercises", fileExtension: "csv")
    }

    func testSpecificRoutineDaysAsPDF() {
        launchApp()
        openFromHistory()
        tap(app.buttons["export.scope.routineDays"])
        XCTAssertFalse(exportButton.isEnabled)
        tap(app.buttons["export.routine.Push"])
        expectSummary("1 workout · 4 sets")
        tap(app.buttons["export.routine.Core Day"])
        expectSummary("2 workouts · 9 sets")
        // With three routine days listed, Format starts behind the pinned Export bar.
        app.swipeUp()
        tap(app.buttons["export.format.pdf"])
        XCTAssertTrue(app.buttons["export.format.pdf"].isSelected)
        shot("export-07-routine-days-pdf")
        exportAndCheckShareSheet("export-08-share-pdf", fileExtension: "pdf")
    }

    func testCustomRangeAndNothingMatches() {
        launchApp(colorScheme: "light")
        openFromHistory()
        tap(app.buttons["export.range.custom"])
        expectSummary("3 workouts · 13 sets")

        // From = today leaves only today's Core Day.
        tap(app.datePickers["export.from"].buttons.firstMatch)
        let today = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Today,'")).firstMatch
        for _ in 0..<3 where !today.waitForExistence(timeout: 3) {
            tap(app.buttons["Next Month"])
        }
        waitFor(today, "Calendar did not show today")
        shot("export-09a-date-popover")
        tap(today)
        // Tap outside the calendar popover to close it. The title is inert, so this is harmless if it already closed.
        app.navigationBars["Export Workouts"].staticTexts["Export Workouts"].coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(today.waitForNonExistence(timeout: 10), "Calendar popover did not close")
        expectSummary("1 workout · 5 sets")
        shot("export-09-custom-range")

        // Bench Press was yesterday, outside the range.
        tap(app.buttons["export.scope.exercises"])
        tap(app.buttons["export.chooseExercises"])
        tap(app.buttons["export.exercise.Bench Press"])
        tap(app.navigationBars["Exercises"].buttons.element(boundBy: 0))
        expectSummary("0 workouts · 0 sets")
        XCTAssertEqual(app.staticTexts["export.reason"].label, "Nothing matches this time range and selection.")
        XCTAssertFalse(exportButton.isEnabled)
        shot("export-10-nothing-matches")
    }

    func testLargeTextKeepsExportReachable() {
        launchApp(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        openFromHistory()
        shot("export-11-large-text")
        XCTAssertTrue(exportButton.isHittable)
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(app.buttons["export.format.pdf"].isHittable)
        shot("export-12-large-text-scrolled")
    }

    private func dismissSearch() {
        dismissKeyboardIfNeeded()
        for label in ["Cancel", "Close", "close"] {
            let button = app.navigationBars.buttons[label]
            if button.exists && button.isHittable { button.tap(); return }
        }
    }
}
