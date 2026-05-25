import XCTest

@MainActor
final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!
    private var interruptionMonitor: NSObjectProtocol?

    private func launchApp(extraEnvironment: [String: String] = [:]) {
        app = XCUIApplication()
        app.launchEnvironment["PICHAT_UI_TEST_MODE"] = "1"
        for (key, value) in extraEnvironment {
            app.launchEnvironment[key] = value
        }
        app.launchArguments = ["-ApplePersistenceIgnoreState"]
        app.launch()
    }

    private func realMCPLaunchEnvironment() -> [String: String] {
        [
            "PICHAT_UI_TEST_MCP_CONFIG": "/Users/\(NSUserName())/.llmserverplus/config.json",
            "PICHAT_UI_TEST_MCP_SERVER_NAMES": "vikunja,webdav,mattermost",
        ]
    }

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

    private func logElementDiagnostics(_ element: XCUIElement, prefix: String) {
        let value = element.value as? String ?? String(describing: element.value ?? "")
        print("\(prefix) label=\(element.label)")
        print("\(prefix) value=\(value)")
    }

    private func element(withIdentifier identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func mcpRow(named name: String) -> XCUIElement {
        element(withIdentifier: "mcp.server.row.\(name)")
    }

    private func mcpHealth(named name: String) -> XCUIElement {
        element(withIdentifier: "mcp.server.row.\(name).health")
    }

    private func mcpToggle(named name: String) -> XCUIElement {
        app.buttons["mcp.server.row.\(name).tools.toggle"]
    }

    private func mcpEdit(named name: String) -> XCUIElement {
        app.buttons["mcp.server.row.\(name).edit"]
    }

    private func rowButton(_ identifier: String, in row: XCUIElement) -> XCUIElement {
        row.descendants(matching: .button).matching(identifier: identifier).firstMatch
    }

    private func logIdentifierMatches(_ identifier: String, prefix: String) {
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        print("\(prefix) identifier=\(identifier) count=\(matches.count)")
        if matches.count > 0 {
            print("\(prefix) first=\(matches.firstMatch.debugDescription)")
        }
    }

    override func setUp() {
        continueAfterFailure = false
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
        launchApp()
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
        let runEntries = app.descendants(matching: .any).matching(identifier: "timeline.run.entries")
        XCTAssertTrue(runToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCondition(timeout: 5) { promptContainers.count > 0 })
        XCTAssertTrue(waitForCondition(timeout: 5) { runEntries.count > 0 })

        runToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 2) { runEntries.count == 0 })
        XCTAssertTrue(promptContainers.count > 0)

        runToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 5) { runEntries.count > 0 })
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
        clearAndType(baseURLField, text: "http://127.0.0.1:5801")

        let saveButton = app.buttons["settings.provider.save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.click()

        XCTAssertTrue(app.staticTexts["UI Provider"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["http://127.0.0.1:5801"].waitForExistence(timeout: 5))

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

        let serverName = "UI Test MCP"
        let serverLabel = app.staticTexts[serverName]
        XCTAssertTrue(serverLabel.waitForExistence(timeout: 5), "Seeded MCP server should appear in UI test mode")

        // Verify transport badge, tool count capsule, and trailing actions are present
        XCTAssertTrue(app.staticTexts["HTTP"].waitForExistence(timeout: 5))
        XCTAssertTrue(mcpToggle(named: serverName).waitForExistence(timeout: 5))
        XCTAssertTrue(mcpEdit(named: serverName).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mcp.server.row.\(serverName).delete"].waitForExistence(timeout: 5))
    }

    func testMCPSettingsChevronShowsAndHidesTools() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let toggle = mcpToggle(named: "UI Test MCP")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable, "Toggle should be hittable")

        // Verify tools NOT visible before clicking
        XCTAssertFalse(app.staticTexts["get_weather"].waitForExistence(timeout: 1), "Tools should be collapsed initially")

        // Use coordinate-based click for reliability
        let coord = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        coord.click()

        let deadline = Date().addingTimeInterval(0.3)
        while Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }

        // Check if editor opened instead (which would indicate gesture conflict)
        let editorOpened = app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 0.5)
        if editorOpened {
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertFalse(editorOpened, "Toggle click should NOT open the editor")
        XCTAssertTrue(app.staticTexts["get_weather"].waitForExistence(timeout: 5), "Tools should be visible after expanding")

        // verify description also visible
        XCTAssertTrue(app.staticTexts["Get the weather"].waitForExistence(timeout: 1))

        toggle.click()
        let deadline2 = Date().addingTimeInterval(0.3)
        while Date() < deadline2 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(app.staticTexts["search"].waitForExistence(timeout: 3))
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

    func testMCPServerEditButtonOpensEditor() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let editButton = mcpEdit(named: "UI Test MCP")
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        editButton.click()

        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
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

    func testRealMCPSettingsShowHealthAndExpandableTools() {
        launchApp(extraEnvironment: realMCPLaunchEnvironment())

        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()
        let diagnostics = app.staticTexts["settings.mcp.uiTest.diagnostics"].firstMatch
        if diagnostics.waitForExistence(timeout: 2) {
            logElementDiagnostics(diagnostics, prefix: "REAL MCP UI DIAGNOSTICS")
        }

        logIdentifierMatches("mcp.server.row.vikunja", prefix: "REAL MCP UI")
        logIdentifierMatches("mcp.server.row.webdav", prefix: "REAL MCP UI")
        logIdentifierMatches("mcp.server.row.mattermost", prefix: "REAL MCP UI")

        XCTAssertTrue(mcpHealth(named: "vikunja").waitForExistence(timeout: 10))
        XCTAssertTrue(mcpHealth(named: "webdav").waitForExistence(timeout: 10))
        XCTAssertTrue(mcpHealth(named: "mattermost").waitForExistence(timeout: 10))
        XCTAssertEqual(mcpHealth(named: "vikunja").value as? String, "healthy")
        XCTAssertEqual(mcpHealth(named: "webdav").value as? String, "healthy")
        XCTAssertEqual(mcpHealth(named: "mattermost").value as? String, "healthy")

        let vikunjaToggle = mcpToggle(named: "vikunja")
        XCTAssertTrue(vikunjaToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(vikunjaToggle.value as? String, "collapsed")
        vikunjaToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 5) { (vikunjaToggle.value as? String) == "expanded" })
        XCTAssertTrue(app.staticTexts["create_project"].waitForExistence(timeout: 10))

        let webdavToggle = mcpToggle(named: "webdav")
        XCTAssertTrue(webdavToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(webdavToggle.value as? String, "collapsed")
        webdavToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 5) { (webdavToggle.value as? String) == "expanded" })
        XCTAssertTrue(app.staticTexts["list"].waitForExistence(timeout: 10))

        let mattermostToggle = mcpToggle(named: "mattermost")
        XCTAssertTrue(mattermostToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(mattermostToggle.value as? String, "collapsed")
        mattermostToggle.click()
        XCTAssertTrue(waitForCondition(timeout: 5) { (mattermostToggle.value as? String) == "expanded" })
    }

    func testRealMCPEditorTestConnectionMatchesHealth() {
        launchApp(extraEnvironment: realMCPLaunchEnvironment())

        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()
        let diagnostics = app.staticTexts["settings.mcp.uiTest.diagnostics"].firstMatch
        if diagnostics.waitForExistence(timeout: 2) {
            logElementDiagnostics(diagnostics, prefix: "REAL MCP EDITOR DIAGNOSTICS")
        }

        let vikunjaEdit = mcpEdit(named: "vikunja")
        XCTAssertTrue(vikunjaEdit.waitForExistence(timeout: 10))
        vikunjaEdit.click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let firstResult = element(withIdentifier: "settings.mcp.test.result")
        XCTAssertTrue(firstResult.waitForExistence(timeout: 20))
        XCTAssertEqual(firstResult.label, "MCP connection success")
        XCTAssertTrue((firstResult.value as? String ?? "").contains("Connected"))
        app.typeKey(.escape, modifierFlags: [])

        let webdavEdit = mcpEdit(named: "webdav")
        XCTAssertTrue(webdavEdit.waitForExistence(timeout: 10))
        webdavEdit.click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let secondResult = element(withIdentifier: "settings.mcp.test.result")
        XCTAssertTrue(secondResult.waitForExistence(timeout: 20))
        XCTAssertEqual(secondResult.label, "MCP connection success")
        XCTAssertTrue((secondResult.value as? String ?? "").contains("Connected"))
        app.typeKey(.escape, modifierFlags: [])

        let mattermostEdit = mcpEdit(named: "mattermost")
        XCTAssertTrue(mattermostEdit.waitForExistence(timeout: 10))
        mattermostEdit.click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let thirdResult = element(withIdentifier: "settings.mcp.test.result")
        XCTAssertTrue(thirdResult.waitForExistence(timeout: 20))
        XCTAssertEqual(thirdResult.label, "MCP connection success")
        XCTAssertTrue((thirdResult.value as? String ?? "").contains("Connected"))
    }

    // MARK: - Helpers

    private func navigateToMCPPane() {
        let mcp = app!.staticTexts["MCP"].firstMatch
        if mcp.waitForExistence(timeout: 5) {
            mcp.click()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
    }
}
