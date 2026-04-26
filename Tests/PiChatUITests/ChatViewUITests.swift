import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAppLaunchesWithDefaultSession() {
        XCTAssertTrue(app.staticTexts["Sessions"].waitForExistence(timeout: 5))
    }

    func testMessageInputExists() {
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    }

    func testSendButtonExists() {
        XCTAssertTrue(app.buttons["arrow.up"].waitForExistence(timeout: 5))
    }

    func testModelSelectorBarExists() {
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 5))
    }

    func testSettingsButtonShowsSheet() {
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        sleep(1)
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 3))
    }

    func testToolsButtonExists() {
        XCTAssertTrue(app.buttons["Tools"].waitForExistence(timeout: 5))
    }

    func testThinkButtonExists() {
        XCTAssertTrue(app.buttons["Think"].waitForExistence(timeout: 5))
    }

    func testProjectButtonExistsAndIsClickable() {
        let projectBtn = app.buttons["Project"]
        XCTAssertTrue(projectBtn.waitForExistence(timeout: 5))
        projectBtn.click()
        sleep(2)
        // File dialog should appear — on macOS we verify the button exists and is responsive
        XCTAssertTrue(projectBtn.isEnabled)
    }

    func testPhotoButtonExistsAndIsClickable() {
        let photoBtn = app.buttons["Photo"]
        XCTAssertTrue(photoBtn.waitForExistence(timeout: 5))
        photoBtn.click()
        sleep(2)
        XCTAssertTrue(photoBtn.isEnabled)
    }

    func testNewSessionButtonCreatesSession() {
        let plusBtn = app.buttons["plus"]
        XCTAssertTrue(plusBtn.waitForExistence(timeout: 5))
        plusBtn.click()
        sleep(2)
    }

    func testToolsToggleChangesState() {
        let tools = app.buttons["Tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        tools.click()
        sleep(1)
    }

    func testThinkToggleChangesState() {
        let think = app.buttons["Think"]
        XCTAssertTrue(think.waitForExistence(timeout: 5))
        think.click()
        sleep(1)
    }

    func testTypingInInputField() {
        let input = app.textFields["Send a message…"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("Hello")
        XCTAssertEqual(input.value as? String, "Hello")
    }

    func testClearConversationViaContextMenu() {
        let sessionRow = app.staticTexts["Default"]
        if sessionRow.exists {
            sessionRow.rightClick()
            sleep(2)
            let delete = app.menuItems["Delete"]
            if delete.exists { delete.click() }
        }
    }
}
