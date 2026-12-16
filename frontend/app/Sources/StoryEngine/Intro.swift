import AppKit
import SwiftUI

// The launch intro, Reader v2 (docs/design/flow/intro/r3-reader.html, README "Round 3: Reader v2"), over the start screen it
// hands off to, on every launch: the reader reads the app's name at 2x, the scene reaching the window's edges, then pulls back
// to the start screen (3.4 s of the intro's clock after the first frame; that clock runs IntroTiming.slow times slower than
// the prototype's, at the owner's request). Reduce Motion: none.
//
// The real StartScreen is live underneath from the first moving frame, its belt on the intro's clock (introBelt), so the
// handoff is to the same belt frame. The intro draws over it: Night covers on the headline (lifted a character at a time)
// and the CTA row, and the box: its frame, title and body drawn here (IntroRender.swift), moving with the close-up. Once the
// pull-back is done and the tagline has let go, the box is the real one; the title card stays drawn over its right edge until
// it has left on the belt (as any card does), then the intro and its art are gone.

/// The intro's belt for BoxWindow: the belt time at `date`, so the live belt plays the frames the intro shows.
struct IntroBelt: Equatable {
    let u0: Double; let date: Date
    /// The belt at `date`: slowed with the intro until the intro is over (the end of the belt's second move).
    var motion: BoxMotion { var m = BoxMotion(); m.u = u0; m.slowTo = IntroTiming.doneU; return m }
}
private struct IntroBeltKey: EnvironmentKey { static let defaultValue: IntroBelt? = nil }
extension EnvironmentValues {
    var introBelt: IntroBelt? { get { self[IntroBeltKey.self] } set { self[IntroBeltKey.self] = newValue } }
}

private let emove = cubicBezier(0.76, 0, 0.24, 1), ein = cubicBezier(0.19, 1, 0.22, 1), edraw = cubicBezier(0.65, 0, 0.35, 1)
@inline(__always) private func cl(_ v: Double) -> Double { min(1, max(0, v)) }

/// Where StartScreen puts its pieces in a start-screen area of `size`, mirrored from its layout (the snapshot check compares).
struct IntroLayout {
    let size: CGSize, s: CGFloat, D: CGFloat
    let box: CGRect, titleRow: CGFloat
    let heroX: CGFloat, heroW: CGFloat
    let chars: [CGRect]               // the headline's characters, in reading order, as cover rects
    let cta: CGRect                   // the CTA and its hint

    init(size: CGSize, D: CGFloat) {
        self.size = size; self.D = D
        let s = StartScreen.scale(size)
        self.s = s
        func r(_ v: CGFloat) -> CGFloat { v.rounded() }
        let gap = min(48 * s, max(24, size.width - 1104 * s - 85)).rounded()
        let heroW = r(552 * s), boxW = r(552 * s), boxH = r(454 * s), pb = r(14 * s)
        let left = ((size.width - (heroW + gap + boxW)) / 2 * D).rounded() / D, top = ((size.height - (boxH + pb)) / 2 * D).rounded() / D
        box = CGRect(x: left + heroW + gap, y: top, width: boxW, height: boxH)
        titleRow = r(26 * s)
        heroX = left; self.heroW = heroW
        let lh = r(80 * s), heroH = 2 * lh + r(44 * s) + r(48 * s)
        let heroTop = top + (boxH - (heroH + pb)) / 2
        cta = CGRect(x: left - 4, y: heroTop + 2 * lh + r(44 * s) - 4, width: heroW + 8, height: r(48 * s) + 8)
        // each character from its pen position to the next; the two lines split midway between line 1's ink and line 2's
        let d = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: "HubotSans-ExtraLight",
                                                      kCTFontVariationAttribute: [0x7767_6874 as UInt32: 380]] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(d, 76 * s, nil)
        let asc = CTFontGetAscent(font), desc = CTFontGetDescent(font), lead = CTFontGetLeading(font)
        var out: [CGRect] = [], inks: [CGRect] = []
        for (i, text) in ["Pick the photos", "for your Story"].enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -3.42 * s]))
            let base = heroTop + CGFloat(i) * lh + (lh - (asc + desc + lead)) / 2 + asc
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            inks.append(CGRect(x: 0, y: base - ink.maxY, width: 0, height: ink.height))
            let n = text.utf16.count
            let xs = (0...n).map { CTLineGetOffsetForStringIndex(line, $0, nil) }
            for k in 0..<n { out.append(CGRect(x: left + xs[k], y: 0, width: xs[k + 1] - xs[k], height: 0)) }
        }
        let split = (inks[0].maxY + inks[1].minY) / 2, n0 = "Pick the photos".count
        chars = out.enumerated().map { k, c in
            var c = c
            if k == 0 || k == n0 { c.origin.x -= 12 * s; c.size.width += 12 * s }          // side bearings past the pen
            if k == n0 - 1 || k == out.count - 1 { c.size.width += 16 * s }
            return k < n0 ? CGRect(x: c.minX, y: heroTop - 30 * s, width: c.width, height: split - heroTop + 30 * s)
                          : CGRect(x: c.minX, y: split, width: c.width, height: heroTop + 2 * lh + 20 * s - split)
        }
    }
    /// The body's origin at the start screen (the box's lines and title row in, on whole device pixels as ConveyorLayerView
    /// snaps its parts).
    var body0: CGPoint {
        CGPoint(x: ((box.minX + 1) * D).rounded() / D, y: ((box.minY + titleRow + 1) * D).rounded() / D)
    }
    /// The conveyor's frame in the box: inside the lines, below the title row.
    var bodySize: CGSize { CGSize(width: box.width - 2, height: box.height - titleRow - 2) }
}

/// One intro: its layout, art and clock. Main thread.
@MainActor final class IntroRun {
    let layout: IntroLayout
    let art: IntroArt
    private let tagline = IntroTagline()
    let date0: Date
    private(set) var skipAt: Double?
    var monitor: Any?
    // the frame cache: one content frame per 1/30 s
    private var k = -1, cache = Frame.Images()
    // debug: frame times (AFTERIMG_INTRO_LOG)
    var log: [String]?

    init(layout: IntroLayout, art: IntroArt, date0: Date) {
        self.layout = layout; self.art = art; self.date0 = date0
        if ProcessInfo.processInfo.environment["AFTERIMG_INTRO_LOG"] != nil { log = [] }
    }

    var belt: IntroBelt { IntroBelt(u0: IntroTiming.u0, date: date0) }
    /// The intro's clock (ms) at `date`: the screen's, slowed.
    func t(_ date: Date) -> Double { date.timeIntervalSince(date0) * 1000 / IntroTiming.slow }
    var pullAt: Double { min(IntroTiming.pullAt, skipAt ?? .infinity) }
    /// Return, a key, a click: straight to the pull-back (before it).
    func skip(at t: Double) { if t < pullAt { skipAt = max(0, t) } }
    /// ms into the pull-back and the start screen's entrance: on the intro's clock, or after a skip on the screen's, so a skip
    /// still settles in 0.9 s.
    func pulled(_ t: Double) -> Double { (t - pullAt) * (skipAt == nil ? 1 : IntroTiming.slow) }
    /// The intro's end on its clock: the title card has left the box on the belt's second move.
    var doneAt: Double { IntroTiming.doneU - IntroTiming.u0 }
    /// The start screen's own box takes over once the close-up is gone, the belt has resolved and the brackets are dark: only
    /// the title card's layer (and the tagline) still draw, over its live belt.
    func swapped(_ t: Double) -> Bool {
        let tq = IntroTiming.tick(t)
        return pulled(t) >= IntroTiming.pull && art.frontDone(tq) && art.fittingsLevel(tq) == 0
    }

    struct Frame {
        struct Images {
            var crisp: CGImage?                       // the close-up: every part, a pixel a font pixel
            var under: CGImage?                       // at the start screen's resolution: the lit brackets (under the belt)
            var belt: CGImage?                        //   the belt: through the front, then as the start screen draws it
            var over: (image: CGImage, at: CGPoint)?  //   the title card's layer (points from the body's origin)
            var tag: CGImage?
        }
        var t: Double, P: Double, z: CGFloat, B: CGPoint, mix: Double
        var swapped: Bool, entrance: Double       // ms into the start screen's entrance
        var wide: Double                          // how far the close-up still reaches past the box's sides (1: to the window's edges)
        var img: Images
        var tagAt: CGPoint, tagScale: CGFloat
    }

    /// Everything the overlay shows at t (ms since the intro began).
    func frame(_ t: Double, forceSwap: Bool? = nil) -> Frame {
        let L = layout, s = L.s
        let pt = pulled(t)
        let P = pt <= 0 ? 0 : pt >= IntroTiming.pull ? 1 : emove(cl(pt / IntroTiming.pull))
        let swapped = forceSwap ?? self.swapped(t)
        // the box: the reader at 2x on the area's centre line (as the prototype's stage), pulled back to the start screen's box
        let o1 = L.body0
        let o2 = CGPoint(x: ((L.size.width / 2 - 2 * art.RX) * L.D).rounded() / L.D, y: ((L.size.height / 2 - 20 - 2 * 188) * L.D).rounded() / L.D)
        // pulled back, exactly the start screen's box (its lines on the live box's own)
        let z = P == 1 ? s : 2 + (s - 2) * P
        let Bc = CGPoint(x: o2.x - 2 / s * 1, y: o2.y - 2 / s * (L.titleRow + 1))
        let B = P == 1 ? L.box.origin : CGPoint(x: Bc.x + (L.box.minX - Bc.x) * P, y: Bc.y + (L.box.minY - Bc.y) * P)
        // the tagline: 2 pt a font pixel above the reader in the close-up, then where the box's label sits (11 or 22 pt)
        let tl = IntroTagline.left(rx: art.RX), sF = BoxWindow.mono(s) / 11
        let tc = CGPoint(x: o2.x + 2 * tl, y: o2.y + 2 * 36)
        let tf = CGPoint(x: o1.x + ((275 * s - CGFloat(IntroTagline.W - 2) * sF / 2) * L.D).rounded(.down) / L.D,
                         y: o1.y + (BoxWindow.labelTop(s) * L.D).rounded() / L.D)
        // the close-up's sides draw in to the box's in the pull-back's first moments: gone before the headline comes in
        var fr = Frame(t: t, P: P, z: z, B: B, mix: P, swapped: swapped, entrance: pt,
                       wide: 1 - emove(cl(pt / IntroTiming.heroIn)), img: .init(),
                       tagAt: CGPoint(x: tc.x + (tf.x - tc.x) * P, y: tc.y + (tf.y - tc.y) * P), tagScale: 2 + (sF - 2) * P)
        let tq = IntroTiming.tick(t), kk = Int((tq * 0.03 * IntroTiming.slow).rounded()) * 4 + (swapped ? 1 : 0) + (fr.mix > 0 ? 2 : 0)
        if kk != k {
            k = kk
            let c0 = CACurrentMediaTime(), u = IntroTiming.u(t), p = Double(s * L.D), f = p / 2
            let bw = Int((L.bodySize.width * L.D).rounded()), bh = Int((L.bodySize.height * L.D).rounded())
            var c = Frame.Images()
            if !swapped && fr.mix < 1 { art.render(tq, wide: fr.wide > 0); c.crisp = art.image(wide: fr.wide > 0) }
            if swapped || fr.mix > 0 {
                if !swapped && art.fittingsLevel(tq) > 0 { art.render(tq, .fittings); c.under = art.boxed(p: p, rect: (0, 0, bw, bh)) }
                if !swapped && !art.frontDone(tq) { art.render(tq, [.belt, .title]); c.belt = art.boxed(p: p, rect: (0, 0, bw, bh)) }
                else {
                    if !swapped { c.belt = belt(u, w: bw, h: bh) }
                    art.render(tq, .title)
                    if let r = art.titleRect {
                        let x0 = max(0, Int((Double(r.x) * f).rounded(.down))), x1 = min(bw, Int((Double(r.x + r.w) * f).rounded(.up)))
                        let y0 = max(0, Int((Double(r.y) * f).rounded(.down))), y1 = min(bh, Int((Double(r.y + r.h) * f).rounded(.up)))
                        if x1 > x0 && y1 > y0 {
                            c.over = (art.boxed(p: p, rect: (x0, y0, x1 - x0, y1 - y0)), CGPoint(x: CGFloat(x0) / L.D, y: CGFloat(y0) / L.D))
                        }
                    }
                }
            }
            c.tag = tagline.image(tq, rx: art.RX, hw: art.HW)
            cache = c
            log?.append(String(format: "render %.3f %.2f", t, (CACurrentMediaTime() - c0) * 1000))
        }
        fr.img = cache
        return fr
    }

    /// The start screen's belt at belt time u, drawn by ConveyorCanvas itself (so it is the start screen's to the pixel), into
    /// one image a frame, `w` x `h` device pixels. A Canvas in the pull-back would be redrawn at every step of its scale, and
    /// those drawings stay in the app's footprint for a while (about 100 MB at 2x, measured).
    private func belt(_ u: Double, w: Int, h: Int) -> CGImage {
        let L = layout, items = ConveyorCanvas.items(art.art, u: u, dragK: 0).filter { u >= 0 || $0.key != "sweep" }
        let r = ImageRenderer(content: ConveyorCanvas(items: items, scale: art.art.scale, layout: L.s)
            .frame(width: L.bodySize.width, height: L.bodySize.height))
        return IntroArt.cgImage(w, h) { buf in
            guard let g = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            g.scaleBy(x: L.D, y: L.D)
            r.render { _, draw in draw(g) }
        }
    }

    func writeLog() {
        guard let log, let path = ProcessInfo.processInfo.environment["AFTERIMG_INTRO_LOG"] else { return }
        try? log.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}

/// The overlay at one moment.
struct IntroOverlay: View {
    let run: IntroRun
    let f: IntroRun.Frame

    var body: some View {
        let L = run.layout, s = L.s
        let e = f.entrance
        let lift = { (delay: Double) -> Double in 1 - ein(cl((e - delay) / 260)) }    // a cover's opacity: the piece fading in
        ZStack(alignment: .topLeading) {
            if !f.swapped { cover(L.box, 1) }
            ForEach(Array(L.chars.enumerated()), id: \.offset) { k, r in cover(r, lift(IntroTiming.heroIn + 11 * Double(k))) }
            cover(L.cta, lift(560))
            if !f.swapped { box(L, s) }
            if f.swapped, let o = f.img.over {
                Image(decorative: o.image, scale: L.D).interpolation(.none)
                    .frame(width: CGFloat(o.image.width) / L.D, height: CGFloat(o.image.height) / L.D)
                    .offset(x: o.at.x, y: o.at.y)
                    .frame(width: L.bodySize.width, height: L.bodySize.height, alignment: .topLeading).clipped()
                    .offset(x: L.body0.x, y: L.body0.y)
            }
            if let tag = f.img.tag {
                Image(decorative: tag, scale: 1).resizable().interpolation(.none)
                    .frame(width: CGFloat(tag.width) * f.tagScale, height: CGFloat(tag.height) * f.tagScale)
                    .offset(x: f.tagAt.x, y: f.tagAt.y)
            }
        }
        .frame(width: L.size.width, height: L.size.height, alignment: .topLeading)
    }

    /// An image at the start screen's resolution, `at` points from the body's origin.
    private func device(_ img: CGImage, _ at: CGPoint) -> some View {
        Image(decorative: img, scale: run.layout.D).interpolation(.none)
            .frame(width: CGFloat(img.width) / run.layout.D, height: CGFloat(img.height) / run.layout.D)
            .offset(x: at.x, y: at.y)
    }

    @ViewBuilder private func cover(_ r: CGRect, _ o: Double) -> some View {
        if o > 0 { Rectangle().fill(Theme.night).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).opacity(o) }
    }

    /// The box, in the start screen's own box coordinates, scaled and placed for the moment: its body (the art), then its lines
    /// drawing in and its title, as BoxWindow draws them.
    private func box(_ L: IntroLayout, _ s: CGFloat) -> some View {
        let e = f.entrance, d0 = 360.0
        func line(_ delay: Double, _ dur: Double) -> CGFloat { CGFloat(edraw(cl((e - d0 - delay) / dur))) }
        let top = line(0, 110), left = line(0, 110), right = line(90, 110), bottom = line(90, 110), div = line(60, 140)
        let title = ein(cl((e - 560) / 260)), mark = (7 * s).rounded()
        let body = L.bodySize
        let crispSmooth = L.D == 1 && abs(f.z - 2) > 1e-6
        return ZStack(alignment: .topLeading) {
            if let c = f.img.crisp {   // the close-up: the body, and past its sides (`ex`, layout points) as the frame still reaches
                let ex = CGFloat(c.width - IntroArt.W0) / 4 * s, side = ex * CGFloat(f.wide)
                Image(decorative: c, scale: 1).resizable().interpolation(crispSmooth ? .medium : .none)
                    .frame(width: CGFloat(c.width) / 2 * s, height: 426 * s)
                    .offset(x: side - ex)
                    .frame(width: body.width + 2 * side, height: body.height, alignment: .topLeading).clipped()
                    .offset(x: 1 - side, y: L.titleRow + 1)
                    .opacity(1 - f.mix)
            }
            ZStack(alignment: .topLeading) {
                if f.mix > 0 {
                    ZStack(alignment: .topLeading) {
                        if let b = f.img.under { device(b, .zero) }
                        if let b = f.img.belt { device(b, .zero) }
                        if let o = f.img.over { device(o.image, o.at) }
                    }
                    .frame(width: body.width, height: body.height, alignment: .topLeading)
                    .opacity(f.mix)
                }
            }
            .frame(width: body.width, height: body.height, alignment: .topLeading).clipped()
            .offset(x: 1, y: L.titleRow + 1)
            // BoxWindow's chrome, at rest
            VStack(spacing: 0) {
                ZStack {
                    Text("Waiting for a folder").font(Theme.mono(BoxWindow.mono(s)))
                        .tracking(Theme.monoTracking * BoxWindow.mono(s) / 11).foregroundStyle(Theme.bone)
                    Rectangle().fill(Theme.paper).frame(width: mark, height: mark)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, (10 * s).rounded())
                }
                .frame(height: L.titleRow).opacity(title)
                Rectangle().fill(Theme.bone).frame(height: 1).scaleEffect(x: div, y: 1, anchor: .leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 1)
            Rectangle().fill(Theme.bone).frame(width: L.box.width, height: 1).scaleEffect(x: top, y: 1, anchor: .leading)
            Rectangle().fill(Theme.bone).frame(width: 1, height: L.box.height).scaleEffect(x: 1, y: left, anchor: .top)
            Rectangle().fill(Theme.bone).frame(width: 1, height: L.box.height).scaleEffect(x: 1, y: right, anchor: .top)
                .offset(x: L.box.width - 1)
            Rectangle().fill(Theme.bone).frame(width: L.box.width, height: 1).scaleEffect(x: bottom, y: 1, anchor: .leading)
                .offset(y: L.box.height - 1)
        }
        .frame(width: L.box.width, height: L.box.height, alignment: .topLeading)
        .scaleEffect(f.z / s, anchor: .topLeading)
        .offset(x: f.B.x, y: f.B.y)
    }
}

/// The start screen with the launch intro over it, once a process (RootView's hook). Night until the intro's art is ready.
struct IntroGate<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(DropState.self) private var drop
    @State private var run: IntroRun?
    @State private var waiting = !IntroGate.played
    private static var played: Bool { get { introPlayed } set { introPlayed = newValue } }
    private struct Key: Equatable { let size: CGSize; let D: CGFloat }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if !waiting || reduceMotion {
                    content().environment(\.introBelt, run?.belt)
                } else {
                    Theme.night
                }
                if let run {
                    TimelineView(.animation) { tl in
                        let t = run.t(tl.date)
                        if t < 0 {
                            Theme.night         // the lead: the start screen mounts and builds its belt under this
                        } else {
                            let _ = run.log?.append(String(format: "frame %.3f", CACurrentMediaTime() * 1000))   // as the update starts
                            let f = run.frame(t)
                            IntroOverlay(run: run, f: f)
                                .contentShape(Rectangle())
                                .onTapGesture { run.skip(at: run.t(Date())) }
                                .allowsHitTesting(f.P == 0)
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .task(id: Key(size: geo.size, D: displayScale)) { await play(geo.size) }
        }
        .onChange(of: drop.over || drop.dropped) { if drop.over || drop.dropped { finish() } }
        .onAppear {
            guard waiting else { return }
            IntroLaunch.mark("first frame")
            DispatchQueue.main.async { IntroLaunch.moveForTest() }
        }
    }

    /// Prepares the art off the main thread once the size holds, then plays until the title card has left the box.
    private func play(_ size: CGSize) async {
        if run != nil { finish(); return }                      // a resize or a move to another screen mid-intro: straight to the start screen
        guard waiting, !reduceMotion, size.width > 0 else { finish(); return }
        let env = ProcessInfo.processInfo.environment["AFTERIMG_INTRO"]
        if env == "off" { finish(); return }
        try? await Task.sleep(for: .milliseconds(30))           // a new window is laid out at the default size first
        if Task.isCancelled { return }
        let D: CGFloat = displayScale > 1.5 ? 2 : 1
        let layout = IntroLayout(size: size, D: D)
        let art = await Task.detached(priority: .userInitiated) { () -> IntroArt? in
            guard let a = ConveyorArt.load(layout: layout.s, screen: D) else { return nil }
            return IntroArt(art: a, width: size.width)
        }.value
        if Task.isCancelled { return }
        guard let art else { finish(); return }                 // no bundle art (swift run): the start screen as is
        IntroGate.played = true
        // the intro's clock starts after a lead under Night: the start screen mounts, and its box loads the art (cached by now)
        // and builds its belt's tracks (about 10 ms on the main thread), before the first moving frame
        let lead = 0.16
        let r = IntroRun(layout: layout, art: art, date0: Date().addingTimeInterval(lead))
        _ = r.frame(IntroTiming.pullAt + IntroTiming.pull / 2)   // under Night: the pull-back's first frame would draw cold (a missed refresh, measured)
        r.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak r] e in
            guard let r, r.frame(r.t(Date())).P == 0 else { return e }
            r.skip(at: r.t(Date()))
            return e.modifierFlags.contains(.command) ? e : nil      // ⌘O opens the panel (and ⌘Q quits); other keys only skip
        }
        run = r
        waiting = false
        IntroLaunch.mark("intro mounts at \(Int(size.width))x\(Int(size.height)) pt, \(Int(D))x, layout \(String(format: "%.3f", layout.s))")
        do { try await Task.sleep(for: .milliseconds(r.doneAt * IntroTiming.slow + 1000 * lead)) } catch {}
        finish()
    }

    private func finish() {
        Warm.start()    // the first scan's engine and model, once the intro is over (or at once without one): Warm.swift
        guard let r = run else { waiting = false; return }
        if let m = r.monitor { NSEvent.removeMonitor(m) }
        r.monitor = nil
        r.writeLog()
        IntroLaunch.mark("intro done")
        run = nil
        waiting = false
        // the intro's frames are freed once the window has drawn without them; hand the allocator's freed pages back (about
        // 30 MB at 2x, measured), so nothing of the intro stays in the app's footprint
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    }
}
@MainActor var introPlayed = false        // also set by Snapshot.run: its start screen is the one after the intro

/// Launch timing for the debug log (AFTERIMG_INTRO_LOG): ms from the process's start.
@MainActor enum IntroLaunch {
    /// Measuring only (with AFTERIMG_INTRO_LOG): AFTERIMG_INTRO_SCREEN=2 or 2max puts the window on a 2x screen (1240 x 820 or
    /// filling it), 1max fills a 1x screen, as a new window doesn't always open where its saved frame says.
    static func moveForTest() {
        let env = ProcessInfo.processInfo.environment
        guard env["AFTERIMG_INTRO_LOG"] != nil, let want = env["AFTERIMG_INTRO_SCREEN"] else { return }
        guard let w = NSApp.windows.first(where: \.isVisible) ?? NSApp.windows.first(where: { $0.contentView != nil }),
              let s = NSScreen.screens.first(where: { $0.backingScaleFactor == (want == "1max" ? 1 : 2) }) else { mark("no window to move"); return }
        let v = s.visibleFrame
        w.setFrame(want.hasSuffix("max") ? v : CGRect(x: v.midX - 620, y: v.midY - 410, width: 1240, height: 820), display: true)
        mark("moved for the test")
    }

    static func mark(_ what: String) {
        guard let path = ProcessInfo.processInfo.environment["AFTERIMG_INTRO_LOG"] else { return }
        var kp = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &kp, &size, nil, 0)
        let st = kp.kp_proc.p_un.__p_starttime
        let ms = (Date().timeIntervalSince1970 - (Double(st.tv_sec) + Double(st.tv_usec) / 1e6)) * 1000
        let wins = NSApp.windows.filter(\.isVisible).map { "\($0.frame) @\($0.backingScaleFactor)x" }.joined(separator: ", ")
        let line = String(format: "mark %@ %.1f  %@\n", what, ms, wins)
        if let h = FileHandle(forWritingAtPath: path + ".launch") { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
        else { try? line.write(toFile: path + ".launch", atomically: true, encoding: .utf8) }
    }
}

// MARK: snapshots

extension Snapshot {
    /// `StoryEngine --snapshot-intro <out dir> <scale>`: the intro at fixed moments of its clock, over the start screen pinned to
    /// the same belt time, at the prototype's moments (and a skip, and the close-up reaching the window's edges); and the handoff
    /// checked against the start screen alone at several window sizes.
    static func runIntro(out: URL, scale: CGFloat) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let state = AppState()
        state.autosave = false
        let frame = 1000.0 / 30 / IntroTiming.slow          // one frame of the screen's 30 fps, in intro ms
        func make(_ win: CGSize) -> IntroRun? {
            let layout = IntroLayout(size: CGSize(width: win.width, height: win.height - TitleBar.height), D: scale)
            guard let a = ConveyorArt.load(layout: layout.s, screen: scale), let art = IntroArt(art: a, width: layout.size.width) else {
                FileHandle.standardError.write(Data("snapshot-intro: no conveyor art in the bundle\n".utf8)); exit(1)
            }
            return IntroRun(layout: layout, art: art, date0: Date())
        }
        func shot(_ run: IntroRun?, _ t: Double, _ win: CGSize, _ name: String, forceSwap: Bool? = nil, u: Double? = nil) {
            let f = run?.frame(t, forceSwap: forceSwap)
            let bu = u ?? run.map { _ in IntroTiming.u(t) } ?? 4000
            let v = VStack(spacing: 0) {
                TitleBar()
                ZStack(alignment: .topLeading) {
                    StartScreen(pinned: .init(u: bu, dragK: 0, p: 0, over: false))
                    if let run, let f, t < run.doneAt { IntroOverlay(run: run, f: f) }
                }
            }
            renderView(v.background(Theme.night).environment(state).environment(DropState()).preferredColorScheme(.dark),
                       size: win, scale: scale, to: out.appendingPathComponent("\(name).png"))
        }
        let win = CGSize(width: 1240, height: 820)
        if let a = ConveyorArt.load(layout: 1, screen: scale) {      // what the start screen's box builds as the intro's belt starts
            let c0 = CACurrentMediaTime(), b = BeltProgram(IntroBelt(u0: IntroTiming.u0, date: Date()).motion, at: Date(), moving: true)
            let c1 = CACurrentMediaTime()
            _ = ConveyorTracks(a, b.frames.map { ($0.u, $0.dragK) }, masked: a.loop.masked)
            print(String(format: "intro belt: BeltProgram %.1f ms (%d frames), ConveyorTracks %.1f ms", (c1 - c0) * 1000, b.frames.count, (CACurrentMediaTime() - c1) * 1000))
        }
        print(String(format: "intro clock: pull-back from %.0f to %.0f ms, %.0f to %.0f ms on the screen; a skip's pull-back %.0f ms on the screen",
                     IntroTiming.pullAt, IntroTiming.pullAt + IntroTiming.pull, IntroTiming.pullAt * IntroTiming.slow,
                     (IntroTiming.pullAt + IntroTiming.pull) * IntroTiming.slow, IntroTiming.pull))
        // every content frame of every way through, at each size, timed (no pictures): a trap or a slow frame shows here
        for w in [win, CGSize(width: 992, height: 656), CGSize(width: 1920, height: 1080), CGSize(width: 2000, height: 1300)] {
            for skip in [nil, 500.0, 2000.0] as [Double?] {
                guard let r = make(w) else { continue }
                if let skip { r.skip(at: skip) }
                var worst = (ms: 0.0, t: 0.0), n = 0
                for k in 0..<Int(r.doneAt / frame + 2) {
                    let t = (Double(k) + 0.015) * frame, c0 = CACurrentMediaTime()
                    _ = r.frame(t); n += 1
                    let ms = (CACurrentMediaTime() - c0) * 1000
                    if ms > worst.ms { worst = (ms, t) }
                }
                print(String(format: "sweep %@ %d columns past each side%@: %d frames, worst %.1f ms at t %.0f", "\(Int(w.width))x\(Int(w.height))",
                             r.art.E, skip.map { " skip@\(Int($0))" } ?? "", n, worst.ms, worst.t))
            }
        }
        // a skip settles (the box pulled back, the headline and the CTA in) this long after it, on the screen's clock
        for at in [100.0, 1000, 2400] {
            guard let r = make(win) else { continue }
            r.skip(at: at)
            var k = (at / frame).rounded(.up)
            while r.frame(k * frame).P < 1 || r.frame(k * frame).entrance < IntroTiming.heroIn + 11 * Double(r.layout.chars.count - 1) + 260 { k += 1 }
            print(String(format: "skip at %.0f: settled %.0f ms later on the screen", at, (k * frame - at) * IntroTiming.slow))
        }
        let T = [100, 300, 500, 700, 900, 1000, 1150, 1300, 1450, 1600, 1750, 1900, 2050, 2200, 2400, 2550, 2700, 2850, 3000, 3200, 3400]
        if let r = make(win) {
            for t in T { shot(r, Double(t), win, String(format: "full-%05d", t)) }
            shot(r, r.doneAt + 100, win, "full-end")
        }
        if let r = make(win) {   // a skip at 1 s: the pull-back from there, at the moments it had reached before the slow-down
            r.skip(at: 1000)
            for t in [1000, 1300, 1600, 1900, 2400, 3300] { shot(r, 1000 + Double(t - 1000) / IntroTiming.slow, win, String(format: "skip-%05d", t)) }
        }
        for w in [CGSize(width: 1920, height: 1080), win] {      // the close-up to the window's edges
            guard let r = make(w) else { continue }
            for t in [500, 1600, 2400, 2600, 2700] { shot(r, Double(t), w, String(format: "edge-%dx%d-%05d", Int(w.width), Int(w.height), t)) }
        }
        // the handoff, at each size: the moment the start screen's box takes over, drawn by the intro (a) and as the start screen
        // with the title card's layer over it (b); the start screen alone at that belt time (c); and just before the intro ends
        // (d), against the start screen alone (e)
        for w in [win, CGSize(width: 992, height: 656), CGSize(width: 1504, height: 949), CGSize(width: 1920, height: 1080),
                  CGSize(width: 2000, height: 1300), CGSize(width: 2048, height: 1280), CGSize(width: 2560, height: 1440),
                  CGSize(width: 2560, height: 1600)] {   // from 2000 x 1300 (layout 1.59) the 22 pt title and label
            let tag = "\(Int(w.width))x\(Int(w.height))"
            guard let r = make(w) else { continue }
            var k = 0.0
            while !r.swapped(k * frame) { k += 1 }
            let t = k * frame
            shot(r, t, w, "handoff-\(tag)-a-intro", forceSwap: false)
            shot(r, t, w, "handoff-\(tag)-b-live", forceSwap: true)
            shot(nil, t, w, "handoff-\(tag)-c-start", u: IntroTiming.u(t))
            // the pull-back's last moments, within 0.03 pt of the box at rest (its last frame, then 895, 899 and 899.9 ms in), whose
            // title row must already be the start screen's (hdiff.py, the row against c); a frame earlier it still moves 0.4 pt
            var kp = k
            while r.frame(kp * frame).P >= 1 { kp -= 1 }
            for (n, t) in [("p0", kp * frame), ("p895", IntroTiming.pullAt + 895), ("p899", IntroTiming.pullAt + 899), ("p899.9", IntroTiming.pullAt + 899.9)] {
                shot(r, t, w, "handoff-\(tag)-\(n)-intro", forceSwap: false)
            }
            let b = r.layout.box, D = scale
            try? "\(Int(b.minX * D)) \(Int((TitleBar.height + b.minY) * D)) \(Int(b.width * D)) \(Int((r.layout.titleRow + 1) * D))"
                .write(to: out.appendingPathComponent("handoff-\(tag)-title.txt"), atomically: true, encoding: .utf8)
            print(String(format: "handoff %@: t %.0f ms (%.0f on the screen), u %.1f", tag, t, t * IntroTiming.slow, IntroTiming.u(t)))
            shot(r, r.doneAt - 50, w, "end-\(tag)-d-intro")
            shot(nil, 0, w, "end-\(tag)-e-start", u: IntroTiming.u(r.doneAt - 50))
        }
        for j in 0..<4 {   // the start screen with each card under the reader, read
            shot(nil, 0, CGSize(width: 1920, height: 1080), "cards-1920x1080-\(j)", u: Double(j) * IntroTiming.P + 2400)
        }
        print("intro snapshots at \(Int(scale))x written to \(out.path)")
    }
}
