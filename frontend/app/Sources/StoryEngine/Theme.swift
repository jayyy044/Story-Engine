import CoreText
import SwiftUI

// The look: Terminal Atelier (docs/design/flow/terminal-atelier-v3.html). Night ground, Paper and
// Bone type, one Electric accent for fills, Signal only for "weak". Hubot Sans for display and UI,
// Departure Mono for data, labels and file names. Both fonts ship in the app (Resources/Fonts,
// registered by ATSApplicationFontsPath in Info.plist, so no font code runs at launch).
enum Theme {
    static let night = Color(hex: 0x0A0A0C)      // ground
    static let bone = Color(hex: 0xADACA6)       // secondary text and frames (8.7:1 on Night)
    static let paper = Color(hex: 0xFBFBF8)      // primary text (19:1 on Night)
    static let electric = Color(hex: 0x1515BD)   // fills and accent backgrounds only: 1.8:1 on Night, never text on Night
    static let electricText = Color(hex: 0x426BFF)   // text only: Electric's hue lightened to 4.50:1 on Night; the intro's tagline
    static let signal = Color(hex: 0xFFF06C)     // sparing: the "weak" highlight
    static let hair = Color(hex: 0x1A1A1F)       // hairlines, empty photo windows (not for text)
    static let rule = Color(hex: 0x2F2F35)       // rules, progress track (not for text)

    /// Hubot Sans at an exact weight on its variable axis (CSS weights: 380 display, 400 text, 500 buttons, 560 wordmark).
    static func sans(_ size: CGFloat, _ weight: CGFloat = 400) -> Font {
        let d = CTFontDescriptorCreateWithAttributes([
            kCTFontNameAttribute: "HubotSans-ExtraLight",                 // the file's upright default instance
            kCTFontVariationAttribute: [0x7767_6874 as UInt32: weight],     // 'wght'
        ] as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(d, size, nil))
    }
    /// Departure Mono: a pixel font drawn on an 11 pt grid, so 11 pt keeps it crisp.
    static func mono(_ size: CGFloat = 11) -> Font { .custom("DepartureMono-Regular", fixedSize: size) }
    static let monoTracking: CGFloat = 0.44      // .04em at 11 pt

    static let heading = sans(32)
    static let body = sans(15)
    static let small = sans(13)
    static let edge = mono()                     // file names, scores, labels
    static let count = sans(28).monospacedDigit()

    /// One column width for the running and failed screens.
    static let column: CGFloat = 640
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Main action: an Electric slab with Paper text (10.8:1), square like the prototype's CTA.
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.sans(15, 500))
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, 18).frame(minHeight: 40)
            .background(Rectangle().fill(Theme.electric))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// Secondary action: Paper text in a Bone outline, quiet. Dims when disabled.
struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.sans(14, 500))
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, 14).frame(minHeight: 32)
            .background(Rectangle().fill(configuration.isPressed ? Theme.hair : Theme.night))
            .overlay(Rectangle().strokeBorder(Theme.bone.opacity(0.6)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// Small text action in the mono style (title bar): Bone, Paper while pressed.
struct MonoButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.edge).tracking(Theme.monoTracking)
            .foregroundStyle(configuration.isPressed ? Theme.paper : Theme.bone)
            .contentShape(Rectangle())
    }
}

/// An error message: Paper mono text in a hairline box.
struct ErrorBox: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Theme.mono()).tracking(Theme.monoTracking).lineSpacing(3)
            .foregroundStyle(Theme.paper)
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Rectangle().fill(Theme.hair))
            .overlay(Rectangle().strokeBorder(Theme.rule))
    }
}
