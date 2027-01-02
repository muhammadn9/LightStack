import XCTest

final class CoachChatTests: LightstackUITestCase {

    /// The growing (multi-line) chat field is exposed as a text view by SwiftUI.
    private var chatInput: XCUIElement {
        app.textFields["chatInputField"]
    }

    /// Owner bug: long text in the coach chat ran off the right edge on a single line,
    /// and the keyboard Done pill covered it. The field must wrap and stay on screen.
    func testLongChatMessageWrapsAndStaysOnScreen() throws {
        launchApp()
        generateAndStartPushWorkout()
        waitFor(app.staticTexts["Barbell Bench Press"])
        let field = chatInput
        tap(app.buttons["Chat with coach"], until: field)
        waitFor(field)
        let oneLineHeight = field.frame.height
        let long = String(repeating: "I want a heavier bench press today please. ", count: 6)
        type(long, into: field)
        // On a slow runner typeText can return before the app has caught up; wait before measuring.
        let trimmed = long.trimmingCharacters(in: .whitespaces)
        let typed = NSPredicate { element, _ in
            ((element as? XCUIElement)?.value as? String)?.contains(trimmed) == true
        }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: typed, object: field)], timeout: timeout),
                       .completed, "Typed text never fully reached the field: \(field.value ?? "nil")")
        let grown = NSPredicate { element, _ in
            ((element as? XCUIElement)?.frame.height ?? 0) > oneLineHeight + 10
        }
        // A timeout is left to the height assertion below, which has the clearer message.
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: grown, object: field)], timeout: timeout)
        shot("chat-long-message")
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThan(field.frame.height, oneLineHeight + 10, "Field did not grow beyond one line")
        XCTAssertLessThanOrEqual(field.frame.maxX, screen.maxX, "Field runs off the right edge")
        XCTAssertGreaterThanOrEqual(field.frame.minX, screen.minX)
        let send = app.buttons["chatSendButton"]
        XCTAssertTrue(send.isHittable, "Send button is covered")
        XCTAssertLessThanOrEqual(send.frame.maxX, screen.maxX)
    }

    /// Owner bug: the coach proposed a change, Apply was tapped, and the workout
    /// didn't change. The coach names exercises loosely ("Bench Press" for
    /// "Barbell Bench Press"), and modified targets never reached the set rows.
    func testAppliedCoachChangeUpdatesTheSetRows() throws {
        launchApp()
        generateAndStartPushWorkout()
        waitFor(app.staticTexts["Barbell Bench Press"])
        // Coach v3: bench opens with a 95 lb warm-up, so the first working set is row 1.
        let weight = app.textFields["setRow.0.0.weight"]
        waitFor(weight)
        XCTAssertEqual(weight.value as? String, "95")

        let field = chatInput
        tap(app.buttons["Chat with coach"], until: field)
        type("Can I go heavier bench today?", into: chatInput)
        // A tap while the keyboard is still settling can be lost; retry until it sends.
        let apply = app.buttons["Apply Changes"]
        tap(app.buttons["chatSendButton"], until: apply)
        tap(apply)
        shot("coach-change-applied")
        tap(app.buttons["Done"])

        // "Heavier bench" is about the working sets: the warm-up must stay at 95.
        waitFor(weight)
        XCTAssertEqual(weight.value as? String, "95", "The coach's change must not touch the warm-up")
        tap(app.buttons["setRow.0.0.log"])
        waitFor(app.staticTexts["loggedSet.0.0.weight"], "Warm-up was not logged")
        let updated = NSPredicate(format: "value == '155'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: updated, object: weight)], timeout: 5),
                       .completed, "Bench weight is still \(weight.value ?? "nil") after applying the coach's change")
        XCTAssertEqual(app.textFields["setRow.0.0.reps"].value as? String, "10")
        shot("coach-change-on-rows")
    }

    /// Goals via chat: setup -> Talk to the coach -> ask for a lift goal -> agree -> Save goal.
    /// The fake AI proposes a plan first and writes the goal block only after "agree".
    func testGoalFromSetupChatCanBeSaved() throws {
        launchApp()
        tap(app.buttons["talkToCoachButton"])
        let field = chatInput
        waitFor(field)

        type("225x1 bench", into: field)
        let proposal = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Does that plan work'")).firstMatch
        tap(app.buttons["chatSendButton"], until: proposal)
        waitFor(proposal, "The coach never answered the goal")
        XCTAssertFalse(app.buttons["coach.goalCard.save"].exists, "A goal card appeared before the athlete agreed")

        type("I agree", into: chatInput)
        let save = app.buttons["coach.goalCard.save"]
        tap(app.buttons["chatSendButton"], until: save)
        waitFor(app.descendants(matching: .any)["coach.goalCard"], "No goal card")
        shot("goal-card")

        tap(save)
        let saved = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Saved:'")).firstMatch
        waitFor(saved, "The goal was not confirmed in the chat")
        XCTAssertTrue(app.buttons["coach.goals.toggle"].waitForExistence(timeout: 5), "Saved goal is not listed")
        XCTAssertTrue(app.buttons["coach.buildPlan"].exists, "Build today's plan is missing in planning mode")
        shot("goal-saved")
    }

    /// "remove <exercise>" is handled on the phone: the confirmation sheet appears with a
    /// one-line reply and the fake AI (whose canned chat text is "Sounds good...") is never asked.
    func testRemoveCommandNeedsNoAI() throws {
        launchApp()
        generateAndStartPushWorkout()
        waitFor(app.staticTexts["Barbell Bench Press"])

        let field = chatInput
        tap(app.buttons["Chat with coach"], until: field)
        type("remove Cable Triceps Pushdown", into: chatInput)
        let apply = app.buttons["Apply Changes"]
        tap(app.buttons["chatSendButton"], until: apply)
        XCTAssertTrue(apply.exists, "Confirmation sheet never appeared")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Sounds good'")).firstMatch.exists,
                       "The AI was called for a local command")
        shot("local-remove-confirmation")
        tap(apply)

        let removed = app.staticTexts["✓ Removed Cable Triceps Pushdown"]
        XCTAssertTrue(removed.waitForExistence(timeout: 20), "Removal was not confirmed in the chat")
        tap(app.buttons["Done"])
        XCTAssertFalse(app.staticTexts["Cable Triceps Pushdown"].waitForExistence(timeout: 2),
                       "Exercise is still in the workout")
    }
}
