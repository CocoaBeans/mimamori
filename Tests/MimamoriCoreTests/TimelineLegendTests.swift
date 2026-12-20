import Foundation
import Testing
@testable import MimamoriCore

@Suite("Timeline legend")
struct TimelineLegendTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func call(_ id: String, _ tool: String, at seconds: Double, for length: Double?, failed: Bool = false) -> AgentToolCall {
        AgentToolCall(id: id, toolName: tool, summary: nil, filePath: nil, startedAt: start.addingTimeInterval(seconds),
                      finishedAt: length.map { start.addingTimeInterval(seconds + $0) }, failed: failed)
    }

    @Test func listsEveryKindOnceThenTheStates() {
        let items = TimelineLegendItem.all
        let kinds = items.compactMap { item -> AgentToolCategory? in
            if case .kind(let category) = item { return category }
            return nil
        }
        #expect(Set(kinds) == Set(AgentToolCategory.allCases))
        #expect(kinds.count == AgentToolCategory.allCases.count)
        // The same order the counts describe them in.
        #expect(kinds.prefix(3) == [.edit, .command, .read])
        #expect(items.suffix(3) == [.running, .waiting, .failed])
        #expect(Set(items.map(\.id)).count == items.count)
        #expect(Set(items.map(\.title)).count == items.count)
    }

    @Test func tellsAQuestionFromAStepWaitingOnYou() {
        // Both used to be solid orange; the key says how each looks now.
        #expect(TimelineLegendItem.kind(.question).title == "Questions")
        #expect(TimelineLegendItem.waiting.meaning.contains("outline"))
        #expect(TimelineLegendItem.failed.meaning.contains("notch"))
    }

    @Test func countsATurnsMarks() {
        let timeline = TurnTimeline(calls: [call("a", "Edit", at: 0, for: 5), call("b", "Edit", at: 10, for: 2, failed: true),
                                            call("c", "Bash", at: 20, for: nil), call("d", "Read", at: 30, for: nil)],
                                    turnStartedAt: start, end: start.addingTimeInterval(60), waitingCallID: "c")
        #expect(TimelineLegendItem.kind(.edit).count(in: timeline) == 2)
        #expect(TimelineLegendItem.kind(.command).count(in: timeline) == 1)
        #expect(TimelineLegendItem.kind(.web).count(in: timeline) == 0)
        #expect(TimelineLegendItem.failed.count(in: timeline) == 1)
        #expect(TimelineLegendItem.waiting.count(in: timeline) == 1)
        #expect(TimelineLegendItem.running.count(in: timeline) == 1)
    }
}
