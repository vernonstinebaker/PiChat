import Foundation
@testable import PiChat
import Testing

struct ModelScaffoldingTests {
    @Test func `classification matrix`() {
        let cases: [(String, ModelScaffolding.Guidance)] = [
            ("mlx-community/Qwen3.8-27B-4bit", .guided),
            ("lmstudio-community/Phi-4-mini-reasoning-MLX-4bit", .guided),
            ("Openrouter/anthropic/claude-sonnet-4.6", .descriptive),
            ("Openrouter/x-ai/grok-4.3", .descriptive),
            ("z.AI/glm-5.1", .descriptive),
            ("OpenCode Go/minimax-m3", .descriptive),
            ("OpenCode Go/deepseek-v4-pro", .descriptive),
            ("Openrouter/moonshotai/kimi-k2.6", .descriptive),
            ("Xiaomi MiMo/mimo-v2.5-pro", .descriptive),
            ("foo/bar-unknown", .guided)
        ]
        for (modelID, expected) in cases {
            #expect(ModelScaffolding.detect(for: modelID).guidance == expected, "\(modelID)")
        }
    }

    @Test func `guided values are pinned`() {
        let scaffolding = ModelScaffolding.detect(for: "mlx-community/Qwen3.8-27B-4bit")

        #expect(scaffolding.guidance == .guided)
        #expect(scaffolding.promptAddendum.hasPrefix("Guidance for this model:"))
        #expect(scaffolding.promptAddendum.split(whereSeparator: \.isWhitespace).count <= 60)
        #expect(scaffolding.compactionCeiling == 0.70)
        #expect(scaffolding.mcpSchemaCap == 4)
        #expect(scaffolding.meterDetail == .short)
    }

    @Test func `descriptive values are pinned`() {
        let scaffolding = ModelScaffolding.detect(for: "Openrouter/anthropic/claude-sonnet-4.6")

        #expect(scaffolding.guidance == .descriptive)
        #expect(scaffolding.promptAddendum.isEmpty)
        #expect(scaffolding.compactionCeiling == 1.0)
        #expect(scaffolding.mcpSchemaCap == nil)
        #expect(scaffolding.meterDetail == .full)
    }

    @Test func `local prefixes win over frontier family names`() {
        let localGPT = ModelScaffolding.detect(for: "mlx-community/gpt-oss-20b")
        #expect(localGPT.guidance == .guided)
        #expect(localGPT.mcpSchemaCap == 4)

        let localGrok = ModelScaffolding.detect(for: "lmstudio-community/grok-mini-MLX-4bit")
        #expect(localGrok.guidance == .guided)
    }

    @Test func `local prefix matching is case insensitive`() {
        #expect(ModelScaffolding.detect(for: "MLX-Community/Qwen3.8-27B-4bit").guidance == .guided)
        #expect(ModelScaffolding.detect(for: "LMStudio-Community/Phi-4").guidance == .guided)
        #expect(ModelScaffolding.detect(for: "Prism-ML/Ternary-Bonsai-8B").guidance == .guided)
        #expect(ModelScaffolding.detect(for: "AtomicChat/ornith-9b").guidance == .guided)
    }

    @Test func `frontier families classify as descriptive`() {
        let cases = [
            "claude-anything",
            "some-sonnet-route",
            "opus-4",
            "gpt-5",
            "Openrouter/google/gemini-3-pro",
            "a-grok-route",
            "Provider/deepseek-v4-pro",
            "Provider/glm-5-turbo",
            "Provider/minimax-m3",
            "Provider/kimi-k2-thinking",
            "Provider/mimo-v2.5"
        ]
        for modelID in cases {
            #expect(ModelScaffolding.detect(for: modelID).guidance == .descriptive, "\(modelID)")
        }
    }

    @Test func `unknown models default to guided`() {
        let scaffolding = ModelScaffolding.detect(for: "foo/bar-unknown")

        #expect(scaffolding.guidance == .guided)
        #expect(scaffolding.compactionCeiling == 0.70)
        #expect(scaffolding.mcpSchemaCap == 4)
        #expect(scaffolding.meterDetail == .short)
    }

    @Test func `mcp schema cap resolves to four when guided and the default eight otherwise`() {
        let guided = ModelScaffolding.detect(for: "mlx-community/Qwen3.8-27B-4bit")
        let descriptive = ModelScaffolding.detect(for: "Openrouter/anthropic/claude-sonnet-4.6")

        #expect(guided.mcpSchemaCap == 4)
        #expect(guided.mcpSchemaCap ?? 8 == 4)
        #expect(descriptive.mcpSchemaCap == nil)
        #expect(descriptive.mcpSchemaCap ?? 8 == 8)
    }
}
