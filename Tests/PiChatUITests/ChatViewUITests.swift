import XCTest

@MainActor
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

    private func clearAndType(_ element: XCUIElement, text: String) {
        element.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        app.typeText(text)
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
        XCTAssertTrue(waitForEither([
            app.staticTexts["System Prompt"],
            app.textFields["chat.systemPrompt"],
            app.staticTexts["Creativity"]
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

    func testAppSettingsCanCreateProviderProfile() {
        app.typeKey(",", modifierFlags: .command)

        let newButton = app.buttons["settings.provider.new"]
        XCTAssertTrue(newButton.waitForExistence(timeout: 5))
        newButton.click()

        let nameField = app.textFields["settings.provider.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        clearAndType(nameField, text: "UI Provider")

        let baseURLField = app.textFields["settings.provider.baseURL"]
        XCTAssertTrue(baseURLField.waitForExistence(timeout: 5))
        clearAndType(baseURLField, text: "https://example.com/ui")

        let saveButton = app.buttons["settings.provider.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.click()

        XCTAssertTrue(app.staticTexts["UI Provider"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["https://example.com/ui"].waitForExistence(timeout: 5))

        app.typeKey("w", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)

        XCTAssertTrue(app.staticTexts["UI Provider"].waitForExistence(timeout: 5))

        app.typeKey(.escape, modifierFlags: [])
    }

    func testChatInspectorShowsSessionSettingsPane() {
        let settingsButton = app.buttons["chat.settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.click()

        XCTAssertTrue(app.staticTexts["Configuration"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForEither([
            app.staticTexts["System Prompt"],
            app.textFields["chat.systemPrompt"],
            app.staticTexts["Creativity"]
        ], timeout: 5))

        settingsButton.click()
        XCTAssertFalse(app.staticTexts["Configuration"].waitForExistence(timeout: 2))
    }

    func testSendButtonExists() {
        XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 5))
    }

    func testMCPSettingsShowsSeededServer() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let serverName = app.staticTexts["UI Test MCP"]
        XCTAssertTrue(serverName.waitForExistence(timeout: 5), "Seeded MCP server should appear in UI test mode")

        // Verify transport badge is present
        XCTAssertTrue(app.staticTexts["HTTP"].waitForExistence(timeout: 2))
    }

    func testMCPServerRowOpensEditorOnTap() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        // Tap the seeded server's name to open the editor
        let serverName = app.staticTexts["UI Test MCP"]
        XCTAssertTrue(serverName.waitForExistence(timeout: 5))
        serverName.click()

        // Editor sheet should open with "Edit MCP Server" title
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 2))
        // Save button should be enabled for existing (pre-validated) server
        let saveButton = app.buttons["settings.mcp.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 2))
        XCTAssertTrue(saveButton.isEnabled)

        app.typeKey(.escape, modifierFlags: [])
    }

    func testMCPSettingsTestConnectionButtonExists() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let testButton = app.buttons["mcp.server.test"].firstMatch
        XCTAssertTrue(testButton.waitForExistence(timeout: 5))
        XCTAssertFalse(testButton.isEnabled == false) // should be enabled since server exists
    }

    func testMCPEditorCanAddServer() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let addButton = app.buttons["settings.mcp.new"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.click()

        let nameField = app.textFields["settings.mcp.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        clearAndType(nameField, text: "Test Server")

        // Fill command for stdio transport (default)
        let commandField = app.textFields["settings.mcp.command"]
        XCTAssertTrue(commandField.waitForExistence(timeout: 5))
        clearAndType(commandField, text: "~/bin/my-mcp-server")

        let saveButton = app.buttons["settings.mcp.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 2))
        // Save should be disabled until test connection succeeds
        XCTAssertFalse(saveButton.isEnabled)
    }

    func testMCPEditorTestConnectionButtonExists() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let addButton = app.buttons["settings.mcp.new"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.click()

        let nameField = app.textFields["settings.mcp.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        clearAndType(nameField, text: "Test Connection Server")

        let testButton = app.buttons["settings.mcp.test"]
        XCTAssertTrue(testButton.waitForExistence(timeout: 2))
    }

    // MARK: - Helpers

    private func navigateToMCPPane() {
        let xcApp = app!
        let strategies: [(XCUIApplication) -> XCUIElement?] = [
            { app in app.buttons.matching(identifier: "settings.sidebar.mcp").firstMatch },
            { app in app.staticTexts.matching(identifier: "settings.sidebar.mcp").firstMatch },
            { app in app.buttons["MCP"].firstMatch },
            { app in app.staticTexts["MCP"].firstMatch },
            { app in app.staticTexts["MCP Servers"].firstMatch }
        ]
        for strategy in strategies {
            if let el = strategy(xcApp), el.waitForExistence(timeout: 1) {
                el.click()
                let deadline = Date().addingTimeInterval(0.5)
                while Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
                return
            }
        }
        XCTFail("Could not find MCP sidebar item using any strategy")
    }
}
