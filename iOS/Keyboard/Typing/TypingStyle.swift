import SwiftUI
import UIKit

/// The typing layer's colours. Orange is voice and whatever is selected;
/// blue is only the return key that submits; teal is a spoken command.
enum TypingColor {
    static let key = dynamic(0xFFFFFF, 0x57585E)
    static let keyPressed = dynamic(0xD4D7DC, 0x74757C)
    static let function = dynamic(0xABB0BA, 0x3E4046)
    static let functionPressed = dynamic(0xFFFFFF, 0x57585E)
    static let submit = dynamic(0x0866DA, 0x1470E6)
    static let submitPressed = dynamic(0x0656B8, 0x3D8AEC)
    static let ink = dynamic(0x131313, 0xFFFFFF)
    static let voice = dynamic(0xED5826, 0xFF9869)
    static let recordingKey = dynamic(0xED5826, 0xED5826)
    /// Reads on the keyboard plate as well as on `selection`.
    static let command = dynamic(0x0A5F54, 0x7AEBD6)
    static let commandKey = dynamic(0x0E7C6E, 0x0E7C6E)
    /// Selected text on `selection`: dark enough on white to read.
    static let selected = dynamic(0xCB421B, 0xFF9869)
    static let selection = dynamic(0xFFFFFF, 0x1D1E21)
    /// What space takes, where `selection` is already the surface.
    static let spaceWord = dynamic(0xFCE6DD, 0x54301F)
    static let spaceWordInk = dynamic(0xB23614, 0xFFA077)
    static let wordPressed = dynamic(0xE3E5E9, 0x3E4046)
    /// Between rows and keys that belong together.
    static let rule = UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 1 : 0, alpha: 0.09) }
    static let secondary = dynamic(0x565960, 0xBABCC5)
    static let edge = UIColor { UIColor(white: 0, alpha: $0.userInterfaceStyle == .dark ? 0.45 : 0.30) }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> UIColor {
        UIColor { hex($0.userInterfaceStyle == .dark ? dark : light) }
    }

    private static func hex(_ value: UInt32) -> UIColor {
        UIColor(
            red: CGFloat(value >> 16 & 0xFF) / 255,
            green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum TypingMetrics {
    static let barHeight: CGFloat = 48
    /// Between the mode and the first word.
    static let barFade: CGFloat = 8
    static let keyRadius: CGFloat = 9
    /// The four key rows and the inset under them.
    static let keysHeight = KeyboardMetrics.height - barHeight
    static let bottomRowHeight = KeyLayout.rowHeight + KeyLayout.bottomInset
}
