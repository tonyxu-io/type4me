enum ReturnKey: String, Codable {
    case standard, send, search, go, join, route, done, emergencyCall, next, proceed

    /// Blue means one thing: pressing this submits to the app.
    var submits: Bool {
        switch self {
        case .standard, .next, .proceed: return false
        default: return true
        }
    }
}
