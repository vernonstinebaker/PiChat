import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!
    private var interruptionMonitor: NSObjectProtocol?

    private func waitForEither(_ queries: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if queries.contains(where: { $0.exists }) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return queries.contains(where: { $0.exists })
    }

    private func waitForCondition(timeout: TimeInterval, condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        interruptionMonitor = addUIInterruptionMonitor(withDescription: "System dialogs") { alert in
            let buttons = [
                "Don’t Allow",
                "Don't Allow",
                "OK",
                "Allow",
                "Continue"
            ]

            for title in buttons {
                let button = alert.buttons[title]
                if button.exists {
                    button.tap()
                    return true
                }
            }

            return false
        }
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchEnvironment["PICHAT_UI_TEST_MODE"] = "1"
        app.launchArguments.append("-ApplePersistenceIgnoreState")
        app.launch()
    }

    override func tearDown() {
        if let interruptionMonitor {
            removeUIInterruptionMonitor(interruptionMonitor)
            self.interruptionMonitor = nil
        }
        super.tearDown()
    }

    func testAppLaunchesWithSessionsSidebar() {
        XCTAssertTrue(app.staticTexts["Sessions"].waitForExistence(timeout: 5))
    }

    func testFooterControlsPresent() {
        XCTAssertTrue(app.buttons["chat.settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Project"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "Model Selector").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.viewMode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["chat.messageCount"].waitForExistence(timeout: 5))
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
        let settingsButton = app.buttons["chat.settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))

        settingsButton.click()

        XCTAssertTrue(app.staticTexts["Configuration"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["System Prompt"].exists)
        XCTAssertTrue(waitForEither([
            app.buttons["Settings"],
            app.buttons["Parameters"],
            app.staticTexts["Settings"],
            app.staticTexts["Parameters"]
        ], timeout: 2))

        settingsButton.click()
        XCTAssertFalse(app.staticTexts["Configuration"].waitForExistence(timeout: 2))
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
        let gear = app.buttons["chat.settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        XCTAssertTrue(app.staticTexts["Configuration"].waitForExistence(timeout: 5))
        gear.click()
        XCTAssertFalse(app.staticTexts["Configuration"].waitForExistence(timeout: 2))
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

    func testTimelineRunCanCollapseAndExpand() {
        let newSessionButton = app.buttons["plus"]
        XCTAssertTrue(newSessionButton.waitForExistence(timeout: 5))
        newSessionButton.click()

        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        input.click()
        input.typeText("collapse test")
        app.buttons["chat.send"].click()

        let runToggle = app.buttons["timeline.run.toggle"].firstMatch
        let promptContainers = app.descendants(matching: .any).matching(identifier: "timeline.run.prompt")
        XCTAssertTrue(runToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCondition(timeout: 5) { promptContainers.count > 0 })
        let initialPromptCount = promptContainers.count

        runToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 2) { promptContainers.count < initialPromptCount })

        runToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 5) { promptContainers.count >= initialPromptCount })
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
        XCTAssertTrue(waitForEither([
            app.staticTexts["Select Model"],
            app.tables.firstMatch,
            app.outlines.firstMatch,
            app.scrollViews.firstMatch
        ], timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
    }

    func testTimelineShowsPromptAndResponseTogether() {
        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        input.click()
        input.typeText("hello from ui test")
        app.buttons["chat.send"].click()

        XCTAssertTrue(app.staticTexts["Prompt"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["UI test response"].waitForExistence(timeout: 5))
    }

    func testViewModeToggleSwitchesToChatTranscript() {
        let input = app.textFields["chat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        input.click()
        input.typeText("toggle mode")
        app.buttons["chat.send"].click()

        let viewMode = app.buttons["chat.viewMode"]
        XCTAssertTrue(viewMode.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Prompt"].waitForExistence(timeout: 5))

        viewMode.click()
        XCTAssertTrue(app.staticTexts["toggle mode"].waitForExistence(timeout: 5))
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
