import Foundation

/// The totals on Home. Dictated and typed text add up, except for the time
/// saved, which only speaking does.
struct HomeStats: Equatable {
    struct Amount: Equatable {
        var characters = 0
        var times = 0
    }

    var dictated = Amount()
    var typed = Amount()
    var today = 0

    var total: Int { dictated.characters + typed.characters }

    /// Typing at 40 characters a minute against speaking at about 200, the
    /// same assumption the Mac Home uses for saved time.
    var savedMinutes: Int { Int((Double(dictated.characters) * (1.0 / 40 - 1.0 / 200)).rounded()) }

    /// Dictations drop out of the totals with the history; typing doesn't.
    static var retention: String {
        L("听写只统计历史里保留的记录（最多 \(HistoryEntry.maxKept) 条），旧的移出后累计会减少；打字会一直累计",
          "Dictation counts only what's still in your history (up to \(HistoryEntry.maxKept)), so All time can go down as old ones drop off. Typing keeps adding up.")
    }

    /// What VoiceOver adds to the all-time total.
    static var spokenRetention: String {
        L("听写只含最近保留的最多 \(HistoryEntry.maxKept) 条", "includes only the dictations still in your history, up to \(HistoryEntry.maxKept)")
    }

    init(dictations: [HistoryEntry], typing: [TypingDay], now: Date = Date(), zone: TimeZone = .current) {
        let day = TypingDay.name(of: now, in: zone)
        for entry in dictations where entry.delivered != .failed {
            dictated.characters += entry.finalText.count
            dictated.times += 1
            if TypingDay.name(of: entry.date, in: zone) == day { today += entry.finalText.count }
        }
        for typed in typing {
            self.typed.characters += typed.characters
            self.typed.times += typed.entries
            if typed.day == day { today += typed.characters }
        }
    }
}
