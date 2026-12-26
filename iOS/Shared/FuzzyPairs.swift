import Foundation

/// Sounds the keyboard may take for each other. The raw values are the
/// engine's `T4M_FUZZY_` ones.
struct FuzzyPairs: OptionSet, Hashable {
    let rawValue: Int

    static let zhZ = FuzzyPairs(rawValue: 1)
    static let chC = FuzzyPairs(rawValue: 2)
    static let shS = FuzzyPairs(rawValue: 4)
    static let nL = FuzzyPairs(rawValue: 8)
    static let enEng = FuzzyPairs(rawValue: 16)
    static let inIng = FuzzyPairs(rawValue: 32)

    /// In the order the settings list them.
    static let initials: [FuzzyPairs] = [.zhZ, .chC, .shS, .nL]
    static let finals: [FuzzyPairs] = [.enEng, .inIng]

    /// The two spellings of a single pair.
    var sounds: (String, String) {
        switch self {
        case .zhZ: return ("zh", "z")
        case .chC: return ("ch", "c")
        case .shS: return ("sh", "s")
        case .nL: return ("n", "l")
        case .enEng: return ("en", "eng")
        default: return ("in", "ing")
        }
    }

    var count: Int { rawValue.nonzeroBitCount }
}
