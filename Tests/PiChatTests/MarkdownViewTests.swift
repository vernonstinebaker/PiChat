import PiChat
import Testing
import Textual

@Suite("MarkdownView integration")
@MainActor
struct MarkdownViewTests {
    @Test
    func `textual parser handles plain text`() throws {
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: "Hello, world!")
        #expect(result.characters.count > 0)
    }

    @Test
    func `textual parser handles markdown table`() throws {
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

    @Test
    func `textual parser handles inline formatting`() throws {
        let input = "**bold** *italic* `code` [link](https://example.com)"
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test
    func `textual parser handles fenced code block`() throws {
        let input = """
        ```swift
        let x = 42
        ```
        """
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test
    func `textual parser handles headings and lists`() throws {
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

    @Test
    func `textual parser handles empty input`() throws {
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: "")
        #expect(result.characters.isEmpty)
    }

    @Test
    func `textual parser handles streaming-unsafe partial table`() throws {
        let input = "| Name | Score |\n| Alice"
        let parser = AttributedStringMarkdownParser(baseURL: nil)
        let result = try parser.attributedString(for: input)
        #expect(result.characters.count > 0)
    }

    @Test
    func `textual parser handles mixed content`() throws {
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
