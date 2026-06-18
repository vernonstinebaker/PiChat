import XCTest

@MainActor
final class RealMCPUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["PICHAT_UI_TEST_MODE"] = "1"
        app.launchEnvironment["PICHAT_UI_TEST_MCP_CONFIG"] = NSString(string: "~/.llmserverplus/config.json")
            .expandingTildeInPath
        app.launchEnvironment["PICHAT_UI_TEST_MCP_SERVER_NAMES"] = "vikunja,webdav,mattermost"
        app.launchArguments.append("-ApplePersistenceIgnoreState")
        app.launch()
    }

    func testRealMCPServersRenderHealthAndTools() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        let vikunjaHealth = health(named: "vikunja")
        XCTAssertTrue(vikunjaHealth.waitForExistence(timeout: 10))
        XCTAssertEqual(vikunjaHealth.value as? String, "healthy")

        let webdavHealth = health(named: "webdav")
        XCTAssertTrue(webdavHealth.waitForExistence(timeout: 10))
        XCTAssertEqual(webdavHealth.value as? String, "healthy")

        let mattermostHealth = health(named: "mattermost")
        XCTAssertTrue(mattermostHealth.waitForExistence(timeout: 10))
        XCTAssertEqual(mattermostHealth.value as? String, "healthy")

        let vikunjaToggle = toggle(named: "vikunja")
        XCTAssertTrue(vikunjaToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(vikunjaToggle.value as? String, "collapsed")
        vikunjaToggle.click()
        XCTAssertEqual(vikunjaToggle.value as? String, "expanded")

        XCTAssertTrue(app.staticTexts["create_project"].waitForExistence(timeout: 10))

        let webdavToggle = toggle(named: "webdav")
        XCTAssertTrue(webdavToggle.waitForExistence(timeout: 5))
        webdavToggle.click()
        XCTAssertTrue(app.staticTexts["list"].waitForExistence(timeout: 10))

        let mattermostToggle = toggle(named: "mattermost")
        XCTAssertTrue(mattermostToggle.waitForExistence(timeout: 5))
        mattermostToggle.click()
        XCTAssertTrue((mattermostToggle.value as? String) == "expanded")
    }

    func testEditorsCanValidateAllReferenceServers() {
        app.typeKey(",", modifierFlags: .command)
        navigateToMCPPane()

        editButton(named: "vikunja").click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let firstResult = resultElement()
        XCTAssertTrue(firstResult.waitForExistence(timeout: 20))
        XCTAssertEqual(firstResult.label, "MCP connection success")
        XCTAssertTrue((firstResult.value as? String ?? firstResult.label).contains("Connected"))
        app.typeKey(.escape, modifierFlags: [])

        editButton(named: "webdav").click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let secondResult = resultElement()
        XCTAssertTrue(secondResult.waitForExistence(timeout: 20))
        XCTAssertEqual(secondResult.label, "MCP connection success")
        XCTAssertTrue((secondResult.value as? String ?? secondResult.label).contains("Connected"))
        app.typeKey(.escape, modifierFlags: [])

        editButton(named: "mattermost").click()
        XCTAssertTrue(app.staticTexts["Edit MCP Server"].waitForExistence(timeout: 5))
        app.buttons["settings.mcp.test"].click()
        let thirdResult = resultElement()
        XCTAssertTrue(thirdResult.waitForExistence(timeout: 20))
        XCTAssertEqual(thirdResult.label, "MCP connection success")
        XCTAssertTrue((thirdResult.value as? String ?? thirdResult.label).contains("Connected"))
    }

    private func row(named name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mcp.server.row.\(name)").firstMatch
    }

    private func health(named name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mcp.server.row.\(name).health").firstMatch
    }

    private func toggle(named name: String) -> XCUIElement {
        app.buttons["mcp.server.row.\(name).tools.toggle"]
    }

    private func editButton(named name: String) -> XCUIElement {
        app.buttons["mcp.server.row.\(name).edit"]
    }

    private func resultElement() -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "settings.mcp.test.result").firstMatch
    }

    private func navigateToMCPPane() {
        let mcp = app.staticTexts["MCP"].firstMatch
        XCTAssertTrue(mcp.waitForExistence(timeout: 5))
        mcp.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }
}
