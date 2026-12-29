import Foundation

/// English contractions typed without the apostrophe: dont, im, its raining.
/// Settled here, at once and without a network. Only what these rules can't
/// tell is left to the text model.
enum Contractions {
    /// The contraction for some letters. It `leads` where they are no word
    /// of their own.
    struct Reading: Equatable {
        let text: String
        let leads: Bool
    }

    /// What the word after an ambiguous one says about it.
    enum Verdict { case contraction, asTyped, unclear }

    /// Letters that are a contraction and nothing else.
    static let certain: [String: String] = {
        let texts = """
        don't doesn't didn't isn't aren't wasn't weren't hasn't haven't hadn't can't couldn't won't wouldn't shouldn't mustn't mightn't needn't shan't ain't oughtn't daren't
        I'm I've you're you've you'll you'd they're they've they'll they'd we've he's she's he'd it'll it'd
        that's that'll that'd there's there'll there'd here's what's what're what'll what'd what've who's who'll who'd who've where's where'd where're when's how's how'd how're how'll why'd
        could've would've should've might've must've couldn't've wouldn't've shouldn't've I'd've you'd've they'd've we'd've he'd've she'd've it'd've
        y'all c'mon y'know ma'am o'clock g'day
        someone's somebody's everyone's everybody's anyone's anybody's nobody's today's tonight's
        """
        return Dictionary(uniqueKeysWithValues: texts.split(whereSeparator: \.isWhitespace).map { (letters(of: String($0)), String($0)) })
    }()

    /// Letters that are a word as well.
    static let ambiguous: [String: Word] = [
        "its": Word("it's", unlessAfter: words("of in on at to from with by for into about under over inside behind near"), needsStart: false,
                    if: words("a an the not been so very too really just always never still already also going gonna all ok okay fine good great bad nice cool cold hot warm hard easy early late time over up like your my his her our their this that what how why when where who because true false possible impossible important worth sure funny weird amazing awesome done broken closed me him us them you now here there gone raining snowing monday tuesday wednesday thursday friday saturday sunday"),
                    not: words("own name names color colors colour colours size price value values shape purpose role use users owner owners parent content contents position impact effect effects history origin origins power strength weight length height width surface head tail body eyes mouth legs wings kind best first last original way place peak core roots leaders members customers employees parts features design quality"), ing: true),
        "were": Word("we're", unlessAfter: words("we you they who there these those that which he she it i people kids things here"), needsStart: true,
                     if: words("not gonna good fine ready late early done here so almost still also about on in at out back up over excited happy sorry glad sure open closed lost home stuck leaving"),
                     not: words("you we they these those there any your my his her our their he she it i"), ing: true),
        "well": Word("we'll", unlessAfter: words("as very pretty how too works work worked went going go doing do did done quite really fairly equally the a oil"), needsStart: true,
                     if: words("see be go get make take need meet find figure start keep discuss leave talk bring send pick catch handle eat win finish continue stay arrive call ask give try help pay buy never always probably definitely"),
                     not: words("done said played made known written deserved i you he she it they we then that this what there if of and but the thanks thank yes no ok okay enough")),
        "ill": Word("I'll", unlessAfter: words("feel feeling feels felt fell fall falls falling is was am are were be been being get getting got critically seriously terminally mentally very the an he's she's i'm they're"), needsStart: false,
                    if: words("be go get see do make take call send let try have check ask tell come think give bring pick buy pay wait meet find talk text email write read finish start keep leave stay need look show help work put add update reply follow drive order cook eat play watch explain join move just also probably definitely never not always still miss handle"),
                    not: words("health will effects patients people advised and from with in on for at of")),
        "id": Word("I'd", unlessAfter: words("my your his her our their the an a this that no new user student photo valid fake with by apple group order session account product item face caller"), needsStart: false,
                   if: words("like love be have rather better never prefer hate say go need appreciate want do been recommend suggest guess argue ask probably definitely also just try get buy take start"),
                   not: words("card cards number numbers photo photos badge is was for of and in on check field column")),
        "hell": Word("he'll", unlessAfter: words("the a to what bloody go like as living oh from in"), needsStart: true,
                     if: words("be go get see do make take call come need have love never probably definitely always tell ask give help bring try find know"),
                     not: words("yeah yes no of is with on and in")),
        "shell": Word("she'll", unlessAfter: words("the a an egg sea hard outer my your his her its their this that in bash linux empty"), needsStart: true,
                      if: words("be go get see do make take call come need have love never probably definitely always tell ask give help bring try find know"),
                      not: words("company script scripts is of game and with in command commands")),
        "wed": Word("we'd", unlessAfter: words("newly to be get got getting were was are happily mon tue on"), needsStart: true,
                    if: words("like love be have rather better never prefer hate need go want appreciate been already get still"),
                    not: words("in on at last a the and to")),
        "shed": Word("she'd", unlessAfter: words("the a an my your his her our their garden tool wood to and i they we you in"), needsStart: true,
                     if: words("like love be have rather better never prefer hate need go want appreciate been already still"),
                     not: words("light tears some a the its blood skin weight pounds is")),
        "lets": Word("let's", unlessAfter: words("he she it who that which this app everyone nobody god really also never only"), needsStart: true,
                     if: words("go see do not just all have get make take talk meet try start be say call eat play watch keep move leave stay grab find figure hope wait stop call discuss think look check use add finish begin plan focus put pretend face forget continue"),
                     not: words("you me him them us it her people users my your the a anyone everyone of")),
    ]

    struct Word {
        let text: String
        /// After these it is the word as typed.
        let denied: Set<String>
        /// Only where a clause can begin is a contraction likely.
        let needsStart: Bool
        let yes: Set<String>
        let no: Set<String>
        /// Before raining and going, but not before a noun like building.
        let ing: Bool

        init(_ text: String, unlessAfter denied: Set<String>, needsStart: Bool, if yes: Set<String>, not no: Set<String>, ing: Bool = false) {
            (self.text, self.denied, self.needsStart, self.yes, self.no, self.ing) = (text, denied, needsStart, yes, no, ing)
        }
    }

    // MARK: - Reading

    /// The contraction to offer for `typed`, or nil where there is none.
    static func reading(of typed: String, after before: String) -> Reading? {
        let input = typed.lowercased()
        let last = lastWord(of: before)
        if let text = certain[input] {
            // As is his wont.
            if input == "wont", let last, ["his", "her", "their", "its", "my", "our"].contains(last) { return nil }
            return fitted(text, to: typed).map { Reading(text: $0, leads: true) }
        }
        guard let word = ambiguous[input], last.map(word.denied.contains) != true else { return nil }
        return fitted(word.text, to: typed).map { Reading(text: $0, leads: false) }
    }

    /// Whether `typed`, after `before`, is a contraction now that `next`
    /// follows it.
    static func verdict(on typed: String, after before: String, next: String) -> Verdict {
        guard let word = ambiguous[typed.lowercased()], reading(of: typed, after: before) != nil else { return .asTyped }
        let next = next.lowercased()
        if word.no.contains(next) { return .asTyped }
        guard word.yes.contains(next) || word.ing && isVerb(next) else { return .unclear }
        // They ate and were going home.
        if typed.lowercased() == "were", let last = lastWord(of: before), ["and", "but", "or"].contains(last) { return .unclear }
        return !word.needsStart || beginsClause(after: before) ? .contraction : .unclear
    }

    /// Whether `letters` may still become one.
    static func canBegin(with letters: String) -> Bool { beginnings.contains(letters.lowercased()) }

    private static let beginnings: Set<String> = {
        Set((Array(certain.keys) + ambiguous.keys).flatMap { word in (1...word.count).map { String(word.prefix($0)) } })
    }()

    /// Capitals as typed: Dont at the start, DONT throughout. Anything in
    /// between is meant as it is.
    private static func fitted(_ text: String, to typed: String) -> String? {
        let rest = typed.dropFirst()
        if rest.allSatisfy(\.isLowercase) { return typed.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text }
        return typed.allSatisfy(\.isUppercase) ? text.uppercased() : nil
    }

    // MARK: - Around it

    private static let clauseStarts = words("""
    and but so then if when because since while until though although or maybe perhaps think thought know hope guess believe say said sure ok okay yes yeah yep no hey hi oh lol haha btw sorry thanks today tomorrow tonight later now after before what where how why once unless wish bet figured told
    """)

    private static func beginsClause(after before: String) -> Bool {
        guard let last = lastWord(of: before) else { return true }
        return clauseStarts.contains(last)
    }

    /// The word right before, in lower case, or nil where a mark, a line or
    /// Chinese ends whatever was there.
    private static func lastWord(of before: String) -> String? {
        let text = before.reversed().drop { $0 == " " }
        let word = text.prefix { $0.isASCII && $0.isLetter || $0 == "'" || $0 == "’" }
        return word.isEmpty ? nil : String(word.reversed()).lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static let things = words("""
    building meaning ending beginning morning evening king thing something anything everything nothing ring wing string spring ceiling feeling opening wedding setting rating ranking training pricing branding packaging marketing funding heading landing engineering meeting listing reading writing timing greeting clothing lighting hearing finding holding backing offering bearing standing painting recording
    """)

    private static func isVerb(_ word: String) -> Bool { word.count > 4 && word.hasSuffix("ing") && !things.contains(word) }

    private static func words(_ text: String) -> Set<String> { Set(text.split(whereSeparator: \.isWhitespace).map(String.init)) }

    private static func letters(of text: String) -> String { text.lowercased().filter(\.isLetter) }
}
