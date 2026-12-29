import SwiftUI

/// Visual tokens matching the Mac `TF` settings palette, so the iPhone app
/// reads as the same product as the Mac window.
enum T4 {
    static let background = Color(Palette.background)
    static let formBackground = Color(Palette.formBackground)
    static let card = Color(Palette.card)
    static let cardAlt = Color(Palette.cardAlt)
    static let control = Color(Palette.control)
    static let ink = Color(Palette.ink)
    static let secondary = Color(Palette.secondary)
    static let tertiary = Color(Palette.tertiary)
    /// `TF.settingsBorder`: ink at 7.5 %.
    static let border = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.075) : UIColor(white: 0, alpha: 0.075) })
    static let separator = border
    static let accent = Color(Palette.accent)
    static let accentFill = Color(Palette.accentFill)
    static let amber = Color(Palette.amber)
    static let amberSoft = Color(hex: 0xF0B852)
    static let recording = Color(Palette.recording)
    static let success = Color(Palette.success)
    static let switchOn = Color(Palette.switchOn)
    static let controlOutline = Color(Palette.controlOutline)
    static let capsule = Bar.background

    static let cornerCard: CGFloat = 20
}

/// A design size that grows and shrinks with the text size set in iOS, which
/// `.system(size:)` alone doesn't.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight?
    private let design: Font.Design?

    init(size: CGFloat, weight: Font.Weight?, design: Font.Design?) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: Self.style(for: size))
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }

    /// The system style nearest in size: large titles grow less than small text.
    private static func style(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12: .caption2
        case ..<13: .caption
        case ..<15: .footnote
        case ..<16: .subheadline
        case ..<19: .body
        case ..<21: .title3
        case ..<26: .title2
        case ..<31: .title
        default: .largeTitle
        }
    }
}

extension View {
    func scaledFont(_ size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }
}

/// The Mac Home canvas: a faint dot grid behind the cards. Drawn once into
/// a small tile and repeated, so scrolling never re-rasterises thousands of
/// dots.
struct DottedCanvas: View {
    var base = T4.background
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Image(uiImage: Self.tile(dark: colorScheme == .dark)), scale: 1))
            .background(base)
            .ignoresSafeArea()
    }

    private static var cache: [Bool: UIImage] = [:]

    private static func tile(dark: Bool) -> UIImage {
        if let cached = cache[dark] { return cached }
        let step: CGFloat = 11
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: step, height: step), format: format).image { context in
            UIColor(white: dark ? 1 : 0, alpha: dark ? 0.07 : 0.075).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: step / 2 - 0.75, y: step / 2 - 0.75, width: 1.5, height: 1.5))
        }
        cache[dark] = image
        return image
    }
}

/// The TypeX mark: a sound wave (ink) that ends in a text cursor (teal). Drawn
/// by scripts/generate-ios-app-icons.py.
struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Image("MarkGlyph")
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(T4.ink)
            Image("MarkDot")
                .resizable()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Section heading above a card, as in the Mac settings pages: the title is
/// a label for the group, not one of its choices.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(20, weight: .bold)
                    .foregroundStyle(T4.ink)
                if let subtitle {
                    Text(subtitle)
                        .scaledFont(13)
                        .foregroundStyle(T4.tertiary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The glass symbol a settings row starts with. Only decoration: the row's
/// words say the same.
struct RowSymbol: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(T4.ink)
            .frame(width: 30, height: 30)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A settings row that does something: a glass symbol, what it does and a line
/// about it.
struct ActionRow: View {
    enum Accessory { case none, chevron, progress }

    let symbol: String
    let title: String
    let detail: String
    var accessory = Accessory.chevron
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            RowSymbol(symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(T4.ink)
                Text(detail)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(T4.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            switch accessory {
            case .none: EmptyView()
            case .progress: ProgressView()
            case .chevron:
                Image(systemName: "chevron.right")
                    .scaledFont(13, weight: .semibold)
                    .foregroundStyle(T4.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled || accessory == .progress ? 1 : 0.4)
        .contentShape(Rectangle())
    }
}

/// Small grey "内置" style badge from the Mac mode list.
struct T4Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .scaledFont(11, weight: .semibold)
            .foregroundStyle(T4.tertiary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(T4.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    init(_ color: PaletteColor) {
        self.init(light: color.light, dark: color.dark)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// The app's switch: green when on, the system's grey when off, with a white
/// thumb that stands out on both. `RootView` applies it to every `Toggle`;
/// under the app's blue tint a switch would look like a selection.
struct T4SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(T4.switchOn)
    }
}

/// A form row's name and its current value.
struct ValueRow: View {
    let title: String
    let value: String
    var symbol: String?

    init(_ title: String, value: String, symbol: String? = nil) {
        self.title = title
        self.value = value
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 12) {
            if let symbol { RowSymbol(symbol) }
            LabeledContent(title) {
                Text(value).foregroundStyle(T4.secondary)
            }
        }
    }
}

/// Full-width primary action: blue Liquid Glass capsule.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(17, weight: .semibold)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Capsule())
            .glassEffect(.regular.tint(T4.accentFill).interactive(), in: Capsule())
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

/// Full-width secondary action: clear Liquid Glass capsule.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(16, weight: .medium)
            .foregroundStyle(T4.ink)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(T4.card, in: shape)
            .overlay(shape.strokeBorder(T4.border, lineWidth: 1))
    }
}

extension View {
    func t4Card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }
}
