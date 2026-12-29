import Foundation

/// What becomes of dictated words. Takes the place of the mode picker: a tap
/// on the mic always dictates, and this is chosen once, in the app.
enum DictationCleanup: Equatable, Hashable {
    /// Tidied up by the text model, fitting the field.
    case smart
    /// As recognized, without the text model.
    case raw
    /// One of the user's own modes, or a built-in one they rewrote, by its ID.
    case custom(String)

    init(stored: String) {
        switch stored {
        case "smart": self = .smart
        case "raw": self = .raw
        default: self = .custom(stored)
        }
    }

    var stored: String {
        switch self {
        case .smart: return "smart"
        case .raw: return "raw"
        case .custom(let id): return id
        }
    }

    /// What the mode picker was left on, for someone who hasn't chosen here.
    /// Polishing goes on as Smart Cleanup. Translating and handling a request
    /// are no longer ways to dictate, so those do too: see `needsNotice`.
    init(replacing mode: DictationMode) {
        if mode.definition?.isOwnCleanup == true {
            self = .custom(mode.rawValue)
            return
        }
        switch mode.kind {
        case .quick: self = .raw
        case .custom: self = .custom(mode.rawValue)
        case .intelliSense, .formalWriting, .translation, .agentMode: self = .smart
        }
    }

    /// Smart Cleanup reads around the cursor, which these didn't. It starts
    /// once the user has been told what changed.
    static func needsNotice(replacing mode: DictationMode) -> Bool {
        if mode.definition?.isOwnCleanup == true { return false }
        switch mode.kind {
        case .formalWriting, .translation, .agentMode: return true
        case .intelliSense, .quick, .custom: return false
        }
    }

    /// The mode dictation is sent as. A mode deleted since is Smart Cleanup.
    var mode: DictationMode {
        switch self {
        case .smart: return .intelliSense
        case .raw: return .quick
        case .custom(let id):
            guard let definition = ModeLibrary.definition(for: id), definition.isOwnCleanup else { return .intelliSense }
            return DictationMode(definition)
        }
    }

    var title: String {
        switch mode.kind {
        case .quick: return L("原样输出", "As Spoken")
        case .custom, .formalWriting, .agentMode: return mode.title
        case .intelliSense, .translation: return L("智能整理", "Smart Cleanup")
        }
    }

    /// To pick from, the user's own modes last.
    static var choices: [DictationCleanup] {
        [.smart, .raw] + ModeLibrary.all.filter(\.isOwnCleanup).map { .custom($0.id) }
    }
}
