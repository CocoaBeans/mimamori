#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Testing
@testable import MimamoriCore

/// board-core.js, run in JavaScriptCore: what the status board says, worked out without a page.
@Suite("Status board: the page's logic")
struct StatusBoardScriptTests {
    private func source(_ file: StatusBoardFile) throws -> String {
        String(decoding: try #require(StatusBoardPage.data(for: file)), as: UTF8.self)
    }

    /// A context with board-core.js loaded, as the page loads it before board.js.
    private func board() throws -> JSContext {
        let context = try #require(JSContext())
        context.evaluateScript(try source(.core))
        #expect(context.exception == nil, "board-core.js failed: \(String(describing: context.exception))")
        return context
    }

    /// The value of `expression`, failing the test if it throws.
    private func value(_ expression: String, in context: JSContext) throws -> JSValue {
        let result = context.evaluateScript(expression)
        if let exception = context.exception {
            context.exception = nil
            Issue.record("\(expression) threw \(exception)")
        }
        return try #require(result)
    }

    private func text(_ expression: String, in context: JSContext) throws -> String? {
        let result = try value(expression, in: context)
        return result.isNull || result.isUndefined ? nil : result.toString()
    }

    /// Seconds, and how the page says them. Typed, so an older compiler needn't work it out.
    static let durations: [(Double, String)] = [
        (0, "0s"), (59.9, "59s"), (60, "1m"), (3_599, "59m"), (3_600, "1h"), (3_660, "1h 1m"),
        (86_399, "23h 59m"), (86_400, "1d"), (200_000, "2d"), (-5, "0s"),
    ]

    @Test(arguments: durations)
    func saysHowLong(_ seconds: Double, _ expected: String) throws {
        let context = try board()
        #expect(try text("MimamoriBoard.duration(\(seconds))", in: context) == expected)
    }

    @Test func countsAgentsInTheSummary() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.summaryText('needsYou', 1)", in: context) == "1 needs you")
        #expect(try text("MimamoriBoard.summaryText('needsYou', 2)", in: context) == "2 need you")
        #expect(try text("MimamoriBoard.summaryText('working', 3)", in: context) == "3 working")
        #expect(try text("MimamoriBoard.summaryText('ended', 1)", in: context) == "1 ended")
        let counts = "JSON.stringify(MimamoriBoard.counts([{state: 'working'}, {state: 'needsYou'}, {state: 'working'}]))"
        #expect(try text(counts, in: context) == #"{"working":2,"needsYou":1}"#)
    }

    /// Every state the Mac sends has a label, and one from a newer Mac reads as running.
    @Test func knowsEveryState() throws {
        let context = try board()
        let states: [AgentWidgetSnapshot.State] = [.needsYou, .working, .ready, .running, .ended]
        for state in states {
            #expect(try text("MimamoriBoard.stateOf({state: '\(state.rawValue)'})", in: context) == state.rawValue)
            #expect(try text("MimamoriBoard.LABELS['\(state.rawValue)']", in: context) != nil)
            #expect(try value("MimamoriBoard.ORDER.indexOf('\(state.rawValue)') >= 0", in: context).toBool())
        }
        #expect(try text("MimamoriBoard.stateOf({state: 'pondering'})", in: context) == "running")
    }

    @Test func wordsTheRest() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.othersText(1)", in: context) == "+1 more agent in this worktree")
        #expect(try text("MimamoriBoard.othersText(2)", in: context) == "+2 more agents in this worktree")
        #expect(try text("MimamoriBoard.title(0)", in: context) == "Mimamori · Agents")
        #expect(try text("MimamoriBoard.title(2)", in: context) == "(2) Mimamori · Agents")
        #expect(try text("MimamoriBoard.capitalized('waiting')", in: context) == "Waiting")
        #expect(try text("MimamoriBoard.repoColor('teal')", in: context) == "var(--teal)")
        #expect(try text("MimamoriBoard.repoColor('chartreuse')", in: context) == nil)
    }

    /// When the states on screen may be out of date, the banner says why; the snapshot goes stale
    /// when the widgets' does.
    @Test func doubtsStatesThatMayBeOld() throws {
        let context = try board()
        let stale = Int(AgentWidgetSnapshot.staleAfter)
        func doubt(_ data: String, failures: Int = 0) throws -> String? {
            try text("JSON.stringify(MimamoriBoard.doubt(\(data), \(failures)))", in: context)
        }
        #expect(try doubt("null") == "null")
        #expect(try doubt("null", failures: 1) == "null")
        #expect(try doubt("null", failures: 2) == #"{"text":"Can’t reach the Mac. Trying again…","alert":true}"#)
        #expect(try doubt("{mimamoriRunning: false}", failures: 2)
            == #"{"text":"Mimamori isn’t running on the Mac. These are the last states it saw."}"#)
        #expect(try doubt("{mimamoriRunning: true, problem: 'Port taken'}") == #"{"text":"Port taken","alert":true}"#)
        #expect(try doubt("{mimamoriRunning: true, serverNow: 100000, writtenAt: \(100_000 - stale)}") == "null")
        #expect(try doubt("{mimamoriRunning: true, serverNow: 100000, writtenAt: \(100_000 - stale - 60)}")
            == #"{"text":"No word from Mimamori for 46m. These states may be out of date."}"#)
    }

    /// board.js needs a page to run, but it must at least compile, and it draws with board-core.js.
    @Test func boardScriptCompiles() throws {
        let context = try board()
        let function = try value("Function", in: context)
        function.construct(withArguments: [try source(.script)])
        #expect(context.exception == nil, "board.js doesn't compile: \(String(describing: context.exception))")
        #expect(try source(.script).contains("window.MimamoriBoard"))
    }
}
#endif
