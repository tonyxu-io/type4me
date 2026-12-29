import UIKit

/// Turns what fingers do on the keys into typing and dictation.
@MainActor
final class TypingKeys: KeyPlaneDelegate {
    private let model: KeyboardModel
    private let typing: TypingModel
    private weak var controller: KeyboardViewController?

    init(model: KeyboardModel, typing: TypingModel, controller: KeyboardViewController) {
        self.model = model
        self.typing = typing
        self.controller = controller
    }

    func keyPlane(_ view: KeyPlaneView, tapped key: Key, slips: [KeySlip]) {
        switch key {
        case .cancelRecording: model.cancelFromKey()
        case .finishRecording: model.finishFromKey()
        // Reached only through VoiceOver; fingers go through `globe`.
        case .globe: model.nextKeyboard()
        default: typing.tap(key, slips: slips)
        }
    }

    func keyPlane(_ view: KeyPlaneView, touched isDown: Bool) {
        if isDown { touched() }
        typing.touched(.keys, isDown: isDown)
    }

    /// The voice panel's buttons too.
    func touched() { controller?.keysTouched() }

    func keyPlaneMayMoveCursor(_ view: KeyPlaneView) -> Bool { typing.mayMoveCursor }

    func keyPlane(_ view: KeyPlaneView, movedCursorBy steps: Int) {
        typing.moveCursor(by: steps)
        KeyFeedback.playTick()
    }

    func keyPlane(_ view: KeyPlaneView, globe event: UIEvent) {
        controller?.handleInputModeList(from: view, with: event)
    }

    func keyPlaneMicDown(_ view: KeyPlaneView) {
        guard model.hasFullAccess else {
            model.explainFullAccess()
            return
        }
        typing.willRecord()
        KeyFeedback.prepareCrossing()
        model.micPressed()
    }

    func keyPlane(_ view: KeyPlaneView, micMovedBy dx: CGFloat) {
        model.micMoved(by: dx)
    }

    func keyPlane(_ view: KeyPlaneView, micUpAfter held: TimeInterval, cancelled: Bool) {
        model.micReleased(after: held, cancelled: cancelled)
    }

    func keyPlaneSpeakCommand(_ view: KeyPlaneView) {
        guard model.hasFullAccess else {
            model.explainFullAccess()
            return
        }
        typing.willRecord()
        model.startCommand()
    }
}

extension UITextDocumentProxy {
    /// UIKit promises an identifier, but may have none before the system has
    /// said that the keyboard appears. Reading that as a `UUID` would end the
    /// process, and with it the keyboard.
    var documentID: UUID? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        guard responds(to: getter) else { return nil }
        return perform(getter)?.takeUnretainedValue() as? UUID
    }

    /// False if either is unknown, as it may then be another field.
    func isIn(_ document: UUID?) -> Bool {
        document != nil && documentID == document
    }
}

/// The text field, as the typing layer sees it.
extension KeyboardModel: TypingTarget {
    var selected: String { proxy?.selectedText ?? "" }

    var textBefore: String { proxy?.documentContextBeforeInput ?? "" }

    var field: TypingField {
        guard let proxy else { return TypingField() }
        var field = TypingField(id: proxy.documentID)
        switch proxy.keyboardType ?? .default {
        case .emailAddress: field.kind = .email
        case .URL: field.kind = .url
        case .asciiCapable: field.kind = .latin
        case .numberPad, .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation: field.kind = .numeric
        default: field.kind = .text
        }
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: field.capitalization = .none
        case .words: field.capitalization = .words
        case .allCharacters: field.capitalization = .all
        default: field.capitalization = .sentences
        }
        switch proxy.returnKeyType ?? .default {
        case .send: field.returnKey = .send
        case .search, .google, .yahoo: field.returnKey = .search
        case .go: field.returnKey = .go
        case .join: field.returnKey = .join
        case .route: field.returnKey = .route
        case .done: field.returnKey = .done
        case .emergencyCall: field.returnKey = .emergencyCall
        case .next: field.returnKey = .next
        case .continue: field.returnKey = .proceed
        default: field.returnKey = .standard
        }
        field.returnNeedsText = proxy.enablesReturnKeyAutomatically ?? false
        field.hasText = proxy.hasText
        field.correctsWords = (proxy.textContentType ?? nil) == nil && (proxy.autocorrectionType ?? .default) != .no
        return field
    }
}
