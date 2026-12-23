import Foundation

/// The room a counting-up timer ("4:07", "1:02:03") needs, as text to measure instead of the
/// timer itself. A timer sized by its own text has everything around it laid out again each
/// second: with a few agents' cards, that held up the iPhone's screen.
public enum TimerRoom {
    /// Zeros in the shape of the time since `since`, as it will be `ahead` seconds after `now`:
    /// drawn only every few seconds, it has room for the next digit before the timer gets there.
    public static func text(since: Date, now: Date, ahead: TimeInterval = 6) -> String {
        // A clock ahead of the Mac's has the timer count down to `since` first.
        let elapsed = now.timeIntervalSince(since)
        let seconds = Int(max(abs(elapsed), abs(elapsed + ahead)))
        let minutes = seconds / 60, hours = minutes / 60
        if hours > 0 { return zeros(hours) + ":00:00" }
        return zeros(minutes) + ":00"
    }

    private static func zeros(_ number: Int) -> String {
        String(repeating: "0", count: String(number).count)
    }
}
