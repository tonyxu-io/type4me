import Foundation

struct EmojiCategory: Identifiable, Equatable {
    enum ID: String, CaseIterable {
        case common, smileys, gestures, animals, food, activities, travel, people, objects, symbols, flags

        var title: String {
            switch self {
            case .common: return L("常用", "Common")
            case .smileys: return L("笑脸", "Smileys")
            case .gestures: return L("手势", "Gestures")
            case .animals: return L("动物", "Animals")
            case .food: return L("食物", "Food")
            case .activities: return L("活动", "Activities")
            case .travel: return L("旅行", "Travel")
            case .people: return L("人物", "People")
            case .objects: return L("物品", "Objects")
            case .symbols: return L("符号", "Symbols")
            case .flags: return L("旗帜", "Flags")
            }
        }
    }

    let id: ID
    let emoji: [String]
}

enum EmojiCatalog {
    static let common = "😊 😂 👍 ❤️ 🙏 🎉 😅 🥳 😍 🤣 👌 🔥 🤔 🙌 😎 👏 😄 🤝 💪 ✨ 💯 🚀 👀 ✅"

    /// `canDraw` is asked only about emoji newer than the oldest iOS the
    /// keyboard runs on; the system shows a box for those it lacks.
    static func parse(_ text: String, canDraw: (String) -> Bool) -> [EmojiCategory] {
        [EmojiCategory(id: .common, emoji: common.split(separator: " ").map(String.init))]
            + text.split(separator: "\n").compactMap { line in
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard fields.count == 3, let id = EmojiCategory.ID(rawValue: String(fields[0])) else { return nil }
                let newer = fields[2].split(separator: " ").map(String.init).filter(canDraw)
                return EmojiCategory(id: id, emoji: fields[1].split(separator: " ").map(String.init) + newer)
            }
    }
}
