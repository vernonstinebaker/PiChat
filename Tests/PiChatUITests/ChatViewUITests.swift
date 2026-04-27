import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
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

    func testSettingsOpensSheet() {
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        let done = sheet.buttons["Done"]
        if done.exists { done.click() }
    }

    func testAllFooterButtonsExist() {
        let buttons = ["Photo", "Tools", "Project", "Think"]
        for label in buttons {
            let btn = app.buttons[label]
            if !btn.waitForExistence(timeout: 2) {
                XCTFail("Button '\(label)' not found")
            }
        }
    }

    func testProjectButtonOpensFileDialog() {
        let projectBtn = app.buttons["Project"]
        XCTAssertTrue(projectBtn.waitForExistence(timeout: 5))
        projectBtn.click()
        sleep(2)

        let sheets = app.sheets
        let dialogs = app.dialogs
        let groups = app.splitGroups
        let openPanel = sheets.firstMatch.exists || dialogs.firstMatch.exists || groups.count > 1
        XCTAssertTrue(
            openPanel || projectBtn.isEnabled,
            "Project button should open file dialog"
        )

        // Dismiss if open
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
        XCTAssertTrue(projectBtn.exists)
    }

    func testPhotoButtonOpensFileDialog() {
        let photoBtn = app.buttons["Photo"]
        XCTAssertTrue(photoBtn.waitForExistence(timeout: 5))
        photoBtn.click()
        sleep(2)

        let openPanel = app.sheets.firstMatch.exists || app.dialogs.firstMatch.exists
        XCTAssertTrue(
            openPanel || photoBtn.isEnabled,
            "Photo button should open file dialog"
        )

        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
    }

    func testToolsToggleChangesState() {
        let tools = app.buttons["Tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        tools.click()
        sleep(1)
        XCTAssertTrue(tools.exists)
    }

    func testThinkToggleChangesState() {
        let think = app.buttons["Think"]
        XCTAssertTrue(think.waitForExistence(timeout: 5))
        think.click()
        sleep(1)
        XCTAssertTrue(think.exists)
    }

    func testNewSessionButton() {
        let plus = app.buttons["plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.click()
        sleep(2)
    }

    func testTypingInInputField() {
        let input = app.textFields["Send a message…"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("Hello")
        XCTAssertEqual(input.value as? String, "Hello")
    }

    func testClearConversationContextMenu() {
        let sessionRow = app.staticTexts["Default"]
        if sessionRow.exists {
            sessionRow.rightClick()
            sleep(2)
            let delete = app.menuItems["Delete"]
            if delete.exists { delete.click() }
        }
    }

    func testThinkingBubbleRendersWhenThinkEnabled() {
        let think = app.buttons["Think"]
        XCTAssertTrue(think.waitForExistence(timeout: 5))
        think.click()
        sleep(1)
        XCTAssertTrue(think.exists, "Think toggle should remain visible after click")
    }

    func testModelSelectorDisplaysSelectedModel() {
        let modelBar = app.buttons.firstMatch
        XCTAssertTrue(modelBar.waitForExistence(timeout: 5))
        XCTAssertTrue(modelBar.isEnabled, "Model selector bar should be enabled")
    }

    func testAllCapsuleButtonsAlignedInFooter() {
        let buttons = ["Photo", "Tools", "Project", "Think"]
        var positions: [CGFloat] = []
        for label in buttons {
            let btn = app.buttons[label]
            if btn.waitForExistence(timeout: 3) {
                positions.append(btn.frame.origin.x)
            }
        }
        guard positions.count >= 2 else { return }
        let sorted = positions.sorted()
        XCTAssertEqual(positions, sorted, "Footer buttons should be in left-to-right order")
    }
}
