@testable import PIChat
import Testing

struct ToolTypeTests {
    @Test func toolEffectsDefaultEmpty() {
        let effects = ToolEffects()
        #expect(effects.rawValue == 0)
        #expect(effects.isEmpty)
    }

    @Test func toolEffectsReadOnly() {
        let effects: ToolEffects = [.read]
        #expect(effects.contains(.read))
        #expect(!effects.contains(.write))
        #expect(!effects.contains(.network))
        #expect(!effects.contains(.process))
    }

    @Test func toolEffectsWriteOnly() {
        let effects: ToolEffects = [.write]
        #expect(effects.contains(.write))
        #expect(!effects.contains(.read))
    }

    @Test func toolEffectsNetworkOnly() {
        let effects: ToolEffects = [.network]
        #expect(effects.contains(.network))
        #expect(!effects.contains(.process))
    }

    @Test func toolEffectsProcessOnly() {
        let effects: ToolEffects = [.process]
        #expect(effects.contains(.process))
        #expect(!effects.contains(.read))
    }

    @Test func toolEffectsUnion() {
        let effects: ToolEffects = [.read, .write]
        #expect(effects.contains(.read))
        #expect(effects.contains(.write))
    }

    @Test func toolEffectsReadParallelSafe() {
        let effects: ToolEffects = [.read]
        #expect(effects.parallelSafe)
    }

    @Test func toolEffectsWriteNotParallelSafe() {
        let effects: ToolEffects = [.write]
        #expect(!effects.parallelSafe)
    }

    @Test func toolEffectsProcessNotParallelSafe() {
        let effects: ToolEffects = [.process]
        #expect(!effects.parallelSafe)
    }

    @Test func toolEffectsNetworkParallelSafe() {
        let effects: ToolEffects = [.network]
        #expect(effects.parallelSafe)
    }

    @Test func toolEffectsReadAndReadCompatible() {
        let a: ToolEffects = [.read]
        let b: ToolEffects = [.read]
        #expect(a.compatible(with: b))
    }

    @Test func toolEffectsReadAndWriteNotCompatible() {
        let a: ToolEffects = [.read]
        let b: ToolEffects = [.write]
        #expect(!a.compatible(with: b))
    }

    @Test func toolEffectsWriteAndWriteNotCompatible() {
        let a: ToolEffects = [.write]
        let b: ToolEffects = [.write]
        #expect(!a.compatible(with: b))
    }

    @Test func toolEffectsEmptyNotParallelSafe() {
        let effects = ToolEffects()
        #expect(!effects.parallelSafe)
    }

    @Test func toolEffectsAllCasesDistinct() {
        let all: ToolEffects = [.read, .write, .network, .process]
        #expect(all.rawValue == 0b1111)
    }

    @Test func toolCallBlockInitialization() {
        let tc = ToolCallBlock(id: "c1", name: "test", arguments: ["key": .string("val")])
        #expect(tc.id == "c1")
        #expect(tc.name == "test")
        #expect(tc.arguments["key"] == .string("val"))
    }

    @Test func toolCallBlockEmptyArguments() {
        let tc = ToolCallBlock(id: "c1", name: "test", arguments: [:])
        #expect(tc.arguments.isEmpty)
    }

    @Test func toolCallBlockEquality() {
        let a = ToolCallBlock(id: "c1", name: "test", arguments: ["k": .string("v")])
        let b = ToolCallBlock(id: "c1", name: "test", arguments: ["k": .string("v")])
        let c = ToolCallBlock(id: "c2", name: "test", arguments: ["k": .string("v")])
        #expect(a == b)
        #expect(a != c)
    }

    @Test func toolDefinitionCreation() {
        let def = ToolDefinition(
            name: "read",
            description: "Read a file",
            inputSchema: ["type": .string("object")]
        )
        #expect(def.name == "read")
        #expect(def.description == "Read a file")
        #expect(def.inputSchema["type"] == .string("object"))
    }

    @Test func toolDefinitionEmptySchema() {
        let def = ToolDefinition(name: "noop", description: "Does nothing")
        #expect(def.inputSchema.isEmpty)
    }

    @Test func toolCallCreation() {
        let tc = ToolCall(id: "c1", name: "test", argumentsJSON: "{}")
        #expect(tc.id == "c1")
        #expect(tc.name == "test")
        #expect(tc.argumentsJSON == "{}")
    }
}
