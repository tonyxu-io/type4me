import SwiftUI
import UIKit

/// `KeyboardPalette` as UIKit colors.
enum TypingColor {
    static let plate = dynamic(KeyboardPalette.plate)
    static let key = dynamic(KeyboardPalette.key)
    static let keyPressed = dynamic(KeyboardPalette.keyPressed)
    static let function = dynamic(KeyboardPalette.function)
    static let functionPressed = dynamic(KeyboardPalette.functionPressed)
    static let submit = dynamic(KeyboardPalette.submit)
    static let submitPressed = dynamic(KeyboardPalette.submitPressed)
    static let ink = dynamic(KeyboardPalette.ink)
    static let secondary = dynamic(KeyboardPalette.secondary)
    static let voice = dynamic(KeyboardPalette.voice)
    static let recordingKey = dynamic(KeyboardPalette.recordingKey)
    static let selected = dynamic(KeyboardPalette.selected)
    static let selection = dynamic(KeyboardPalette.selection)
    static let accentOnPlate = dynamic(KeyboardPalette.accentOnPlate)
    static let error = dynamic(KeyboardPalette.error)
    static let spaceWord = dynamic(KeyboardPalette.spaceWord)
    static let spaceWordInk = dynamic(KeyboardPalette.spaceWordInk)
    static let wordPressed = dynamic(KeyboardPalette.wordPressed)
    /// Between rows and keys that belong together.
    static let rule = UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 1 : 0, alpha: traits.accessibilityContrast == .high ? 0.4 : 0.09)
    }
    static let edge = UIColor { UIColor(white: 0, alpha: $0.userInterfaceStyle == .dark ? 0.45 : 0.30) }

    private static func dynamic(_ color: PaletteColor) -> UIColor {
        UIColor { hex($0.userInterfaceStyle == .dark ? color.dark : color.light) }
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
    /// Smaller things sit in larger ones: a key or a highlight, then a button
    /// or a card over the keys, then what holds words to read or pick from.
    static let keyRadius: CGFloat = 9
    static let panelRadius: CGFloat = 12
    static let paperRadius: CGFloat = 16
    /// The least a finger needs outside the letters.
    static let touchTarget: CGFloat = 44
    /// The four key rows and the inset under them.
    static let keysHeight = KeyboardMetrics.height - barHeight
    static let bottomRowHeight = KeyLayout.rowHeight + KeyLayout.bottomInset
}

extension View {
    /// A solid surface over the keys. With Increase Contrast it gets the same
    /// outline as the letter keys.
    func surface(_ color: UIColor, in shape: some InsettableShape) -> some View {
        background(Color(color), in: shape).modifier(ContrastOutline(shape: shape))
    }

    func panelSurface(_ color: UIColor, radius: CGFloat = TypingMetrics.panelRadius) -> some View {
        surface(color, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct ContrastOutline<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            if contrast == .increased {
                shape.strokeBorder(Color(TypingColor.ink), lineWidth: 1).allowsHitTesting(false)
            }
        }
    }
}
