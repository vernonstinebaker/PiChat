import Foundation
@testable import PiChat
import XCTest

// MARK: - Workspace Context Tests

final class WorkspaceContextTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testContextBuilderIncludesKeyFiles() throws {
        // Create a mock project structure
        try "# My Project\n\nA test project.".write(
            to: tempDir.appendingPathComponent("README.md"),
            atomically: true,
            encoding: .utf8
        )
        try "let x = 42".write(to: tempDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        try "node_modules".write(to: tempDir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)

        let builder = WorkspaceContextBuilder(projectURL: tempDir)
        let context = try builder.build()

        XCTAssertTrue(context.contains("README.md"), "Context should mention README")
        XCTAssertTrue(context.contains("main.swift"), "Context should mention Swift files")
    }

    func testContextBuilderRespectsGitignore() throws {
        // Create .gitignore and a file that should be ignored
        try "ignored.txt".write(to: tempDir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "visible.txt".write(to: tempDir.appendingPathComponent("visible.txt"), atomically: true, encoding: .utf8)
        try "should be ignored".write(
            to: tempDir.appendingPathComponent("ignored.txt"),
            atomically: true,
            encoding: .utf8
        )

        let builder = WorkspaceContextBuilder(projectURL: tempDir)
        let context = try builder.build()

        XCTAssertTrue(context.contains("visible.txt"), "Visible file should be included")
        XCTAssertFalse(context.contains("ignored.txt"), "Ignored file should be excluded")
    }

    func testContextBuilderRespectsTokenBudget() throws {
        // Create a very large file
        let largeContent = String(repeating: "x", count: 10000)
        try largeContent.write(to: tempDir.appendingPathComponent("huge.txt"), atomically: true, encoding: .utf8)

        let builder = WorkspaceContextBuilder(projectURL: tempDir, maxTokens: 100)
        let context = try builder.build()

        // ~4 chars per token, so 100 tokens = ~400 chars
        XCTAssertLessThanOrEqual(context.count, 500, "Context should be truncated to fit token budget")
    }

    func testContextBuilderHandlesMissingDirectory() {
        let missingDir = URL(fileURLWithPath: "/nonexistent/path")
        let builder = WorkspaceContextBuilder(projectURL: missingDir)

        XCTAssertThrowsError(try builder.build()) { error in
            XCTAssertTrue(error is WorkspaceContextError)
        }
    }

    func testContextBuilderEmptyProject() throws {
        let builder = WorkspaceContextBuilder(projectURL: tempDir)
        let context = try builder.build()

        XCTAssertTrue(context.contains("No relevant files"), "Empty project should yield minimal context")
    }
}
