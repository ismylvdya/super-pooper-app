import XCTest

/// Key user flows on the rendered test vault (`scripts/sim.sh load-vault` first).
/// They check the UI side; the file effects are checked by unit tests and by
/// `scripts/check-vault-after-ui-tests.sh`.
final class TodayUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SPVaultPath", "TestVault", "-SPSkipOnboarding", "-SPNow", "11:30", "-SPResetState", "-SPSeedDemo",
                               "-SPOpen", "superpooper://today"]
    }

    /// `-SPResetState` clears the day state; opening a link keeps the morning review from opening by
    /// itself. `-SPSeedDemo` brings back the demo calendar the event-linked tasks need.
    private func launch() {
        app.launch()
        XCTAssertTrue(app.buttons["today.lists"].waitForExistence(timeout: 10))
    }

    private func dismissBanners() {
        app.dismissBanners()
    }

    /// The arrows next to the day's name change the day (the next one is Tomorrow, the one after it is named by its date
    /// and weekday, the one before today Yesterday) and stay where they are; the Today tab brings back today.
    func testArrowsChangeTheDayAndTheTodayTabBringsItBack() {
        launch()
        dismissBanners()
        let day = app.buttons["today.day"]
        XCTAssertEqual(day.label, "Today")
        let next = app.buttons["today.nextDay"]
        let previous = app.buttons["today.previousDay"]
        let arrows = (next.frame, previous.frame)
        let named = { (name: String) in NSPredicate(format: "identifier == 'today.day' AND label == %@", name) }
        let date = NSPredicate(format: "identifier == 'today.day' AND label MATCHES '^[A-Za-z]{3} • [A-Za-z]{3} [0-9]{1,2}$'")
        // Bar buttons refuse the accessibility "scroll to visible" step: tap by coordinate.
        next.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons.matching(named("Tomorrow")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(next.frame, arrows.0, "the arrows do not move with the name")
        next.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons.matching(date).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(next.frame, arrows.0)
        XCTAssertEqual(previous.frame, arrows.1)
        app.tabBars.buttons["Tasks"].tap()
        XCTAssertTrue(app.buttons.matching(named("Today")).firstMatch.waitForExistence(timeout: 5))
        previous.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons.matching(named("Yesterday")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(previous.frame, arrows.1)
        XCTAssertEqual(next.frame, arrows.0)
    }

    /// The arrows take taps across the whole bar height (`size.dayArrowTarget`, 44 pt), on the room around the glyph and
    /// on the gap to the name: taps in the far corners of an arrow's area still turn the day.
    func testTheDayArrowsAreEasyToHit() {
        launch()
        dismissBanners()
        let next = app.buttons["today.nextDay"]
        let previous = app.buttons["today.previousDay"]
        for arrow in [next, previous] {
            XCTAssertGreaterThanOrEqual(arrow.frame.height.rounded(), 44, arrow.identifier)
            XCTAssertGreaterThan(arrow.frame.width, app.buttons["today.day"].frame.height / 2, arrow.identifier)
        }
        let date = NSPredicate(format: "identifier == 'today.day' AND label IN {'Tomorrow', 'Yesterday'}")
        let today = NSPredicate(format: "identifier == 'today.day' AND label == 'Today'")
        let corners = [(next, CGVector(dx: 0.95, dy: 0.08)), (next, CGVector(dx: 0.05, dy: 0.92)),
                       (previous, CGVector(dx: 0.05, dy: 0.08)), (previous, CGVector(dx: 0.95, dy: 0.92))]
        for (arrow, corner) in corners {
            arrow.coordinate(withNormalizedOffset: corner).tap()
            XCTAssertTrue(app.buttons.matching(date).firstMatch.waitForExistence(timeout: 5), "\(arrow.identifier) at \(corner)")
            app.tabBars.buttons["Tasks"].tap()
            XCTAssertTrue(app.buttons.matching(today).firstMatch.waitForExistence(timeout: 5))
        }
    }

    /// The Lists button at the top left pushes the Lists page with a Back button; Back is Today again.
    func testListsButtonPushesListsWithBack() {
        launch()
        dismissBanners()
        app.buttons["today.lists"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let lists = app.navigationBars["Lists"]
        XCTAssertTrue(lists.waitForExistence(timeout: 5) || app.staticTexts["Lists"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["lists.pleasant"].waitForExistence(timeout: 5))
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.exists)
        back.tap()
        XCTAssertTrue(app.buttons["today.day"].waitForExistence(timeout: 5), "back on Today")
        XCTAssertFalse(app.buttons["today.newTask"].exists, "no \"+\" at Today's top")
        XCTAssertFalse(app.buttons["today.review"].exists, "no review button")
    }

    /// Pool rows have no checkboxes: a long press offers Done, and the done task leaves the pool.
    func testLongPressMarksATaskDone() {
        launch()
        dismissBanners()
        let title = app.buttons["title:Оплатить интернет"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.press(forDuration: 1.2)
        let done = app.buttons["DONE"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        expectLeftThePool(title)
    }

    /// Start (under the divider of the pool menu) makes a task Started: it stays in the pool, and its menu then offers
    /// Not started, which the test chooses to leave the note as it was.
    func testStartAndNotStartedFromThePoolMenu() {
        launch()
        dismissBanners()
        let title = app.buttons["title:Найти отвёртку"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.press(forDuration: 1.2)
        let start = app.buttons["action.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
        XCTAssertTrue(title.waitForExistence(timeout: 5), "a started task stays in the pool")
        dismissBanners()
        title.press(forDuration: 1.2)
        let notStarted = app.buttons["action.notStarted"]
        XCTAssertTrue(notStarted.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["action.start"].exists)
        notStarted.tap()
    }

    func testAnOpenTaskSearchResultHasDeleteButNoStart() {
        launch()
        dismissBanners()
        app.buttons["today.more"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let searchAction = app.buttons["today.more.search"]
        XCTAssertTrue(searchAction.waitForExistence(timeout: 5))
        searchAction.tap()
        let search = app.textFields["search.field"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let name = "Распечатать вопросы"
        search.typeText(name)
        let result = app.buttons["title:\(name)"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start"].exists)
    }

    /// Done items leave the pool.
    private func expectLeftThePool(_ row: XCUIElement) {
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false OR hittable == false"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 5), .completed)
    }

    /// "Выпить воды" is the first pool row (the morning routine goes first), so it is always on screen. A habit's menu
    /// in Today has Done and Skip today; Partially and Twice are only on the Habits tab (D-047).
    func testLongPressHabitOffersDoneAndSkip() {
        launch()
        dismissBanners()
        let row = app.buttons["title:Выпить воды 💧"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.2)
        let done = app.buttons["DONE"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Skip today"].exists)
        XCTAssertFalse(app.buttons["Partially"].exists)
        XCTAssertFalse(app.buttons["Twice"].exists)
        done.tap()
        expectLeftThePool(row)
    }

    func testTaskPageEditsHighPriority() {
        launch()
        dismissBanners()
        let title = app.buttons["title:Распечатать вопросы"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let high = app.buttons["taskPage.chip.high"]
        XCTAssertTrue(high.waitForExistence(timeout: 5))
        high.tap()
        let switchedOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: high)
        XCTAssertEqual(XCTWaiter().wait(for: [switchedOn], timeout: 5), .completed)
    }

    /// The review has no button any more: it opens by itself once a day, or from its link.
    func testMorningReviewDragFixesManualOrder() {
        app.launchArguments[app.launchArguments.count - 1] = "superpooper://review"
        app.launch()
        XCTAssertTrue(app.navigationBars["Morning review"].waitForExistence(timeout: 10),
                      "the review sheet is named Morning review, its list stays Soon")
        dismissBanners()
        // Row 0 is the Morning header; the tasks start at row 1.
        let first = app.cells.element(boundBy: 1)
        let third = app.cells.element(boundBy: 3)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let before = first.label
        let handle = first.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        handle.press(forDuration: 0.8, thenDragTo: third.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.8)))
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            first.label != before
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 5), .completed)
    }

    /// A pool row dragged up onto the row above takes its place (.21800): the drag carries the row's own plate and leaves
    /// a gap in the pool; what it looks like mid-drag only a screenshot shows, the new order is checked here.
    func testAPoolRowDraggedUpTakesThePlaceAbove() {
        // "Обновить резюме" is due this Sunday: on that day it is in the pool whatever day of the week the run is on.
        // On the pages the pool is as wide as the screen, wider than the long-press menu (whatever arrangement an earlier
        // test left in the settings).
        app.launchArguments += ["-SPToday", TestVaultWeek.date(.sunday), "-SPArrangement", "paged"]
        launch()
        dismissBanners()
        // Rows no other test marks or moves, so the suite's order does not matter.
        let resume = app.buttons["title:Обновить резюме"]
        let above = app.buttons["title:Неизвестное правило"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10) && above.waitForExistence(timeout: 5))
        XCTAssertLessThan(above.frame.midY, resume.frame.midY)
        // The long-press menu can open above the row, over the left part of the pool: a finger moving up on it picks one of
        // its items instead of dragging. So the row is held and moved near the plates' right end, and let go over the upper
        // half of the row above (a row goes in front of the first row whose middle is below the finger).
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = resume.frame.maxX - resume.frame.width * 0.08
        origin.withOffset(CGVector(dx: x, dy: resume.frame.midY))
            .press(forDuration: 1.2, thenDragTo: origin.withOffset(CGVector(dx: x, dy: above.frame.minY + above.frame.height * 0.2)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        expect(resume, toBe: { $0.frame.midY < above.frame.midY }, "it stands above the row it was dropped on")
    }

    /// On the pages, a row dragged onto the edge of the other page turns to it. A habit without reminder times is
    /// dragged: the timeline does not take it, so letting go there changes nothing.
    func testDraggingOntoThePageEdgeTurnsThePage() {
        app.launchArguments += ["-SPArrangement", "paged"]
        launch()
        dismissBanners()
        let edge = app.descendants(matching: .any)["today.pageEdge"]
        XCTAssertTrue(edge.waitForExistence(timeout: 10))
        XCTAssertEqual(edge.label, "Show the timeline")
        let row = app.buttons["title:Выпить воды 💧"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let screen = app.frame
        let halfWidth = (app.buttons["today.lists"].frame.midX - screen.minX) / 2
        let target = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: screen.width - halfWidth, dy: screen.height / 2))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.2, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.2)
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Show the pool'"), object: edge)
        XCTAssertEqual(XCTWaiter().wait(for: [turned], timeout: 5), .completed, "the pages turned to the timeline")
    }

    /// On the pages, the day's name turns back to the pool; the Today tab turns back to the pool and to today's date, and
    /// from a page opened further in on Today back to its first page.
    func testTheDayNameAndTheTodayTabGoBackToTodaysPool() {
        app.launchArguments += ["-SPArrangement", "paged"]
        launch()
        dismissBanners()
        let edge = app.descendants(matching: .any)["today.pageEdge"]
        XCTAssertTrue(edge.waitForExistence(timeout: 10))
        let onPool = NSPredicate(format: "label == 'Show the timeline'")
        let onTimeline = NSPredicate(format: "label == 'Show the pool'")
        let wait = { (predicate: NSPredicate) in
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: edge)], timeout: 5)
        }
        edge.tap()
        XCTAssertEqual(wait(onTimeline), .completed)
        app.buttons["today.day"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(wait(onPool), .completed, "the day's name turns back to the pool")

        edge.tap()
        XCTAssertEqual(wait(onTimeline), .completed)
        app.buttons["today.nextDay"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let tomorrow = NSPredicate(format: "identifier == 'today.day' AND label == 'Tomorrow'")
        XCTAssertTrue(app.buttons.matching(tomorrow).firstMatch.waitForExistence(timeout: 5))
        app.tabBars.buttons["Habits"].tap()
        app.tabBars.buttons["Tasks"].tap()
        XCTAssertEqual(wait(onPool), .completed, "the Today tab turns back to the pool")
        XCTAssertEqual(app.buttons["today.day"].label, "Today", "and to today")

        // Whichever row the earlier tests left first in the pool.
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'title:'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertFalse(app.buttons["today.day"].waitForExistence(timeout: 3), "the row's page is open")
        app.tabBars.buttons["Tasks"].tap()
        XCTAssertTrue(app.buttons["today.day"].waitForExistence(timeout: 5), "back on Today's first page")
        XCTAssertEqual(wait(onPool), .completed)
    }

    /// A habit's block dragged from the timeline into the pool stands in the pool today, and dragged back from the pool it
    /// is on the timeline again (.3267). Side by side, both columns are in sight. The note keeps its time: no write
    /// (`check-vault-after-ui-tests.sh`); the notifications are covered by unit tests.
    func testAHabitBlockGoesToThePoolAndBackForToday() {
        app.launchArguments += ["-SPArrangement", "sideBySide"]
        launch()
        dismissBanners()
        let walk = app.buttons["title:Прогулка 🚶"]
        let now = app.buttons["title:Подготовить вопросы папе"]
        let pool = app.buttons["title:Утро — зарядка 🤸"]
        XCTAssertTrue(walk.waitForExistence(timeout: 10))
        XCTAssertTrue(now.waitForExistence(timeout: 5) && pool.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(walk.frame.midX, pool.frame.maxX, "the 14:00 block is on the timeline")

        walk.press(forDuration: 1.2, thenDragTo: pool, withVelocity: .slow, thenHoldForDuration: 0.5)
        expect(walk, toBe: { $0.frame.midX < now.frame.minX }, "in the pool")

        walk.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.2, thenDragTo: now.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 5)), withVelocity: .slow,
                   thenHoldForDuration: 0.5)
        expect(walk, toBe: { $0.frame.midX > pool.frame.maxX }, "back on the timeline")
    }

    private func expect(_ element: XCUIElement, toBe condition: @escaping (XCUIElement) -> Bool, _ message: String) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.exists && condition(element) }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 5), .completed, message)
    }

    func testPullToRefreshShowsSyncBanner() {
        launch()
        dismissBanners()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.95)))
        let banner = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Synced'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
    }
}
