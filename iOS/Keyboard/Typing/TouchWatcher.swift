import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tells when fingers are on a view without taking part in what they do. A
/// button in a scroll view only learns of a touch after a delay.
struct TouchWatcher: UIGestureRecognizerRepresentable {
    let changed: (_ isDown: Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer(target: nil, action: nil)
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.changed = changed
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
        recognizer.changed = changed
    }

    final class Recognizer: UIGestureRecognizer {
        var changed: ((Bool) -> Void)?
        private var down: Set<UITouch> = []

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            down.formUnion(touches)
            changed?(true)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

        private func lift(_ touches: Set<UITouch>) {
            down.subtract(touches)
            guard down.isEmpty else { return }
            // Never recognized, so it can't get in the way of the others.
            state = .failed
            changed?(false)
        }

        override func reset() {
            super.reset()
            guard !down.isEmpty else { return }
            down = []
            changed?(false)
        }
    }
}
