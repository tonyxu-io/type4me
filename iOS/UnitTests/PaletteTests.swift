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
