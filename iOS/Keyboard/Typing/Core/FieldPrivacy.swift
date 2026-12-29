import Foundation

/// What may become of text typed in a field.
enum FieldPrivacy {
    /// Nothing is sent, learned or kept, nor is the text around it read.
    case secret
    /// Says what it is for: a name, an address, an account. The text model
    /// may help with the letters, but nothing is remembered.
    case personal
    case ordinary

    /// Before the field is known its traits say nothing: a password may be
    /// about to go in.
    init(isKnown: Bool, isSecret: Bool, hasPurpose: Bool) {
        self = !isKnown || isSecret ? .secret : hasPurpose ? .personal : .ordinary
    }
}

/// The field something began in, which may be before it can be told from
/// others. It is then the first one known, unless the keyboard went away in
/// between.
struct FieldMark {
    private(set) var id: UUID?
    private var isLost = false

    init(_ id: UUID? = nil) { self.id = id }

    mutating func found(_ id: UUID) {
        if self.id == nil, !isLost { self.id = id }
    }

    mutating func keyboardLeft() { isLost = true }
}
