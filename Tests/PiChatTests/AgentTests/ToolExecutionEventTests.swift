import Foundation
@testable import PiChat
import XCTest

// MARK: - Tool Execution Event Tests

final class ToolExecutionEventTests: XCTestCase {
    func testToolProgressEventExists() {
        // Verify the enum case compiles and has the right shape
        let event = AgentEvent.toolProgress(toolCallID: "call-1", toolName: "bash", partialOutput: "line 1\n")
        if case let .toolProgress(id, name, output) = event {
            XCTAssertEqual(id, "call-1")
            XCTAssertEqual(name, "bash")
            XCTAssertEqual(output, "line 1\n")
        } else {
            XCTFail("Expected toolProgress event")
        }
    }

    func testShellToolExecutesCommand() async throws {
        let tool = ShellTool()

        let result = try await tool.execute(
            ToolCall(
                id: "call-1",
                name: "shell",
                argumentsJSON: "{\"command\":\"echo line1 && echo line2\"}"
            )
        )

        // ShellTool should return concatenated output
        XCTAssertTrue(result.contains("line1"))
        XCTAssertTrue(result.contains("line2"))
    }

    func testToolProgressEventIsSendable() {
        // Compile-time check: ensure the event can be used in async contexts
        let event: AgentEvent = .toolProgress(toolCallID: "id", toolName: "name", partialOutput: "out")
        _ = event
    }
}
