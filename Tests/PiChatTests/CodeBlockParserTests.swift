import Foundation
import Testing
@testable import PIChat

struct CodeBlockParserTests {
    @Test
    func testDetectsFencedCodeBlock() {
        let input = """
        Here is some code:
        ```
        let x = 42
        print(x)
        ```
        That was swift.
        """
        let result = CodeBlockParser.parse(input)
        #expect(result.blocks.count == 3)
        #expect(result.blocks[0].kind == .text)
        #expect(result.blocks[1].kind == .code(""))
        #expect(result.blocks[1].content.contains("let x = 42"))
        #expect(result.blocks[2].kind == .text)
    }

    @Test
    func testDetectsLanguageHint() {
        let input = """
        ```swift
        let x = 42
        ```
        """
        let result = CodeBlockParser.parse(input)
        #expect(result.blocks.count == 1)
        #expect(result.blocks[0].kind == .code("swift"))
    }

    @Test
    func testMultipleCodeBlocks() {
        let input = """
        ```swift
        let a = 1
        ```
        Text between
        ```python
        print("hello")
        ```
        """
        let result = CodeBlockParser.parse(input)
        #expect(result.blocks.count == 3)
        #expect(result.blocks[0].kind == .code("swift"))
        #expect(result.blocks[1].kind == .text)
        #expect(result.blocks[2].kind == .code("python"))
    }

    @Test
    func testInlineCode() {
        let input = "Use `let x = 42` to declare a constant."
        let result = CodeBlockParser.parse(input)
        #expect(result.blocks.count == 3)
        #expect(result.blocks[1].kind == .inlineCode)
        #expect(result.blocks[1].content == "let x = 42")
    }

    @Test
    func testNoCodeBlocks() {
        let input = "Plain text without any code."
        let result = CodeBlockParser.parse(input)
        #expect(result.blocks.count == 1)
        #expect(result.blocks[0].kind == .text)
        #expect(result.blocks[0].content == input)
    }

    @Test
    func testEmptyInput() {
        let result = CodeBlockParser.parse("")
        #expect(result.blocks.isEmpty)
    }
}
