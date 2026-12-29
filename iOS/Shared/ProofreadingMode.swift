/// How much the keyboard looks over what was typed. Set under AI Assist.
enum ProofreadingMode: String, CaseIterable {
    /// Only when asked to.
    case manual
    /// Fixes what is plainly misspelled and offers the rest.
    case assist
    /// Also offers better wording, and fixes more once the user has shown
    /// that such fixes are right.
    case aggressive
}
