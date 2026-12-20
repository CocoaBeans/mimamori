import Foundation
import Testing
@testable import MimamoriCore

@Suite("Snapshots after agent edits")
struct EditSnapshotScheduleTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test func waitsHalfASecondAfterAnEdit() throws {
        var schedule = EditSnapshotSchedule()
        #expect(!schedule.isPending)
        let delay = schedule.editFinished(stepID: "e1", startedAt: at(-1), at: at(0))
        #expect(delay == 0.5)
        #expect(schedule.isPending)
        let taken = schedule.take()
        let burst = try #require(taken)
        #expect(burst.stepID == "e1" && burst.startedAt == at(-1))
        let again = schedule.take()
        #expect(!schedule.isPending && again == nil)
    }

    @Test func aBurstMakesOneSnapshotNamingItsLastEdit() throws {
        var schedule = EditSnapshotSchedule()
        _ = schedule.editFinished(stepID: "e1", startedAt: at(-0.2), at: at(0))
        _ = schedule.editFinished(stepID: "e2", startedAt: at(-0.5), at: at(0.3))
        let delay = schedule.editFinished(stepID: "e3", startedAt: at(0.5), at: at(0.6))
        #expect(delay == 0.5)
        let taken = schedule.take()
        let burst = try #require(taken)
        #expect(burst.stepID == "e3")
        // Its earliest start, so a snapshot taken during the burst counts as holding it.
        #expect(burst.startedAt == at(-0.5))
    }

    @Test func aLongBurstStillGetsOneWithinTwoSeconds() {
        var schedule = EditSnapshotSchedule()
        _ = schedule.editFinished(stepID: "e1", startedAt: at(0), at: at(0))
        let second = schedule.editFinished(stepID: "e2", startedAt: at(1), at: at(1.7))
        #expect(abs(second - 0.3) < 0.000_001)
        let third = schedule.editFinished(stepID: "e3", startedAt: at(2), at: at(2.5))
        #expect(third == 0)
    }
}
