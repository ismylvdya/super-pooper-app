import XCTest

/// The list engine runs an action only after a full swipe in an enabled direction.
final class SwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ link: String) {
        app.launchArguments = ["-SPVaultPath", "TestVault", "-SPSkipOnboarding", "-SPNow", "11:30", "-SPOpen", link]
        app.launch()
    }

    private func row(_ text: String) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func find(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), file: file, line: line)
        app.dismissBanners()
        let found = row(text)
        app.scrollIntoView(found, file: file, line: line)
        return found
    }

    private func swipe(_ row: XCUIElement, right: Bool = false) {
        // Touch the row above its chips and pass the list engine's full-swipe threshold.
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.15 : 0.85, dy: 0.25))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.85 : 0.15, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    private func expectBanner(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let banner = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'banner' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "banner \(text)", file: file, line: line)
    }

    func testRightSwipeLeavesOpenTaskAndLeftSwipeOffersUndo() {
        launch("superpooper://lists/thisWeek")
        let task = find("Разобрать почту")
        swipe(task, right: true)
        XCTAssertTrue(task.isHittable)
        swipe(task)
        expectBanner("to trash")
        XCTAssertTrue(app.buttons["banner.undo"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(task.waitForNonExistence(timeout: 5))
    }

    func testDoneListDeleteOffersUndo() {
        launch("superpooper://lists/done")
        let old = find("Старая сделанная задача")
        swipe(old, right: true)
        XCTAssertTrue(old.isHittable)
        swipe(old)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
        let undo = app.buttons["banner.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(old.waitForNonExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(row("Старая сделанная задача").waitForExistence(timeout: 10))
    }

    func testDoneListReturnsFiledTasksFromTheMenu() {
        launch("superpooper://lists/done")
        let old = find("Купить молоко")
        old.press(forDuration: 1.2)
        let menuReturn = app.buttons["Return"]
        XCTAssertTrue(menuReturn.waitForExistence(timeout: 5))
        menuReturn.tap()
        expectBanner("Купить молоко")
        XCTAssertTrue(old.waitForNonExistence(timeout: 10))
    }

    func testReviewLeftSwipeSetsAsideAndReturnsTheTask() {
        launch("superpooper://review")
        let task = find("Оплатить интернет")
        swipe(task, right: true)
        XCTAssertTrue(task.isHittable)
        swipe(task)

        let setAside = app.staticTexts["Not today"]
        app.scrollIntoView(setAside)
        let waiting = find("Оплатить интернет")
        swipe(waiting, right: true)
        XCTAssertTrue(waiting.isHittable)
        swipe(waiting)
        XCTAssertTrue(setAside.waitForNonExistence(timeout: 10))
    }

    func testArchiveLeftSwipeMovesTheTaskToTrash() {
        launch("superpooper://archive")
        let task = find("Архивная задача")
        swipe(task, right: true)
        XCTAssertTrue(task.isHittable)
        swipe(task)
        expectBanner("to trash")
        XCTAssertTrue(task.waitForNonExistence(timeout: 10))
    }

    func testTrashRestoresFromPreviewAndAsksBeforeDeleting() {
        launch("superpooper://lists/thisWeek")
        let task = find("Связь на несуществующую")
        swipe(task)
        expectBanner("to trash")
        app.terminate()

        launch("superpooper://trash")
        let trashed = find("Связь на несуществующую")
        swipe(trashed, right: true)
        XCTAssertTrue(trashed.isHittable)
        swipe(trashed)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        trashed.tap()
        let restore = app.buttons["Restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        expectBanner("Restored")
        XCTAssertTrue(trashed.waitForNonExistence(timeout: 10))
    }
}
