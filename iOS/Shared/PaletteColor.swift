/// A color as plain light and dark values, so its contrast can be checked in
/// tests without a screen. See `Palette` (app) and `KeyboardPalette`.
struct PaletteColor: Equatable {
    let light: UInt32
    let dark: UInt32
}

/// The one accent of the app and the keyboard. Amber, red and green are left
/// for warnings, errors and success.
enum AccentBlue {
    /// Words, symbols and marks.
    static let text = PaletteColor(light: 0x1550B8, dark: 0x8AB8FF)
    /// Behind white words and symbols.
    static let fill = PaletteColor(light: 0x1F63D8, dark: 0x2F6FED)
    static let fillPressed = PaletteColor(light: 0x174EB0, dark: 0x174EB0)
}
