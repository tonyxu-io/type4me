import Foundation

/// How much was typed on one day, in the time zone of the time. Never what.
struct TypingDay: Codable, Equatable {
    /// Such as 2026-01-31.
    var day: String
    var characters = 0
    var entries = 0

    /// The same whatever calendar the phone is set to.
    static func name(of date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

extension Array where Element == TypingDay {
    mutating func add(_ characters: Int, on day: String, entries: Int = 1) {
        let index = firstIndex { $0.day == day } ?? endIndex
        if index == endIndex { append(TypingDay(day: day)) }
        self[index].characters += characters
        self[index].entries += entries
    }

    mutating func subtract(_ characters: Int, on day: String) {
        guard let index = firstIndex(where: { $0.day == day }) else { return }
        self[index].characters = Swift.max(0, self[index].characters - characters)
        self[index].entries -= 1
        if self[index].entries <= 0 { remove(at: index) }
    }
}

/// The file development builds kept the totals in, before `TypingLog` had them
/// in its own. Read once and deleted.
struct EarlierTotals {
    enum Contents {
        /// With what was still in the log.
        case all([TypingDay])
        /// Without that, except for `moved`.
        case left([Archive])

        /// What isn't in the log, given what is.
        func days(without log: [(id: UUID, day: String, characters: Int)]) -> [TypingDay] {
            switch self {
            case .all(var days):
                for entry in log { days.subtract(entry.characters, on: entry.day) }
                return days
            case .left(let archives):
                guard let archive = archives.first else { return [] }
                var days = archive.days
                let held = Set(log.map(\.id))
                for entry in archive.moved where held.contains(entry.id) { days.subtract(entry.characters, on: entry.day) }
                return days
            }
        }
    }

    struct Archive: Codable {
        struct Moved: Codable {
            var id: UUID
            var day: String
            var characters: Int
        }

        var days: [TypingDay]
        var moved: [Moved]
    }

    let file: URL

    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Throws where there is none, or it can't be read. Damaged is empty.
    func read() throws -> Contents {
        let data = try Data(contentsOf: file)
        if let days = try? JSONDecoder().decode([TypingDay].self, from: data) { return .all(days) }
        return .left((try? JSONDecoder().decode([Archive].self, from: data)) ?? [])
    }

    func delete() -> Bool { (try? FileManager.default.removeItem(at: file)) != nil }
}
