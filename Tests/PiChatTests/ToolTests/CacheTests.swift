import Foundation
@testable import PiChat
import Testing

struct CacheTests {
    @Test func `cache miss`() async {
        let cache = ToolOutputCache()
        let result = await cache.get(key: "test")
        #expect(result == nil)
    }

    @Test func `cache hit`() async {
        let cache = ToolOutputCache()
        let output = ToolOutput(content: "result", isError: false)
        await cache.set(key: "test", output: output)

        let cached = await cache.get(key: "test")
        #expect(cached != nil)
        #expect(cached?.content == "result")
        #expect(cached?.isError == false)
    }

    @Test func `cache overwrite`() async {
        let cache = ToolOutputCache()
        let first = ToolOutput(content: "first", isError: false)
        let second = ToolOutput(content: "second", isError: false)

        await cache.set(key: "test", output: first)
        await cache.set(key: "test", output: second)

        let cached = await cache.get(key: "test")
        #expect(cached?.content == "second")
    }

    @Test func `cache eviction`() async {
        let cache = ToolOutputCache(maxEntries: 2)
        for i in 0 ..< 5 {
            await cache.set(key: "key\(i)", output: ToolOutput(content: "\(i)", isError: false))
        }
        let evicted = await cache.get(key: "key0")
        #expect(evicted == nil)

        let kept = await cache.get(key: "key4")
        #expect(kept?.content == "4")
    }

    @Test func `cache clear`() async {
        let cache = ToolOutputCache()
        await cache.set(key: "a", output: ToolOutput(content: "a", isError: false))
        await cache.clear()
        let result = await cache.get(key: "a")
        #expect(result == nil)
    }

    @Test func `tool output properties`() {
        let output = ToolOutput(content: "hello", isError: false)
        #expect(output.content == "hello")
        #expect(output.isError == false)
    }

    @Test func `tool output error`() {
        let output = ToolOutput(content: "error msg", isError: true)
        #expect(output.isError == true)
    }

    @Test func `tool output equality`() {
        let a = ToolOutput(content: "a", isError: false)
        let b = ToolOutput(content: "a", isError: false)
        let c = ToolOutput(content: "b", isError: false)
        #expect(a == b)
        #expect(a != c)
    }
}
