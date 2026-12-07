import Foundation
@testable import PiChat
import Testing

struct ContextMeterTests {
    @Test func `full render pins the meter line`() {
        let meter = fixtureMeter()

        #expect(
            meter.rendered()
                == "[meter] context ~12.3k/32k (38%, compacts at 85%) · last prompt 12.1k (cached 9.8k) "
                + "+ completion 340 · 6 tools · turn 3 · 12s"
        )
    }

    @Test func `compact number formatting`() {
        #expect(ContextMeter.compactNumber(999) == "999")
        #expect(ContextMeter.compactNumber(1000) == "1k")
        #expect(ContextMeter.compactNumber(12_340) == "12.3k")
        #expect(ContextMeter.compactNumber(999_999) == "1000k")
        #expect(ContextMeter.compactNumber(1_000_000) == "1M")
        #expect(ContextMeter.compactNumber(1_200_000) == "1.2M")
    }

    @Test func `unknown window renders a question mark without dividing`() {
        var meter = fixtureMeter()
        meter.contextWindow = nil

        let line = meter.rendered()
        #expect(line.contains("context ~12.3k/? (window unknown)"))
        #expect(!line.contains("%"))
    }

    @Test func `disabled compaction is named in the render`() {
        var meter = fixtureMeter()
        meter.compactionEnabled = false

        #expect(meter.rendered().contains("(38%, compaction off)"))
    }

    @Test func `short detail keeps context percent turn and elapsed only`() {
        var meter = fixtureMeter()
        meter.detail = .short

        #expect(meter.rendered() == "[meter] ~12.3k/32k (38%) · turn 3 · 12s")
    }

    @Test func `percent clamps to zero through one hundred`() {
        var meter = fixtureMeter()
        meter.contextTokens = 50_000
        #expect(meter.rendered().contains("(100%"))

        meter.contextTokens = -10
        #expect(meter.rendered().contains("(0%"))
    }

    @Test func `elapsed rounds down and pads minutes`() {
        #expect(ContextMeter.formatElapsed(.seconds(12)) == "12s")
        #expect(ContextMeter.formatElapsed(.milliseconds(12_999)) == "12s")
        #expect(ContextMeter.formatElapsed(.seconds(64)) == "1m04s")
        #expect(ContextMeter.formatElapsed(.seconds(3720)) == "1h02m")
    }

    @Test func `message is a single line user turn with a fresh id`() {
        let meter = fixtureMeter()
        let first = meter.message()
        let second = meter.message()

        #expect(first.role == .user)
        #expect(first.contentText == meter.rendered())
        #expect(!first.contentText.contains("\n"))
        #expect(first.id != second.id)
    }

    @Test func `agent config enables the meter by default`() {
        #expect(AgentConfig().meterEnabled)
    }

    @Test func `agent config defaults meter detail to full`() {
        #expect(AgentConfig().meterDetail == .full)
    }

    @Test func `overlaying carries meter detail`() {
        let base = AgentConfig(meterDetail: .short)
        let defaulted = base.overlaying(
            systemPrompt: nil,
            temperature: nil,
            maxTokens: nil,
            contextWindow: nil,
            compactionEnabled: false
        )
        #expect(defaulted.meterDetail == .full)

        let short = base.overlaying(
            systemPrompt: nil,
            temperature: nil,
            maxTokens: nil,
            contextWindow: nil,
            compactionEnabled: false,
            meterDetail: .short
        )
        #expect(short.meterDetail == .short)
    }

    @Test func `overlaying carries the meter setting`() {
        let base = AgentConfig(meterEnabled: true)
        let disabled = base.overlaying(
            systemPrompt: nil,
            temperature: nil,
            maxTokens: nil,
            contextWindow: nil,
            compactionEnabled: false,
            meterEnabled: false
        )
        #expect(!disabled.meterEnabled)
        let defaulted = base.overlaying(
            systemPrompt: nil,
            temperature: nil,
            maxTokens: nil,
            contextWindow: nil,
            compactionEnabled: false
        )
        #expect(defaulted.meterEnabled)
    }

    @Test func `compaction overhead counts the meter reserve only when enabled`() async {
        let enabled = Agent(
            provider: NoOpProvider(),
            tools: ToolRegistry(tools: []),
            config: AgentConfig(meterEnabled: true)
        )
        let enabledBase = await enabled.requestOverheadTokens()
        let enabledOverhead = await enabled.compactionOverheadTokens()
        #expect(enabledOverhead == enabledBase + ContextMeter.reserveTokens)

        let disabled = Agent(
            provider: NoOpProvider(),
            tools: ToolRegistry(tools: []),
            config: AgentConfig(meterEnabled: false)
        )
        let disabledBase = await disabled.requestOverheadTokens()
        let disabledOverhead = await disabled.compactionOverheadTokens()
        #expect(disabledOverhead == disabledBase)
    }

    private func fixtureMeter() -> ContextMeter {
        ContextMeter(
            contextTokens: 12_300,
            contextWindow: 32_000,
            compactionEnabled: true,
            triggerFraction: 0.85,
            promptTokens: 12_100,
            cachedTokens: 9_800,
            completionTokens: 340,
            toolSchemaCount: 6,
            turnIndex: 3,
            elapsed: .seconds(12),
            detail: .full
        )
    }
}
