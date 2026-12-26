import Foundation

/// Older relatives are called by what they are to the person ("妈", "姑姑"),
/// never by their given name.
enum Kinship {
    static let rule = """
        If you speak to an older relative of the person, going by names, words or what is typed: address them only by the kinship term the person would use, such as "妈", "姑姑", "爷爷", "Mom" or "Auntie", and never by their given name, not even next to the term.
        Then also put "elders" in the JSON: a list of the given names of those relatives found in the material, without the kinship terms.
        """

    private static let chinese: [String] = [
        "妈妈", "妈", "老妈", "母亲", "爸爸", "爸", "老爸", "父亲",
        "爷爷", "奶奶", "外公", "外婆", "姥爷", "姥姥", "公公", "婆婆", "岳父", "岳母",
        "伯伯", "伯父", "伯母", "大伯", "二伯", "叔叔", "叔", "大叔", "二叔", "三叔", "小叔", "婶婶", "婶", "二婶",
        "姑姑", "姑妈", "姑父", "姑丈", "大姑", "二姑", "三姑", "小姑",
        "舅舅", "舅", "舅妈", "大舅", "二舅", "三舅", "小舅",
        "姨", "姨妈", "姨父", "姨丈", "阿姨", "大姨", "二姨", "三姨", "小姨",
    ].sorted { $0.count > $1.count }

    /// "王小明妈妈" and "Tim's mom" name the child, not the parent.
    private static let named: Set<String> = [
        "妈妈", "妈", "老妈", "母亲", "爸爸", "爸", "老爸", "父亲", "爷爷", "奶奶", "外公", "外婆", "姥爷", "姥姥", "公公", "婆婆", "岳父", "岳母",
        "mom", "mum", "mommy", "mummy", "mother", "dad", "daddy", "father",
        "grandma", "grandpa", "grandmother", "grandfather", "granny", "nana",
    ]

    private static let english: Set<String> = [
        "mom", "mum", "mommy", "mummy", "mother", "dad", "daddy", "father",
        "grandma", "grandpa", "grandmother", "grandfather", "granny", "nana", "aunt", "auntie", "uncle",
    ]

    /// The given name beside the kinship term in how a chat shows a relative,
    /// like "姑姑王芳", "王芳（二姨）" or "Aunt Mary".
    static func givenName(in name: String) -> String? {
        let words = name.split { !$0.isLetter }.map(String.init)
        if words.count > 1, let first = words.first, let last = words.last {
            if isTerm(first) { return usable(words.dropFirst().joined(separator: " ")) }
            if isTerm(last), !named.contains(last.lowercased()) { return usable(words.dropLast().joined(separator: " ")) }
        }
        guard words.count == 1, let word = words.first else { return nil }
        if isTerm(word) { return nil }
        if let term = chinese.first(where: word.hasPrefix) { return usable(String(word.dropFirst(term.count))) }
        if let term = chinese.first(where: word.hasSuffix), !named.contains(term) { return usable(String(word.dropLast(term.count))) }
        return nil
    }

    /// The names no text may use: those `names` give away, and those the model
    /// says are of elders. A kinship term it put there by mistake isn't one.
    static func forbidden(in names: some Sequence<String>, told elders: [String]) -> Set<String> {
        let told = elders.compactMap { elder in givenName(in: elder) ?? usable(elder.trimmingCharacters(in: .whitespaces)) }
        return Set(names.compactMap(givenName)).union(told)
    }

    private static func isTerm(_ word: String) -> Bool {
        chinese.contains(word) || english.contains(word.lowercased())
    }

    /// One character is part of too many words to look for.
    private static func usable(_ name: String) -> String? {
        name.count > 1 && !isTerm(name) ? name : nil
    }
}

/// Names of people in a text, not inside a longer Latin word.
enum NameFinder {
    static func finds(_ names: Set<String>, in text: String) -> Bool {
        names.contains { name in
            guard name.count > 1 else { return false }
            let isLetter = { (character: Character?) in character.map { $0.isASCII && $0.isLetter } ?? false }
            return text.ranges(of: name).contains { range in
                let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
                let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
                return !(isLetter(name.first) && isLetter(before)) && !(isLetter(name.last) && isLetter(after))
            }
        }
    }
}
