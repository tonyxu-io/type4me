import Foundation

/// Text the user keeps for one tap, with places for today's date or their
/// address. Filled in on this phone when it goes into the field.
enum QuickPhrase {
    static let maxCount = 100
    static let maxLength = 500
    static let maxAddressLength = 200

    enum Variable: CaseIterable, Hashable {
        case date, time, weekday, address

        /// Either works, whatever the language of the interface.
        var names: (zh: String, en: String) {
            switch self {
            case .date: return ("日期", "date")
            case .time: return ("时间", "time")
            case .weekday: return ("星期", "weekday")
            case .address: return ("地址", "address")
            }
        }

        var name: String { L(names.zh, names.en) }
        var placeholder: String { "{\(name)}" }

        init?(_ name: some StringProtocol) {
            let name = name.trimmingCharacters(in: .whitespaces).lowercased()
            guard let match = Self.allCases.first(where: { [$0.names.zh, $0.names.en].contains(name) }) else { return nil }
            self = match
        }
    }

    struct Values {
        var address: String
        var now = Date()
        var timeZone = TimeZone.current
    }

    /// As kept: nothing around it, and not too long. nil for nothing.
    static func clean(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.count > maxLength ? nil : text
    }

    static func cleanAddress(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxAddressLength))
    }

    static func uses(_ variable: Variable, in phrase: String) -> Bool {
        parts(phrase).contains { $0 == .variable(variable) }
    }

    /// What goes into the field. nil when it asks for an address and there is
    /// none: a placeholder must never be sent to somebody.
    static func fill(_ phrase: String, with values: Values) -> String? {
        let parts = parts(phrase)
        let address = cleanAddress(values.address)
        if address.isEmpty, parts.contains(.variable(.address)) { return nil }
        let isChinese = isChinese(parts)
        return parts.map { part in
            switch part {
            case .text(let text): return text
            case .variable(.address): return address
            case .variable(let variable): return moment(variable, values, isChinese: isChinese)
            }
        }.joined()
    }

    /// As listed, where others may look on: enough to tell the phrases apart.
    /// Numbers as long as a phone number, mail addresses and the user's own
    /// address keep only their ends.
    static func masked(_ phrase: String, with values: Values) -> String {
        var values = values
        values.address = masked(address: cleanAddress(values.address))
        let text = fill(phrase, with: values) ?? phrase
        return text
            .replacing(#/([A-Za-z0-9])[A-Za-z0-9._%+\-]*@([A-Za-z0-9.\-]+\.[A-Za-z]{2,})/#) { "\($0.1)***@\($0.2)" }
            .replacing(#/(?<date>(?:19|20)[0-9]{2}[ \-](?:1[0-2]|0?[1-9])[ \-][0-9]{1,2}(?![0-9]))|[0-9](?:[ \-]?[0-9]){5,}[0-9Xx]/#) { match in
                // A date written in digits is no secret.
                match.date.map(String.init) ?? masked(number: String(match.output.0))
            }
    }

    /// 138****8000
    private static func masked(number: String) -> String {
        let digits = number.filter { $0 != " " && $0 != "-" }
        let start = digits.count < 11 ? 2 : 3, end = digits.count < 11 ? 2 : 4
        return "\(digits.prefix(start))****\(digits.suffix(end))"
    }

    private static func masked(address: String) -> String {
        address.isEmpty ? "" : address.prefix(min(6, address.count / 2)).trimmingCharacters(in: .whitespaces) + "****"
    }

    private enum Part: Equatable {
        case text(String)
        case variable(Variable)
    }

    /// Braces around anything else are just text.
    private static func parts(_ phrase: String) -> [Part] {
        var parts: [Part] = []
        var text = ""
        var rest = phrase[...]
        while let open = rest.firstIndex(where: isOpen) {
            text += rest[..<open]
            let inside = rest[rest.index(after: open)...]
            if let end = inside.firstIndex(where: { isOpen($0) || $0 == "}" || $0 == "｝" }), !isOpen(inside[end]), let variable = Variable(inside[..<end]) {
                if !text.isEmpty { parts.append(.text(text)) }
                text = ""
                parts.append(.variable(variable))
                rest = inside[inside.index(after: end)...]
            } else {
                text.append(rest[open])
                rest = inside
            }
        }
        text += rest
        return text.isEmpty ? parts : parts + [.text(text)]
    }

    private static func isOpen(_ character: Character) -> Bool { character == "{" || character == "｛" }

    /// The date reads like the words around it, not like the interface.
    private static func isChinese(_ parts: [Part]) -> Bool {
        let scalars = parts.flatMap { part -> [Unicode.Scalar] in
            if case .text(let text) = part { return Array(text.unicodeScalars) }
            return []
        }
        if scalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return true }
        if scalars.contains(where: { $0.properties.isAlphabetic }) { return false }
        return AppLanguage.current == .zh
    }

    private static func moment(_ variable: Variable, _ values: Values, isChinese: Bool) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: isChinese ? "zh_Hans_CN" : "en_US_POSIX")
        formatter.timeZone = values.timeZone
        switch variable {
        case .date: formatter.dateFormat = isChinese ? "yyyy年M月d日" : "MMMM d, yyyy"
        case .time: formatter.dateFormat = isChinese ? "HH:mm" : "h:mm a"
        case .weekday: formatter.dateFormat = "EEEE"
        case .address: return values.address
        }
        return formatter.string(from: values.now)
    }
}
