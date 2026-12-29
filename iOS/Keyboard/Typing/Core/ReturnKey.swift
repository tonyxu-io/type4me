enum ReturnKey: String, Codable {
    case standard, send, search, go, join, route, done, emergencyCall, next, proceed

    /// The accent on this key means one thing: pressing it submits to the app.
    var submits: Bool {
        switch self {
        case .standard, .next, .proceed: return false
        default: return true
        }
    }
}
