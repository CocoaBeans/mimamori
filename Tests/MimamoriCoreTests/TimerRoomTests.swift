import Foundation
import MimamoriShared
import Testing

@Suite struct TimerRoomTests {
    private let since = Date(timeIntervalSince1970: 1_000_000)

    @Test(arguments: [
        (0.0, "0:00"), (100, "0:00"), (593, "0:00"),
        // Room for "10:00" and "1:00:00" just before the timer gets there.
        (594, "00:00"), (600, "00:00"), (3593, "00:00"), (3594, "0:00:00"),
        (3600, "0:00:00"), (35_993, "0:00:00"), (35_994, "00:00:00"), (400_000, "000:00:00"),
    ])
    func hasTheShapeOfTheTimeAhead(elapsed: TimeInterval, room: String) {
        #expect(TimerRoom.text(since: since, now: since.addingTimeInterval(elapsed)) == room)
    }

    @Test func countsFromAClockThatIsAhead() {
        #expect(TimerRoom.text(since: since, now: since.addingTimeInterval(-700)) == "00:00")
        #expect(TimerRoom.text(since: since, now: since.addingTimeInterval(-3)) == "0:00")
    }
}
