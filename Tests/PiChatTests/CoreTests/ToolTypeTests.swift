@testable import PiChat
import Testing

struct ToolTypeTests {
    @Test func `tool effects default empty`() {
        let effects = ToolEffects()
        #expect(effects.rawValue == 0)
        #expect(effects.isEmpty)
    }

    @Test func `tool effects read only`() {
        let effects: ToolEffects = [.read]
        #expect(effects.contains(.read))
        #expect(!effects.contains(.write))
        #expect(!effects.contains(.network))
        #expect(!effects.contains(.process))
    }

    @Test func `tool effects write only`() {
        let effects: ToolEffects = [.write]
        #expect(effects.contains(.write))
        #expect(!effects.contains(.read))
    }

    @Test func `tool effects network only`() {
        let effects: ToolEffects = [.network]
        #expect(effects.contains(.network))
        #expect(!effects.contains(.process))
    }

    @Test func `tool effects process only`() {
        let effects: ToolEffects = [.process]
        #expect(effects.contains(.process))
        #expect(!effects.contains(.read))
    }

    @Test func `tool effects union`() {
        let effects: ToolEffects = [.read, .write]
        #expect(effects.contains(.read))
        #expect(effects.contains(.write))
    }

    @Test func `tool effects read parallel safe`() {
        let effects: ToolEffects = [.read]
        #expect(effects.parallelSafe)
    }

    @Test func `tool effects write not parallel safe`() {
        let effects: ToolEffects = [.write]
        #expect(!effects.parallelSafe)
    }

    @Test func `tool effects process not parallel safe`() {
        let effects: ToolEffects = [.process]
        #expect(!effects.parallelSafe)
    }

    @Test func `tool effects network parallel safe`() {
        let effects: ToolEffects = [.network]
        #expect(effects.parallelSafe)
    }

    @Test func `tool effects read and read compatible`() {
        let a: ToolEffects = [.read]
        let b: ToolEffects = [.read]
        #expect(a.compatible(with: b))
    }

    @Test func `tool effects read and write not compatible`() {
        let a: ToolEffects = [.read]
        let b: ToolEffects = [.write]
        #expect(!a.compatible(with: b))
    }

    @Test func `tool effects write and write not compatible`() {
        let a: ToolEffects = [.write]
        let b: ToolEffects = [.write]
        #expect(!a.compatible(with: b))
    }

    @Test func `tool effects empty not parallel safe`() {
        let effects = ToolEffects()
        #expect(!effects.parallelSafe)
    }

    @Test func `tool effects all cases distinct`() {
        let all: ToolEffects = [.read, .write, .network, .process]
        #expect(all.rawValue == 0b1111)
    }

    @Test func `tool call block initialization`() {
        let tc = ToolCallBlock(id: "c1", name: "test", arguments: ["key": .string("val")])
        #expect(tc.id == "c1")
        #expect(tc.name == "test")
        #expect(tc.arguments["key"] == .string("val"))
    }

    @Test func `tool call block empty arguments`() {
        let tc = ToolCallBlock(id: "c1", name: "test", arguments: [:])
        #expect(tc.arguments.isEmpty)
    }

    @Test func `tool call block equality`() {
        let a = ToolCallBlock(id: "c1", name: "test", arguments: ["k": .string("v")])
        let b = ToolCallBlock(id: "c1", name: "test", arguments: ["k": .string("v")])
        let c = ToolCallBlock(id: "c2", name: "test", arguments: ["k": .string("v")])
        #expect(a == b)
        #expect(a != c)
    }

    @Test func `tool definition creation`() {
        let def = ToolDefinition(
            name: "read",
            description: "Read a file",
            inputSchema: ["type": .string("object")]
        )
        #expect(def.name == "read")
        #expect(def.description == "Read a file")
        #expect(def.inputSchema["type"] == .string("object"))
    }

    @Test func `tool definition empty schema`() {
        let def = ToolDefinition(name: "noop", description: "Does nothing")
        #expect(def.inputSchema.isEmpty)
    }

    @Test func `tool call creation`() {
        let tc = ToolCall(id: "c1", name: "test", argumentsJSON: "{}")
        #expect(tc.id == "c1")
        #expect(tc.name == "test")
        #expect(tc.argumentsJSON == "{}")
    }
}
