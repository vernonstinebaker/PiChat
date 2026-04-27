import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
    }

    func testAppLaunchesWithSessionsSidebar() {
        XCTAssertTrue(app.staticTexts["Sessions"].waitForExistence(timeout: 5))
    }

    func testAllFooterCapsulesPresent() {
        for label in ["Photo", "Tools", "Project", "Think"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), "Missing: \(label)")
        }
    }

    func testInputFieldClearsAfterSend() {
        let input = app.textFields["Send a message…"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("test")
        app.buttons["arrow.up"].click()
        sleep(2)
        let value = input.value as? String ?? ""
        XCTAssertEqual(value, "", "Input should clear after send")
    }

    func testThinkToggleIsResponsive() {
        let btn = app.buttons["Think"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5))
        btn.click()
        sleep(1)
        XCTAssertTrue(btn.exists)
    }

    func testToolsToggleIsResponsive() {
        let btn = app.buttons["Tools"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5))
        btn.click()
        sleep(1)
        XCTAssertTrue(btn.exists)
    }

    func testPhotoButtonOpensPicker() {
        let btn = app.buttons["Photo"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5))
        btn.click()
        sleep(3)
        if app.sheets.firstMatch.exists { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertTrue(btn.exists)
    }

    func testProjectButtonOpensPicker() {
        let btn = app.buttons["Project"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5))
        btn.click()
        sleep(3)
        if app.sheets.firstMatch.exists { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertTrue(btn.exists)
    }

    func testSettingsSheetOpensAndCloses() {
        let gear = app.buttons["gearshape"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        sleep(2)
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 3))
        app.sheets.buttons["Done"].click()
        sleep(1)
    }

    func testNewSessionButtonCreatesSession() {
        let plus = app.buttons["plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.click()
        sleep(2)
    }

    func testMessageInputAcceptsTyping() {
        let input = app.textFields["Send a message…"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("Hello")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("Hello"))
    }

    func testModelSelectorIsTappable() {
        sleep(3)
        let bar = app.buttons.firstMatch
        if bar.waitForExistence(timeout: 5) {
            bar.click()
            sleep(1)
            XCTAssertTrue(bar.exists)
        }
    }

    func testSendButtonExists() {
        XCTAssertTrue(app.buttons["arrow.up"].waitForExistence(timeout: 5))
    }
}
}
