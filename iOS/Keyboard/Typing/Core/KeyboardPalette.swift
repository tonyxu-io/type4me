/// The keyboard's colors, for both the typing and the voice layer.
/// `TypingColor` turns them into UIKit colors; `PaletteTests` checks their
/// contrast. `AccentBlue` is the one accent.
enum KeyboardPalette {
    /// What the system draws behind the keys, roughly. Only for solid strips
    /// over the bar, and to check what is drawn straight on it.
    static let plate = PaletteColor(light: 0xD1D4DA, dark: 0x292929)

    static let key = PaletteColor(light: 0xFFFFFF, dark: 0x57585E)
    static let keyPressed = PaletteColor(light: 0xD4D7DC, dark: 0x74757C)
    static let function = PaletteColor(light: 0xABB0BA, dark: 0x3E4046)
    static let functionPressed = PaletteColor(light: 0xFFFFFF, dark: 0x57585E)
    /// Behind white words: the return key that submits, and a target the
    /// finger has reached.
    static let submit = AccentBlue.fill
    static let submitPressed = AccentBlue.fillPressed

    static let ink = PaletteColor(light: 0x131313, dark: 0xFFFFFF)
    static let secondary = PaletteColor(light: 0x565960, dark: 0xCDCFD6)

    /// Shapes only: the mic and the waveform.
    static let voice = PaletteColor(light: AccentBlue.fill.light, dark: AccentBlue.text.dark)
    /// The idle mic is a blue glyph on a plain key; recording fills the key.
    static let recordingKey = AccentBlue.fill
    /// Selected text on `selection`.
    static let selected = AccentBlue.text
    static let selection = PaletteColor(light: 0xFFFFFF, dark: 0x1D1E21)
    /// Accent words straight on the plate, which is darker than `selection`.
    static let accentOnPlate = AccentBlue.text
    /// What went wrong, straight on the plate.
    static let error = PaletteColor(light: 0xA3261B, dark: 0xFF8C7D)
    /// What space takes, where `selection` is already the surface.
    static let spaceWord = PaletteColor(light: 0xE1ECFF, dark: 0x1E3A66)
    static let spaceWordInk = AccentBlue.text
    static let wordPressed = PaletteColor(light: 0xE3E5E9, dark: 0x3E4046)
}
