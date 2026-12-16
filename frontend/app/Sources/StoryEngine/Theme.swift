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

/// Main action: an Electric slab with Paper text (10.8:1), square like the prototype's CTA. On hover a Paper face with
/// Electric text wipes in (Wipe). `width`: one fixed width, for a pair that must match (the loupe's).
struct PrimaryButton: ButtonStyle {
    var width: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        Wipe(label: configuration.label, font: Theme.sans(15, 500), plain: (Theme.paper, Theme.electric),
             lit: (Theme.electric, Theme.paper), outline: false, pad: 18, width: width, height: 40)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// Secondary action: Paper text in a Bone outline, quiet. On hover a Paper face with Night text wipes in (Wipe); `chosen`
/// holds that face, for the choice a set of similar images has made (Steps.swift). Dims when disabled.
struct QuietButton: ButtonStyle {
    var chosen = false
    var width: CGFloat? = nil
    var height: CGFloat = 32
    func makeBody(configuration: Configuration) -> some View {
        Wipe(label: configuration.label, chosen: chosen, font: Theme.sans(14, 500),
             plain: (Theme.paper, configuration.isPressed ? Theme.hair : Theme.night), lit: (Theme.night, Theme.paper),
             outline: true, pad: 14, width: width, height: height)
    }
}

/// The hover every Primary and Quiet button shares (the owner, 2026-12-16: "one theme everywhere", as the start screen's
/// CTA and the scan's Continue): the lit face wipes in from the trailing side over the plain one, on the CTA's curve. The
/// plain face is the button as it was, so nothing changes size. Disabled: dimmed, no hover. Reduce Motion: the faces swap.
/// The hover wipe's mask (the owner, 2026-12-16, from button-wipe-dither.html: the coarse one, 0.9 s): the lit face comes
/// in from the trailing side, its leading edge an ordered dither of 3 pt cells over a 24 pt band, the scan screen's
/// pixels. `progress` 0: nothing shows; 1: all of it.
struct DitherWipe: Shape {
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }
    static let animation = Animation.timingCurve(0.19, 1, 0.22, 1, duration: 0.9)
    private static let cell: CGFloat = 3, band: CGFloat = 24
    private static let bayer: [[CGFloat]] = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]   // 4x4 thresholds

    func path(in r: CGRect) -> Path {
        var p = Path()
        let front = progress * (r.width + Self.band)          // the leading edge, from the trailing side
        let solid = min(max(front - Self.band, 0), r.width)    // behind the band, all of it shows
        if solid > 0 { p.addRect(CGRect(x: r.maxX - solid, y: r.minY, width: solid, height: r.height)) }
        guard front > solid else { return p }
        // in the band a cell shows once the front is past it by its threshold's share of the band
        let c = Self.cell
        for (j, y) in stride(from: r.minY, to: r.maxY, by: c).enumerated() {
            for (i, x) in stride(from: r.minX, to: r.maxX, by: c).enumerated() {
                let d = r.maxX - x                             // this cell's distance from the trailing side
                guard d > solid, d <= front else { continue }
                if d <= front - Self.band * (Self.bayer[j % 4][i % 4] + 0.5) / 16 { p.addRect(CGRect(x: x, y: y, width: c, height: c)) }
            }
        }
        return p
    }
}

private struct Wipe: View {
    let label: ButtonStyleConfiguration.Label
    var chosen = false
    let font: Font
    let plain: (fg: Color, bg: Color)
    let lit: (fg: Color, bg: Color)
    let outline: Bool
    let pad: CGFloat
    let width: CGFloat?
    let height: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    var body: some View {
        let on = chosen || (hover && enabled)
        face(plain, outline: outline)
            .overlay {
                // at rest the mask is empty, so no sliver of the lit face shows
                face(lit, outline: false)
                    .mask { DitherWipe(progress: on ? 1 : 0) }
                    .animation(reduceMotion ? nil : DitherWipe.animation, value: on)
                    .accessibilityHidden(true)   // one label to read, not two
            }
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
    private func face(_ c: (fg: Color, bg: Color), outline: Bool) -> some View {
        label.font(font).foregroundStyle(c.fg)
            .padding(.horizontal, pad).frame(width: width).frame(minHeight: height)
            .background(Rectangle().fill(c.bg))
            .overlay { if outline { Rectangle().strokeBorder(Theme.bone.opacity(0.6)) } }
    }
}

/// Bare text, no box (title bar; the loupe's arrows and zoom: "they don't need a box around them", the owner, 2026-12-16):
/// Bone, Paper on hover or press; dimmed when disabled. Mono 11 unless the label sets its font; the label's frame is the
/// hit area.
struct MonoButton: ButtonStyle {
    var font = Theme.edge, tracking = Theme.monoTracking   // a card's Leave out: the same quiet face in its sans
    func makeBody(configuration: Configuration) -> some View {
        MonoFace(label: configuration.label, pressed: configuration.isPressed, font: font, tracking: tracking)
    }
}

private struct MonoFace: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let font: Font
    let tracking: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        label
            .font(font).tracking(tracking)
            .foregroundStyle(enabled && (hover || pressed) ? Theme.paper : Theme.bone)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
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
