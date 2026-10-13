import Foundation

/// The numbers on the Home screen, computed from history.
struct HistoryStats {
    var entries: [HistoryEntry]
    var now = Date()
    var calendar = Calendar.current

    var totalWords: Int { entries.reduce(0) { $0 + $1.words } }

    var wordsPerMinute: Int {
        let minutes = entries.reduce(0) { $0 + $1.audioSec } / 60
        return minutes > 0 ? Int(Double(totalWords) / minutes) : 0
    }

    /// Versus typing at 40 wpm, minus the time spent speaking and waiting.
    var minutesSaved: Int {
        let typing = Double(totalWords) / 40
        let spent = entries.reduce(0) { $0 + $1.audioSec + $1.totalSec } / 60
        return max(0, Int(typing - spent))
    }

    /// Consecutive days with a dictation, ending today (or yesterday, so the streak survives until you dictate).
    var streakDays: Int {
        let days = Set(entries.map { calendar.startOfDay(for: $0.time) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var streak = 0
        while days.contains(day) {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return streak
    }
}
