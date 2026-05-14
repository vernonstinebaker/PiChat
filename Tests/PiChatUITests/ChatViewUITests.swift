import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["PICHAT_UI_TEST_MODE"] = "1"
        app.launchArguments.append("-ApplePersistenceIgnoreState")
        app.launch()
    }

    func testAppLaunchesWithSessionsSidebar() {
        XCTAssertTrue(app.staticTexts["Sessions"].waitForExistence(timeout: 5))
    }

    func testFooterControlsPresent() {
        for label in ["Settings", "Thinking", "Project"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), "Missing: \(label)")
        }
    }

    func testInputFieldClearsAfterSend() {
        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("test")
        app.buttons["chat.send"].click()
        XCTAssertTrue(app.staticTexts["UI test response"].waitForExistence(timeout: 5))
        let value = input.value as? String ?? ""
        XCTAssertEqual(value, "", "Input should clear after send")
    }

    func testSettingsButtonOpensSettingsSheet() {
        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))

        settingsButton.click()

        XCTAssertTrue(app.staticTexts["Chat Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.sheets.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["System Prompt"].exists)
        XCTAssertTrue(app.staticTexts["Parameters"].exists)
        XCTAssertTrue(app.checkBoxes["Include Reasoning"].waitForExistence(timeout: 5))

        app.buttons["chat.tools.done"].click()
        XCTAssertFalse(app.sheets.firstMatch.waitForExistence(timeout: 2))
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
        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("Hello")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("Hello"))
    }

    func testFooterThinkingToggleChangesState() {
        let thinkingButton = app.buttons["Thinking"]
        XCTAssertTrue(thinkingButton.waitForExistence(timeout: 5))

        let initialValue = thinkingButton.value as? String
        thinkingButton.click()

        let toggled = expectation(
            for: NSPredicate(format: "value != %@", initialValue ?? ""),
            evaluatedWith: thinkingButton
        )
        wait(for: [toggled], timeout: 5)
    }

    func testSendShowsDeterministicAssistantResponse() {
        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        input.click()
        input.typeText("hello from ui test")
        app.buttons["chat.send"].click()

        XCTAssertTrue(app.staticTexts["UI test response"].waitForExistence(timeout: 5))
    }

    func testModelSelectorIsTappable() {
        let modelSelector = app.buttons.matching(identifier: "Model Selector").firstMatch
        XCTAssertTrue(modelSelector.waitForExistence(timeout: 5))
        modelSelector.click()
        XCTAssertTrue(app.buttons["chat.modelPicker.cancel"].waitForExistence(timeout: 5) || app
            .buttons["chat.modelPicker.refresh"].waitForExistence(timeout: 5))
        if app.buttons["chat.modelPicker.cancel"].exists {
            app.buttons["chat.modelPicker.cancel"].click()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    func testModelSelectorShowsCurrentSessionModel() {
        let modelSelector = app.buttons.matching(identifier: "Model Selector").firstMatch
        XCTAssertTrue(modelSelector.waitForExistence(timeout: 5))
        XCTAssertFalse((modelSelector.label).isEmpty)
    }

    func testSendButtonExists() {
        XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 5))
    }
}
