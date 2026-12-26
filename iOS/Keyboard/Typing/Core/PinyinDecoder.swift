import Foundation

/// Turns letters into Chinese. The keyboard only knows this protocol, so the
/// engine can be replaced without touching the composition or the keys.
protocol PinyinDecoding: AnyObject {
    var maxLetters: Int { get }

    /// Which sounds may stand for each other. Resets the search.
    func setFuzzy(_ pairs: FuzzyPairs)

    /// Returns how many candidates there are. Choices made since the last
    /// `reset` still hold while the letters they cover are unchanged.
    func search(_ letters: String) -> Int

    /// The same, but quicker and finding only candidate 0. False when none.
    func searchSentence(_ letters: String) -> Bool

    /// How unlikely candidate 0 is: the negative log of its probability.
    var sentenceCost: Double { get }

    /// How many dictionary words candidate 0 is put together from, chosen ones
    /// left out. Only for `search`.
    var sentenceWords: Int { get }

    /// The likeliest whole sentences: candidate 0, then a few behind it that
    /// the candidates leave out. Texts can repeat.
    var sentences: [(text: String, isExact: Bool, cost: Double)] { get }

    /// Every full syllable, in lower case.
    var spellings: [String] { get }

    /// Candidate 0 is the whole sentence, chosen part included. Once
    /// something is chosen, the others cover only what is left.
    func candidate(at index: Int) -> String?

    /// True when a candidate is spelled as typed, without similar sounds. If
    /// candidate 0 isn't, the best word that is comes next, if there is one.
    func isExact(_ index: Int) -> Bool

    /// Fixes one candidate and returns the new number of candidates. A
    /// position outside the list changes nothing.
    func choose(_ index: Int) -> Int

    /// How many syllables are fixed, which is also how many characters.
    var chosenCount: Int { get }

    /// Where each syllable starts, then where the decoded part ends.
    var syllableStarts: [Int] { get }

    func reset()

    /// Words that often follow `text`, likeliest first. Resets the search.
    func associations(after text: String) -> [String]
}

extension PinyinDecoding {
    func associations(after text: String) -> [String] { [] }
}

/// AOSP PinyinIME (Apache-2.0) over the trimmed Wanxiang dictionary.
/// Main thread only, except for opening it: the engine keeps its state in
/// globals.
final class AOSPPinyinDecoder: PinyinDecoding {
    /// Owns `loaded`, so that opening can happen off the main thread.
    private static let queue = DispatchQueue(label: "pinyin.dictionary", qos: .userInitiated)
    private static var loaded: AOSPPinyinDecoder?

    /// Loaded on first use and kept for the process, which outlives each
    /// keyboard on screen. nil when the dictionary is missing or damaged.
    /// Waits for a `load` under way instead of opening it twice.
    static var shared: AOSPPinyinDecoder? { queue.sync { open() } }

    /// Opens the dictionary ahead of `shared`. False when it can't be.
    static func load() async -> Bool {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: open() != nil) }
        }
    }

    private static func open() -> AOSPPinyinDecoder? {
        if loaded == nil {
            loaded = Bundle(for: AOSPPinyinDecoder.self)
                .path(forResource: "pinyin", ofType: "dat")
                .flatMap(AOSPPinyinDecoder.init(dictionary:))
        }
        return loaded
    }

    /// Frees the dictionary; `shared` loads it again.
    static func unload() {
        queue.async {
            guard loaded != nil else { return }
            loaded = nil
            t4m_pinyin_close()
        }
    }

    let maxLetters = Int(t4m_pinyin_max_letters)
    private var buffer = [UInt16](repeating: 0, count: 128)

    init?(dictionary path: String) {
        guard t4m_pinyin_open(path) else { return nil }
    }

    func setFuzzy(_ pairs: FuzzyPairs) { t4m_pinyin_set_fuzzy(UInt32(pairs.rawValue)) }

    func search(_ letters: String) -> Int {
        // Passed as a String so that it arrives NUL-terminated.
        Int(t4m_pinyin_search(letters, Int32(letters.utf8.count)))
    }

    func searchSentence(_ letters: String) -> Bool {
        t4m_pinyin_search_sentence(letters, Int32(letters.utf8.count)) > 0
    }

    var sentenceCost: Double { Double(t4m_pinyin_sentence_cost(0)) }

    var sentenceWords: Int { Int(t4m_pinyin_sentence_words()) }

    var sentences: [(text: String, isExact: Bool, cost: Double)] {
        (0..<Int32.max).lazy.map { rank in
            let length = Int(t4m_pinyin_sentence(rank, &self.buffer, Int32(self.buffer.count)))
            return (String(decoding: self.buffer.prefix(length), as: UTF16.self), t4m_pinyin_sentence_fuzzy_count(rank) == 0, Double(t4m_pinyin_sentence_cost(rank)))
        }
        .prefix { !$0.0.isEmpty }
        .map { (text: $0.0, isExact: $0.1, cost: $0.2) }
    }

    var spellings: [String] {
        (0..<Int32.max).lazy.map(t4m_pinyin_spelling).prefix { $0 != nil }.map { String(cString: $0!).lowercased() }
    }

    func candidate(at index: Int) -> String? {
        let length = Int(t4m_pinyin_candidate(Int32(index), &buffer, Int32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF16.self)
    }

    func isExact(_ index: Int) -> Bool { t4m_pinyin_fuzzy_count(Int32(index)) == 0 }

    func choose(_ index: Int) -> Int { Int(t4m_pinyin_choose(Int32(index))) }

    var chosenCount: Int { Int(t4m_pinyin_chosen_length()) }

    var syllableStarts: [Int] {
        let count = Int(t4m_pinyin_syllable_starts(&buffer, Int32(buffer.count)))
        return buffer.prefix(max(0, count)).map(Int.init)
    }

    func reset() { t4m_pinyin_reset() }

    func associations(after text: String) -> [String] {
        let length = Int(t4m_pinyin_associations(Array(text.utf16), Int32(text.utf16.count), 8, &buffer, Int32(buffer.count)))
        return buffer.prefix(max(0, length)).split(separator: 0).map { String(decoding: $0, as: UTF16.self) }
    }
}
