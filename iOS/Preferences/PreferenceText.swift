import Foundation

/// The words for a preference file, in the language of the interface.
enum PreferenceText {
    static func title(_ section: PreferenceSection) -> String {
        switch section {
        case .hotwords: return L("热词", "Hotwords")
        case .quickPhrases: return L("快捷短语", "Quick Phrases")
        case .fuzzyPinyin: return L("模糊音", "Fuzzy Pinyin")
        case .picks: return L("选词记录", "Learned Picks")
        case .corrections: return L("改正记录", "Learned Corrections")
        case .phrases: return L("常用词句", "Phrases")
        case .sentences: return L("最近打过的句子", "Recent Sentences")
        case .blocked: return L("屏蔽的词", "Blocked Words")
        }
    }

    static func amount(_ section: PreferenceSection, _ count: Int) -> String {
        let one = count == 1
        switch section {
        case .hotwords: return L("\(count) 个", one ? "1 word" : "\(count) words")
        case .quickPhrases: return L("\(count) 条", one ? "1 phrase" : "\(count) phrases")
        case .fuzzyPinyin: return L("\(count) 组", one ? "1 pair" : "\(count) pairs")
        case .picks: return L("\(count) 条", one ? "1 pick" : "\(count) picks")
        case .corrections: return L("\(count) 条", one ? "1 correction" : "\(count) corrections")
        case .phrases: return L("\(count) 条", one ? "1 phrase" : "\(count) phrases")
        case .sentences: return L("\(count) 句", one ? "1 sentence" : "\(count) sentences")
        case .blocked: return L("\(count) 个", one ? "1 word" : "\(count) words")
        }
    }

    /// What importing does: new, updated and already there.
    static func changes(_ counts: PreferenceCounts) -> String {
        guard counts.changes > 0 else {
            return counts.unchanged > 0
                ? L("没有新内容，\(counts.unchanged) 项都已经有了", counts.unchanged == 1 ? "Nothing new: 1 already here" : "Nothing new: \(counts.unchanged) already here")
                : L("没有可以导入的内容", "Nothing to import")
        }
        return list([
            (counts.added, L("新增 \(counts.added)", "\(counts.added) new")),
            (counts.updated, L("更新 \(counts.updated)", "\(counts.updated) updated")),
            (counts.unchanged, L("已有 \(counts.unchanged)", "\(counts.unchanged) already here")),
        ])
    }

    /// nil when everything can be used.
    static func leftOut(_ counts: PreferenceCounts) -> String? {
        let reasons = list([
            (counts.sensitive, L("敏感内容 \(counts.sensitive)", "\(counts.sensitive) sensitive")),
            (counts.expired, L("超过 30 天 \(counts.expired)", "\(counts.expired) older than 30 days")),
            (counts.noRoom, L("放不下 \(counts.noRoom)", "\(counts.noRoom) over the limit")),
            (counts.invalid, L("无法识别 \(counts.invalid)", "\(counts.invalid) unreadable")),
            (counts.duplicates, L("重复 \(counts.duplicates)", "\(counts.duplicates) repeated")),
        ])
        return reasons.isEmpty ? nil : L("已排除：\(reasons)", "Left out: \(reasons)")
    }

    static func failure(_ error: Error) -> String {
        switch error as? PreferenceFile.Failure {
        case .foreign: return L("这不是 \(Brand.name) 的偏好文件。", "This isn't a \(Brand.name) preference file.")
        case .damaged: return L("文件不完整或已损坏，请重新导出一份。", "The file is incomplete or damaged. Export it again.")
        case .tooLarge: return L("文件超过 5 MB，不像是 \(Brand.name) 导出的。", "The file is over 5 MB, more than \(Brand.name) ever exports.")
        case .newer: return L("这份文件来自更新版本的 \(Brand.name)。请先更新这台 iPhone 上的 App。", "This file comes from a newer version of \(Brand.name). Update the app on this iPhone first.")
        case nil: break
        }
        return error is PreferenceStore.Failure
            ? L("现在读不到键盘的记录，请稍后再试。", "The keyboard's records can't be reached right now. Try again in a moment.")
            : error.localizedDescription
    }

    private static func list(_ parts: [(count: Int, text: String)]) -> String {
        parts.filter { $0.count > 0 }.map(\.text).joined(separator: " · ")
    }
}
