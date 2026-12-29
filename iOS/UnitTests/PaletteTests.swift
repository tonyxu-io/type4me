import XCTest

final class PaletteTests: XCTestCase {
    /// Form rows use the system's own background: these are its dark values on
    /// a page and in a sheet.
    private let systemRows = [
        PaletteColor(light: 0xFFFFFF, dark: 0x1C1C1E),
        PaletteColor(light: 0xFFFFFF, dark: 0x2C2C2E),
    ]
    private var surfaces: [PaletteColor] {
        [Palette.background, Palette.formBackground, Palette.card, Palette.cardAlt, Palette.control] + systemRows
    }

    func testTextIsReadableOnEverySurfaceInLightAndDark() {
        let texts = [
            ("ink", Palette.ink), ("secondary", Palette.secondary), ("tertiary", Palette.tertiary),
            ("amber", Palette.amber), ("recording", Palette.recording), ("success", Palette.success),
            ("accent", Palette.accent),
        ]
        for (name, text) in texts {
            for surface in surfaces { assertContrast(text, surface, atLeast: 4.5, name) }
        }
    }

    func testSwitchThatIsOnStandsOutFromItsThumbAndItsRow() {
        let thumb = PaletteColor(light: 0xFFFFFF, dark: 0xFFFFFF)
        for other in [thumb, Palette.card] + systemRows {
            assertContrast(Palette.switchOn, other, atLeast: 3, "switchOn")
        }
    }

    func testUnselectedControlsAreVisible() {
        for surface in [Palette.card] + systemRows {
            assertContrast(Palette.controlOutline, surface, atLeast: 3, "controlOutline")
        }
    }

    func testKeyboardTextIsReadableWhereItIsDrawn() {
        let pairs: [(String, PaletteColor, [PaletteColor])] = [
            ("ink", KeyboardPalette.ink, [
                KeyboardPalette.key, KeyboardPalette.keyPressed, KeyboardPalette.function, KeyboardPalette.functionPressed,
                KeyboardPalette.selection, KeyboardPalette.wordPressed, KeyboardPalette.plate,
            ]),
            ("secondary", KeyboardPalette.secondary, [KeyboardPalette.key, KeyboardPalette.selection, KeyboardPalette.plate]),
            ("selected", KeyboardPalette.selected, [KeyboardPalette.selection]),
            ("accentOnPlate", KeyboardPalette.accentOnPlate, [KeyboardPalette.plate]),
            ("spaceWordInk", KeyboardPalette.spaceWordInk, [KeyboardPalette.spaceWord]),
            ("error", KeyboardPalette.error, [KeyboardPalette.plate]),
            ("white", PaletteColor(light: 0xFFFFFF, dark: 0xFFFFFF), [
                KeyboardPalette.submit, KeyboardPalette.submitPressed, KeyboardPalette.recordingKey, Palette.accentFill,
            ]),
        ]
        for (name, text, surfaces) in pairs {
            for surface in surfaces { assertContrast(text, surface, atLeast: 4.5, name) }
        }
    }

    func testMicStandsOutFromItsKey() {
        assertContrast(KeyboardPalette.voice, KeyboardPalette.key, atLeast: 3, "voice")
    }

    func testRecordingKeyStandsOutFromThePlateAndTheIdleKey() {
        assertContrast(KeyboardPalette.recordingKey, KeyboardPalette.plate, atLeast: 3, "recordingKey")
        XCTAssertNotEqual(KeyboardPalette.recordingKey, KeyboardPalette.key)
    }

    /// One blue for both the app and the keyboard, and errors stay apart from it.
    func testEveryAccentIsBlueAndErrorsAreNot() {
        func isBlue(_ hex: UInt32) -> Bool {
            let red = hex >> 16 & 0xFF, green = hex >> 8 & 0xFF, blue = hex & 0xFF
            return blue > green && green > red
        }
        let accents = [
            Palette.accent, Palette.accentFill, KeyboardPalette.submit, KeyboardPalette.submitPressed,
            KeyboardPalette.voice, KeyboardPalette.recordingKey, KeyboardPalette.selected,
            KeyboardPalette.accentOnPlate, KeyboardPalette.spaceWord, KeyboardPalette.spaceWordInk,
        ]
        for accent in accents { XCTAssertTrue(isBlue(accent.light) && isBlue(accent.dark), "\(accent)") }
        for error in [KeyboardPalette.error, Palette.recording] {
            XCTAssertFalse(isBlue(error.light) || isBlue(error.dark), "\(error)")
        }
    }

    private func assertContrast(
        _ first: PaletteColor, _ second: PaletteColor, atLeast minimum: Double, _ name: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (theme, a, b) in [("light", first.light, second.light), ("dark", first.dark, second.dark)] {
            XCTAssertGreaterThanOrEqual(
                contrast(a, b), minimum, "\(name) on #\(String(b, radix: 16)), \(theme)", file: file, line: line
            )
        }
    }

    private func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func linear(_ shift: UInt32) -> Double {
                let value = Double((hex >> shift) & 0xFF) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
        }
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
