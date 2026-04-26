import XCTest

final class ChatViewUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAppLaunchesWithDefaultSession() {
        let sidebar = app.splitGroups.firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "Sidebar should appear")
        XCTAssertTrue(app.staticTexts["Sessions"].exists, "Sessions header should appear")
    }

    func testMessageInputExists() {
        let inputField = app.textFields.firstMatch
        XCTAssertTrue(inputField.exists, "Message input field should exist")
    }

    func testSendButtonExists() {
        let sendButton = app.buttons.element(boundBy: 1)
        XCTAssertTrue(sendButton.exists, "Send button should exist")
    }

    func testModelSelectorBarExists() {
        let modelBar = app.buttons.firstMatch
        XCTAssertTrue(modelBar.exists, "Model selector bar should exist")
    }

    func testTypingInInputField() {
        let inputField = app.textFields.firstMatch
        XCTAssertTrue(inputField.exists)
        inputField.click()
        inputField.typeText("Hello")
        XCTAssertEqual(inputField.value as? String, "Hello")
    }
}
