import Foundation

/// What pasting a list of hotwords, one per line, would add to those already
/// there. Lines are only split at line breaks, so "Claude Code" stays one
/// hotword.
struct HotwordPaste: Equatable {
    /// Trimmed, in the order pasted. The first spelling of a repeat wins.
    let new: [String]
    /// Lines already in the list or repeated in the paste, ignoring case.
    /// Blank lines aren't counted.
    let skipped: Int

    init(_ text: String, existing: [String]) {
        var seen = Set(existing.map { $0.lowercased() })
        var new: [String] = []
        var skipped = 0
        // "\r\n" is a single Character, so it splits once.
        for line in text.split(whereSeparator: \.isNewline) {
            let word = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            if seen.insert(word.lowercased()).inserted { new.append(word) } else { skipped += 1 }
        }
        self.new = new
        self.skipped = skipped
    }

    var isBlank: Bool { new.isEmpty && skipped == 0 }
}

// MARK: - Texts

extension HotwordPaste {
    var headline: String {
        if isBlank { return L("每行一个热词", "One hotword per line") }
        if new.isEmpty { return L("没有新热词", "No new hotwords") }
        return L("\(new.count) 个新热词", new.count == 1 ? "1 new hotword" : "\(new.count) new hotwords")
    }

    var detail: String {
        if isBlank {
            return L("新词加到列表最前面，已有的不会改动。", "New ones go to the top of your list. Nothing already there changes.")
        }
        if new.isEmpty {
            return L(
                "跳过 \(skipped) 行，都已经在列表里",
                skipped == 1 ? "1 line skipped, already in your list" : "\(skipped) lines skipped, all already in your list"
            )
        }
        if skipped == 0 { return L("没有重复", "No duplicates") }
        return L("跳过 \(skipped) 行重复", skipped == 1 ? "1 duplicate line skipped" : "\(skipped) duplicate lines skipped")
    }

    var actionTitle: String {
        guard !new.isEmpty else { return L("添加", "Add") }
        return L("添加 \(new.count) 个热词", new.count == 1 ? "Add 1 Hotword" : "Add \(new.count) Hotwords")
    }

    var addedText: String {
        L("已添加 \(new.count) 个热词", new.count == 1 ? "Added 1 hotword" : "Added \(new.count) hotwords")
    }
}
