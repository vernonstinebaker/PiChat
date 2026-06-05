import PIChat
import Testing
import Textual

@Suite("MarkdownView integration")
@MainActor
struct MarkdownViewTests {
    @Test("textual parser handles plain text")
    func plainText() throws {
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: "Hello, world!")
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles markdown table")
    func markdownTable() throws {
        let input = """
        | Name | Score |
        | ---- | ----- |
        | Alice | 42 |
        | Bob | 17 |
        """
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles inline formatting")
    func inlineFormatting() throws {
        let input = "**bold** *italic* `code` [link](https://example.com)"
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles fenced code block")
    func fencedCodeBlock() throws {
        let input = """
        ```swift
        let x = 42
        ```
        """
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles headings and lists")
    func headingsAndLists() throws {
        let input = """
        # Heading

        - item 1
        - item 2
        - item 3
        """
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles empty input")
    func emptyInput() throws {
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: "")
        #expect(result.characters.isEmpty)
    }

    @Test("textual parser handles streaming-unsafe partial table")
    func partialTable() throws {
        let input = "| Name | Score |\n| Alice"
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test("textual parser handles mixed content")
    func mixedContent() throws {
        let input = """
        Here's a table:

        | Col A | Col B |
        | ----- | ----- |
        | 1     | 2     |

        And some **bold** text with `code`.
        """
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }
}
