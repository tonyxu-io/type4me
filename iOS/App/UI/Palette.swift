/// The app's colors as plain light and dark values, so `PaletteTests` can check
/// their contrast without a screen. `T4` turns them into SwiftUI colors.
///
/// Text colors read at 4.5:1 or better on every surface, controls at 3:1.
/// Do not dim them with `.opacity`; pick a quieter one instead.
enum Palette {
    /// `TF.settingsBg`
    static let background = PaletteColor(light: 0xF6F6F6, dark: 0x1A1A1A)
    /// Behind forms and lists. Their rows are the system's #1C1C1E in dark mode,
    /// which would melt into `background`.
    static let formBackground = PaletteColor(light: 0xF6F6F6, dark: 0x000000)
    /// `TF.settingsCard`
    static let card = PaletteColor(light: 0xFFFFFF, dark: 0x292929)
    /// `TF.settingsCardAlt`, the grey stats card on the Mac Home.
    static let cardAlt = PaletteColor(light: 0xEEEEEE, dark: 0x333333)
    /// `TF.settingsControl`
    static let control = PaletteColor(light: 0xF1F1F1, dark: 0x333333)

    /// `TF.settingsText`
    static let ink = PaletteColor(light: 0x131313, dark: 0xF0F0F0)
    /// `TF.settingsTextSecondary`
    static let secondary = PaletteColor(light: 0x4D4D4D, dark: 0xC7C7C7)
    /// `TF.settingsTextTertiary`
    static let tertiary = PaletteColor(light: 0x666666, dark: 0xB3B3B3)
    /// Links, selection and other marks. `accentFill` goes behind white words.
    static let accent = AccentBlue.text
    static let accentFill = AccentBlue.fill
    /// `TF.settingsAccentAmber`
    static let amber = PaletteColor(light: 0x8A590A, dark: 0xF0B852)
    /// `TF.settingsAccentRed`
    static let recording = PaletteColor(light: 0xB53629, dark: 0xFF8C7D)
    /// `TF.settingsAccentGreen`
    static let success = PaletteColor(light: 0x26733B, dark: 0x75D182)

    /// `TF.settingsSwitchOn`: the track of a switch that is on. The thumb is
    /// white in both appearances, so this must stay clear of white too.
    static let switchOn = PaletteColor(light: 0x2F9E4F, dark: 0x2F9E4F)
    /// Empty radio and check circles, and other marks for "off".
    static let controlOutline = PaletteColor(light: 0x808080, dark: 0x8E8E8E)
}
