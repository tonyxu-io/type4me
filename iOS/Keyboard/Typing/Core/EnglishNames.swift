import Foundation

/// Names and terms that are written in English inside Chinese, as they are
/// spelled, and common words, which count for less: 怎么fix的. Other words
/// need the text model.
struct EnglishNames: Equatable {
    /// The negative log of how likely one is, as the engine counts.
    static let cost = 10.0
    /// Letters that are pinyin as well (o pen ai, ge mi ni) need this much more
    /// in favour of the name, and a name long enough not to turn up by chance.
    static let pinyinLead = 6.0, minAmongPinyin = 5
    /// Shorter ones only count beside pinyin without slips.
    static let minAmongSlips = 4
    /// Shorter ones are too close to other words to look for a slip in them.
    private static let minWithSlip = 6
    /// The same as `cost` for a word people often leave in English, and for any
    /// other common one. Either has to be spelled right, or wrong in a well-known way, with nothing but
    /// pinyin around it, in letters that aren't all pinyin.
    static let termCost = 10.0, wordCost = 14.0
    /// Shorter ones turn up by chance.
    private static let minWord = 3, minInflected = 5, minMisspelled = 6
    /// One that isn't likelier than the Chinese is only offered when it is
    /// about as likely.
    static let wordLeeway = 3.0
    static let builtIn = EnglishNames()

    /// By their letters in lower case.
    private(set) var known = Self.names
    private(set) var lengths = 2...15
    /// The letters of those that may have a slip in them.
    private var long: [[UInt8]] = []

    /// `own` are the user's hotwords. Those in English count too, however they
    /// are spaced: BCD Tofu House.
    init(own: [String] = []) {
        for word in own {
            let name = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let letters = EnglishHotword.letters(of: name) else { continue }
            known[letters] = name
            lengths = 2...max(lengths.upperBound, letters.count)
        }
        long = known.keys.map { Array($0.utf8) }.filter { $0.count >= Self.minWithSlip }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func name(for letters: String) -> String? { known[letters] }

    struct Match {
        let range: Range<Int>
        let name: String
        let cost: Double
        /// Of the slip in it, if there is one.
        var slipCost = 0.0
        /// A common word, not a name.
        var isWord = false
    }

    /// Every place where a name could stand. `slips` are the keys around each
    /// letter; a longer name may have one of those in it.
    func matches(in typed: [UInt8], slips: [[KeySlip]]) -> [Match] {
        var found: [Match] = []
        for start in typed.indices {
            for length in lengths where start + length <= typed.count {
                let range = start..<start + length
                let letters = String(decoding: typed[range], as: UTF8.self)
                if let name = known[letters] {
                    found.append(Match(range: range, name: name, cost: Self.cost))
                } else if length >= Self.minWord, let cost = Self.wordCost(letters) {
                    found.append(Match(range: range, name: letters, cost: cost, isWord: true))
                } else if length >= Self.minMisspelled, let right = Misspellings.right(for: letters), let cost = Self.wordCost(right) {
                    found.append(Match(range: range, name: right, cost: cost, isWord: true))
                }
            }
        }
        for letters in long where letters.count <= typed.count {
            for start in 0...(typed.count - letters.count) {
                var wrong: Int?, count = 0
                for (place, letter) in letters.enumerated() where typed[start + place] != letter {
                    wrong = place
                    count += 1
                    if count > 1 { break }
                }
                guard count == 1, let wrong, slips.indices.contains(start + wrong),
                      let slip = slips[start + wrong].first(where: { $0.letter.asciiValue == letters[wrong] }) else { continue }
                guard let name = known[String(decoding: letters, as: UTF8.self)] else { continue }
                found.append(Match(range: start..<start + letters.count, name: name, cost: Self.cost, slipCost: KeyFix.hitCost + slip.cost))
            }
        }
        return found.sorted { ($0.slipCost, $0.range.lowerBound, $0.name) < ($1.slipCost, $1.range.lowerBound, $1.name) }
    }

    private static func wordCost(_ letters: String) -> Double? {
        terms.contains(letters) ? termCost : CommonWords.isKnown(letters)
            || letters.utf8.count >= minInflected && CommonWords.isInflected(Array(letters.utf8)) ? wordCost : nil
    }

    static let names = Dictionary(uniqueKeysWithValues: """
    ChatGPT GPT OpenAI Claude Gemini DeepSeek Copilot Cursor Codex Grok Llama Midjourney
    Python Java JavaScript TypeScript Swift GitHub Docker Linux Windows macOS iOS Android
    iPhone iPad Mac MacBook AirPods Apple Google Gmail YouTube Facebook Instagram Twitter
    WhatsApp Telegram Slack Zoom Notion Figma Photoshop Excel Outlook PowerPoint PPT PDF
    Chrome Safari Netflix Spotify Amazon Tesla Microsoft Bluetooth WiFi App API SDK KPI OKR
    CEO CTO VIP USB GPU CPU bug demo email offer deadline meeting review prompt token agent OK
    """.split(whereSeparator: \.isWhitespace).map { ($0.lowercased(), String($0)) })

    /// What people do at work, on the phone and in games, and what they do it
    /// to, when they say it in English.
    static let terms = Set("""
    fix fixed fixing debug check checked confirm confirmed update updated upgrade review merge merged push pushed pull commit committed rebase revert
    rollback deploy deployed release released build launch ship publish install uninstall setup config configure run test tested testing mock refactor
    optimize format lint compile crash crashed block blocked blocker unblock handle handover follow followup sync align aligned schedule reschedule book
    booked cancel cancelled confirm approve approved reject rejected submit submitted apply join joined present presentation pitch brief brainstorm
    discuss interview hire onboard intern report share post reply forward loop ping mention tag comment like follow subscribe unsubscribe download upload
    export import copy paste edit delete undo redo save backup restore reset restart reboot refresh reload login logout signup register verify
    click scroll swipe drag drop select search filter sort highlight zoom print scan format input output query fetch request response
    call text chat message focus relax enjoy care push hold carry solo gank farm buff nerf cosplay pass fail drop quit
    issue ticket task todo project plan roadmap milestone timeline schedule budget feature function module component plugin package version branch
    server client backend frontend database cache cloud model dataset benchmark workflow pipeline script code coding coder design designer layout logo
    feedback comment summary draft slides doc docs file folder link email mail calendar agenda sprint standup retro kickoff owner leader manager team
    boss client customer vendor partner case sense level style title topic trend brand market marketing sales sell pricing discount coupon
    party gym yoga brunch lunch dinner cheese coffee latte crush single date dating high low emo chill vibe cool nice perfect ready free busy
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
