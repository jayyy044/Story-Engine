import AppKit
import ImageIO
import IOSurface
import QuartzCore
import SwiftUI

// The start screen's conveyor (docs/design/flow/terminal-atelier-v3.html, object `sort`, layout b), played from parts that
// tools/bake_card.py shades to ASCII at build time: per part and frame, each cell's glyph and alpha (Resources/Conveyor:
// conv.json and conv.bin). Nothing here decodes a photo or picks glyphs. At run time ConveyorArt draws those glyphs at the
// exact device-pixel size of the current layout, so the art keeps its ~180 columns at every window size; each frame places
// the parts by whole cells, and nearer parts hide the cells of farther ones, so every cell shows one glyph, as in the prototype.
//
// The live window plays it with Core Animation (ConveyorLayerView): every frame of the belt's 12-phase loop is worked out once,
// per art, into discrete keyframe animations on one layer per part, so the render server moves the belt and the app does no
// per-frame work. A drag only re-plans the next half second. Snapshots and Reduce Motion draw one moment with ConveyorCanvas.

/// The parts drawn for one layout scale on one screen scale, built off the main thread. Parts are placed in box-body points
/// (the 550 x 426 pt body at layout scale 1); the images hold `scale` device pixels per such point. Each image's pixels live in
/// an IOSurface, which the live layers show as is: Core Animation would copy a CGImage's pixels for the window server.
final class ConveyorArt: @unchecked Sendable {   // immutable after init
    struct Sheet: Decodable {
        let rect: [Double]; let n: Int; let occ: [[[Double]]]; let at: [[Double]]?
        let lin: [Double]?                    // per frame, how far its box filter blends toward linear light (absent: 0)
        let cells: [[Int]]; let off: Int      // each frame's cell range; its glyphs, then alphas, at `off` in conv.bin
    }
    struct Manifest: Decodable {
        let grid: [Double]
        let rx, cy, hw, hh, ds, bt, gt: Double
        let labels: [String]
        let glyphs: [[Int]]                   // per glyph, 11 rows; bit x: the font pixel at column x is inked
        let sheets: [String: Sheet]
    }
    let m: Manifest
    let layout: CGFloat                       // the start screen's layout scale
    let scale: CGFloat                        // device pixels per box-body point: layout x screen scale
    let frames: [String: [CGImage]]
    let surfaces: [ObjectIdentifier: IOSurface]   // each frame's pixels, by its image
    /// The belt's steady loop as keyframes (built once in load(); immutable after).
    private(set) var loop: ConveyorTracks!

    /// The latest art, while something shows it: an art no longer the current size is freed with the last view that held it.
    private static weak var latest: ConveyorArt?
    private static var baked: (m: Manifest, cells: Data)?
    private static let lock = NSLock()

    /// The art for a layout scale on a screen scale (1 or 2); call off the main thread.
    static func load(layout: CGFloat, screen: CGFloat,
                     from dir: URL? = Bundle.main.resourceURL?.appendingPathComponent("Conveyor")) -> ConveyorArt? {
        lock.lock(); defer { lock.unlock() }
        if let a = latest, a.layout == layout, a.scale == layout * screen { return a }
        if baked == nil, let dir, let json = try? Data(contentsOf: dir.appendingPathComponent("conv.json")),
           let m = try? JSONDecoder().decode(Manifest.self, from: json),
           let cells = try? Data(contentsOf: dir.appendingPathComponent("conv.bin")) { baked = (m, cells) }
        guard let (m, cells) = baked, let a = ConveyorArt(m, cells, layout: layout, scale: layout * screen) else { return nil }
        a.loop = ConveyorTracks(a, BoxMotion.loop)
        latest = a
        return a
    }

    private init?(_ m: Manifest, _ cells: Data, layout: CGFloat, scale: CGFloat) {
        let jobs = m.sheets.keys.sorted().flatMap { name in (0..<m.sheets[name]!.n).map { (name, $0) } }
        var out = [(CGImage, IOSurface)?](repeating: nil, count: jobs.count)
        out.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
                buf[i] = Self.draw(m, cells, m.sheets[jobs[i].0]!, jobs[i].1, p: Double(scale))
            }
        }
        var frames: [String: [CGImage]] = [:], surfaces: [ObjectIdentifier: IOSurface] = [:]
        for (i, (name, _)) in jobs.enumerated() {
            guard let (img, surface) = out[i] else { return nil }
            frames[name, default: []].append(img)
            surfaces[ObjectIdentifier(img)] = surface
        }
        self.m = m
        self.layout = layout
        self.scale = scale
        self.frames = frames
        self.surfaces = surfaces
    }

    /// A part's origin on whole device pixels: `p` pixels per point, rounded down (ConveyorCanvas.items places parts so).
    static func floorPx(_ v: Double, _ p: Double) -> Double { (v * p + 1e-6).rounded(.down) / p }

    /// One frame of a part. Its cells' glyphs are laid out with one font pixel per half point, each at its cell's alpha; then
    /// every device pixel takes the area it covers of each font pixel (a box filter: at 2 px per point exactly the font's
    /// pixels, at 1 the 2 x 2 mean, in between antialiased). Paper, the coverage in alpha, as the old baked sheets were;
    /// premultiplied BGRA in sRGB, in an IOSurface, and a CGImage that reads it (for ConveyorCanvas). A frame with `lin` s > 0
    /// (a card the bake marked so) also filters its font pixels in linear light and takes (1 - s) of today's value plus s of
    /// that one, so partly covered pixels keep more of a glyph's brightness (docs/research/ascii-quality.md, fix B).
    private static func draw(_ m: Manifest, _ cells: Data, _ sh: Sheet, _ f: Int, p: Double) -> (CGImage, IOSurface)? {
        let c = sh.cells[f], cols = c[2] - c[0], rows = c[3] - c[1]
        let o = sh.at?[f] ?? [sh.rect[0], sh.rect[1]]
        let lw = Int(2 * sh.rect[2]), lh = Int(2 * sh.rect[3])              // font pixels
        let ox = Int(2 * m.grid[0]) + 6 * c[0] - Int(2 * o[0]), oy = Int(2 * m.grid[1]) + 11 * c[1] - Int(2 * o[1])
        let s = sh.lin?[f] ?? 0, planes = s > 0 ? 2 : 1, plane = lw * lh   // plane 1: the same font pixels in linear light
        guard let lv = scratch(planes * plane) else { return nil }
        defer { munmap(lv.baseAddress, lv.count * 4) }
        cells.withUnsafeBytes { raw in
            let g = raw.bindMemory(to: UInt8.self).baseAddress! + sh.off + f * 2 * cols * rows, a = g + cols * rows
            for r in 0..<rows { for k in 0..<cols where g[r * cols + k] != 0 {
                let alpha = Float(a[r * cols + k]) / 255, e = Double(a[r * cols + k]) / 255
                let linear = planes == 1 ? 0 : Float(e <= 0.04045 ? e / 12.92 : pow((e + 0.055) / 1.055, 2.4))
                for (j, bits) in m.glyphs[Int(g[r * cols + k])].enumerated() where bits != 0 {
                    let row = (oy + 11 * r + j) * lw + ox + 6 * k
                    for x in 0..<6 where bits >> x & 1 == 1 { lv[row + x] = alpha; if planes == 2 { lv[plane + row + x] = linear } }
                }
            } }
        }
        // the frame's first device pixel is the one its origin falls in; the font pixels sit `off` px into it
        let wx = weights(lw, p, o[0] * p - floorPx(o[0], p) * p), wy = weights(lh, p, o[1] * p - floorPx(o[1], p) * p)
        let w = wx.count, h = wy.count
        guard let across = scratch(planes * w * lh) else { return nil }      // rows of font pixels, resampled across
        defer { munmap(across.baseAddress, across.count * 4) }
        for pl in 0..<planes { for y in 0..<lh { for (i, t) in wx.enumerated() {
            var v: Float = 0
            for (n, wt) in t.w.enumerated() { v += Float(wt) * lv[pl * plane + y * lw + t.j + n] }
            across[pl * w * lh + y * w + i] = v
        } } }
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, w * 4), srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let surface = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: row,
                                                   .pixelFormat: 0x4247_5241])   // 'BGRA'
        else { return nil }
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, srgb.copyPropertyList()!)
        surface.lock(options: [], seed: nil)
        let px = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        for (yo, t) in wy.enumerated() { for x in 0..<w {
            var v: Float = 0
            for (n, wt) in t.w.enumerated() { v += Float(wt) * across[(t.j + n) * w + x] }
            if planes == 2 {
                var l: Float = 0
                for (n, wt) in t.w.enumerated() { l += Float(wt) * across[w * lh + (t.j + n) * w + x] }
                let e = Double(min(1, max(0, l))), enc = e <= 0.0031308 ? e * 12.92 : 1.055 * pow(e, 1 / 2.4) - 0.055
                v = Float((1 - s) * Double(min(1, max(0, v))) + s * enc)
            }
            let q = yo * row + x * 4, a = UInt32(min(1, max(0, v)) * 255 + 0.5)
            px[q] = UInt8((248 * a + 127) / 255); px[q + 1] = UInt8((251 * a + 127) / 255); px[q + 2] = px[q + 1]; px[q + 3] = UInt8(a)
        } }
        surface.unlock(options: [], seed: nil)
        // the image reads the surface in place, under a read lock; it holds the surface
        var calls = CGDataProviderDirectCallbacks(
            version: 0,
            getBytePointer: { info in
                let s = Unmanaged<IOSurface>.fromOpaque(info!).takeUnretainedValue()
                s.lock(options: .readOnly, seed: nil)
                return UnsafeRawPointer(s.baseAddress)
            },
            releaseBytePointer: { info, _ in Unmanaged<IOSurface>.fromOpaque(info!).takeUnretainedValue().unlock(options: .readOnly, seed: nil) },
            getBytesAtPosition: nil,
            releaseInfo: { info in Unmanaged<IOSurface>.fromOpaque(info!).release() })
        guard let provider = CGDataProvider(directInfo: Unmanaged.passRetained(surface).toOpaque(), size: off_t(row * h), callbacks: &calls),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: srgb,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return (image, surface)
    }

    /// `n` zeroed floats straight from the VM, for the caller to munmap. Drawn on many threads at once, malloc'd scratch would
    /// leave each thread's freed regions in the app, dirty, for good (about 30 MB).
    private static func scratch(_ n: Int) -> UnsafeMutableBufferPointer<Float>? {
        guard let p = mmap(nil, max(1, n) * 4, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), p != MAP_FAILED else { return nil }
        return UnsafeMutableBufferPointer(start: p.assumingMemoryBound(to: Float.self), count: max(1, n))
    }

    /// For each device pixel along one axis, the first font pixel it overlaps and the overlaps: device pixel i spans [i, i + 1),
    /// font pixel j spans [off + j p/2, off + (j + 1) p/2).
    private static func weights(_ n: Int, _ p: Double, _ off: Double) -> [(j: Int, w: [Double])] {
        let f = p / 2, count = Int((off + Double(n) * f - 1e-9).rounded(.up))
        return (0..<count).map { i in
            let a = Double(i), b = a + 1
            let j0 = max(0, Int(((a - off) / f).rounded(.down))), j1 = min(n, Int(((b - off) / f).rounded(.up)))
            return (j0, (j0..<max(j0, j1)).map { j in max(0, min(b, off + Double(j + 1) * f) - max(a, off + Double(j) * f)) })
        }
    }
}

/// Belt time, the drag spring and the dither's progress, stepped on a virtual clock by advance(): BeltProgram plays it in time.
struct BoxMotion {
    static let P = 2600.0, MOVE = 900.0, READ = 900.0   // ms: one phase per card, the ride in, the read
    static let still = P + MOVE + READ + 300            // Reduce Motion's frame: the second card stacked and read
    /// From u = 4P the belt repeats exactly every 12 phases (cards every 4, cleats every 3, rollers every 1); before 4P the
    /// cards that would be leaving don't exist yet. The loop's moments, one per 1/30 s.
    static let loopStart = 4 * P, loopFrames = 12 * 78   // 12P = 31.2 s = 936 frames
    static let loop = (0..<loopFrames).map { (u: loopStart + Double($0) * 1000 / 30, dragK: 0.0) }

    var u = 0.0                       // belt time, ms
    var dragK = 0.0, dragV = 0.0, dragTo = 0.0
    var p = 0.0                       // how far the blue has spread, 0...1
    var held = -1                     // the phase whose card's name the last drag showed whole (ConveyorCanvas.label)
    /// Under the launch intro the belt runs IntroTiming.slow times slower, up to this belt time (the end of a move: the belt
    /// stands still there), then at its own speed.
    var slowTo = -Double.infinity
    private var tween: (from: Double, to: Double, t0: Double, dur: Double)?
    private var clock = 0.0           // ms, advanced only by advance()

    /// Drag enters (box: from the window's centre over 400 ms) or leaves (back over 250 ms, scaled by how far it had spread).
    mutating func setDrag(_ on: Bool) {
        dragTo = on ? 1 : 0
        if on { held = Int((u / Self.P).rounded(.down)) }
        tween = on ? (p, 1, clock, 400 * (1 - p) + 1) : (p, 0, clock, 250 * p + 1)
    }
    /// Drop: the blue contracts to the centre over 400 ms (scaled by how far it had spread).
    mutating func drop() {
        dragTo = 1
        tween = (p, 0, clock, 400 * p + 1)
    }

    mutating func advance(_ dt: Double) {
        clock += dt
        // spring toward the drag target (duration .35 s, bounce .1), in steps of at most 1/120 s so a long gap stays stable
        let w = 2 * Double.pi / 0.35, n = max(4, Int((dt / (1000.0 / 120)).rounded(.up))), h = dt / 1000 / Double(n)
        for _ in 0..<n { dragV += (-w * w * (dragK - dragTo) - 2 * 0.9 * w * dragV) * h; dragK += dragV * h }
        var d = max(0, dt * (1 - dragK))
        if u < slowTo { let w = min(d, (slowTo - u) * IntroTiming.slow); u = min(slowTo, u + w / IntroTiming.slow); d -= w }
        u += d
        if dragK > 0 || dragTo > 0 { held = Int((u / Self.P).rounded(.down)) }   // the name the label shows whole
        if let t = tween {
            let k = min(1, (clock - t.t0) / t.dur)          // linear: each cell's threshold is its rank, so coverage is even
            p = t.from + (t.to - t.from) * k
            if k >= 1 { tween = nil }
        }
    }
    /// After the launch intro, however it ended (done, cut short by a resize or a drag, or while the window was hidden): the
    /// intro's own phase (u < 0: its title card's, which only the intro draws) becomes the same belt 12 phases on, in the loop
    /// (cleats and rollers where they were), with cards on it and their names, never an empty belt under the reader.
    mutating func afterIntro() { if u < 0 { u += 12 * Self.P } }
    /// Nothing moves but the belt itself: the spring is at its target and the blue has finished.
    var settled: Bool { tween == nil && abs(dragK - dragTo) < 1e-3 && abs(dragV) < 1e-3 }
}

/// The belt over wall time: from a moment, 30 fps frames until the spring and the blue settle (and, for a running belt, until it
/// reaches the steady loop), then either the loop (`runs`) or the last frame held. A drag, a drop, the art arriving or the
/// window hiding starts a new one from the current moment, so nothing ever jumps.
struct BeltProgram {
    let date0: Date
    let t0: CFTimeInterval            // date0 on the media clock (Core Animation's)
    let frames: [BoxMotion]           // at t0 + k / 30 s
    let runs: Bool

    /// `moving`: the belt's clock runs at all (window visible, art loaded, motion allowed). Held otherwise.
    init(_ m: BoxMotion, at date: Date = Date(), moving: Bool) {
        date0 = date
        t0 = CACurrentMediaTime() - Date().timeIntervalSince(date)
        var m = m, f = [m]
        if moving {
            while f.count < 9000, !m.settled || (m.dragTo == 0 && m.u < BoxMotion.loopStart - 1e-6) {
                m.advance(1000 / 30); f.append(m)
            }
            f[f.count - 1].dragK = m.dragTo; f[f.count - 1].dragV = 0   // exactly at rest: the loop takes over from here
        }
        frames = f
        runs = moving && m.dragTo == 0
    }
    var endDate: Date { date0.addingTimeInterval(Double(frames.count - 1) / 30) }

    func motion(at date: Date) -> BoxMotion {
        let k = max(0, date.timeIntervalSince(date0) * 30)
        let i = Int(k)
        if i < frames.count - 1 { var m = frames[i]; m.advance((k - Double(i)) * 1000 / 30); return m }
        var m = frames[frames.count - 1]
        if runs { m.u += (k - Double(frames.count - 1)) * 1000 / 30 }
        return m
    }
}

/// The prototype's motion curves as functions.
func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> (Double) -> Double {
    { x in
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            let bx = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t
            if bx < x { lo = t } else { hi = t }
        }
        return 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t
    }
}
private let emove = cubicBezier(0.76, 0, 0.24, 1)
private func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

/// The conveyor at one moment, drawn from the art's parts in box-body points, scaled to the layout. Equatable on what it
/// draws, so a frame where nothing moved (the belt waits under the reader most of each phase) is not redrawn.
struct ConveyorCanvas: View, Equatable {
    let items: [Item]
    let scale: CGFloat
    let layout: CGFloat

    var body: some View {
        Canvas { ctx, _ in
            ctx.scaleBy(x: layout, y: layout)
            // The prototype also raises dim glyphs' alpha while the box is blue; measured on its frames that adds about 1% mean
            // brightness, so it is left out.
            for (i, it) in items.enumerated() {
                let rect = CGRect(origin: it.origin, size: CGSize(width: CGFloat(it.image.width) / scale,
                                                                  height: CGFloat(it.image.height) / scale))
                var hidden = Path()   // each part is hidden wherever a nearer part that overlaps it has a glyph
                for near in items[(i + 1)...] { for r in near.occ where r.intersects(rect) { hidden.addRect(r) } }
                var g = ctx
                if !hidden.isEmpty { g.clip(to: hidden, options: .inverse) }
                if let clip = it.clip { g.clip(to: Path(clip)) }
                var img = g.resolve(Image(decorative: it.image, scale: scale).renderingMode(.template))
                img.shading = .color(Theme.paper)
                g.draw(img, in: rect)
            }
        }
        .allowsHitTesting(false)
    }

    /// One part at one moment. `key` names its layer in ConveyorLayerView (a card keeps its key, card0...card3, all its life).
    struct Item: Equatable {
        let key: String; let image: CGImage; let origin: CGPoint; let clip: CGRect?; let occ: [CGRect]
        static func == (a: Item, b: Item) -> Bool {
            a.key == b.key && a.image === b.image && a.origin == b.origin && a.clip == b.clip && a.occ == b.occ
        }
    }
    /// Every part's key, far to near as they are first drawn.
    static let keys = ["ret", "band", "rollers"] + (0..<4).flatMap { ["read\($0)", "card\($0)"] } + ["gantry", "sweep"]
        + (0..<4).map { "bracket\($0)" }

    /// The parts to draw, far to near, ported from the prototype's sort.frame. `reach`: also the cards that many points past
    /// the box's sides (the launch intro's close-up shows them).
    static func items(_ art: ConveyorArt, u: Double, dragK: Double, reach: Double = 0) -> [Item] {
        let m = art.m, s = art.scale
        let gx0 = m.grid[0], gy0 = m.grid[1], cw = m.grid[2], ch = m.grid[3], uo = m.grid[4]
        func jsRound(_ v: Double) -> Double { (v + 0.5).rounded(.down) }
        func sx(_ x: Double) -> Double { gx0 + (jsRound((x - gx0) / cw - 0.5) + 0.5) * cw }
        func sy(_ y: Double) -> Double { gy0 + jsRound((y - gy0 - uo) / ch) * ch + uo }
        func px(_ v: Double) -> CGFloat { CGFloat((v * Double(s)).rounded() / Double(s)) }   // whole device pixels
        func pos(_ v: Double) -> CGFloat { CGFloat(ConveyorArt.floorPx(v, Double(s))) }       // as ConveyorArt drew the part
        let RX = m.rx, HW = m.hw, HH = m.hh, CY = m.cy, DS = m.ds
        var out: [Item] = []
        func add(_ name: String, _ f: Int, key: String? = nil, dx: Double = 0, dy: Double = 0, clip: CGRect? = nil, at: [Double]? = nil,
                 hides: Bool = true) {
            guard let sh = m.sheets[name], let fr = art.frames[name] else { return }
            let o = at ?? [sh.rect[0], sh.rect[1]]
            let occ = sh.occ.isEmpty || !hides ? [] : sh.occ[min(f, sh.occ.count - 1)].map {
                CGRect(x: px($0[0] + dx), y: px($0[1] + dy), width: CGFloat($0[2]), height: CGFloat($0[3]))
            }
            out.append(Item(key: key ?? name, image: fr[f], origin: CGPoint(x: pos(o[0] + dx), y: pos(o[1] + dy)), clip: clip, occ: occ))
        }

        let P = BoxMotion.P, MOVE = BoxMotion.MOVE, READ = BoxMotion.READ
        let n = Int((u / P).rounded(.down)), ph = u - Double(n) * P, e = emove(clamp01(ph / MOVE))
        let boff = (Double(n) - 1 + e) * DS

        // belt: return run, top run with cleats (they repeat every 27 pt, 9 columns), rollers (a third of a turn, 24 frames).
        // A phase turns the rollers 9.004 thirds; they restart each phase from the same angle (a 0.1-frame correction, while
        // the belt stands still), so the belt repeats exactly. Started 0.2 frame into a frame, so the phase's end rounds the same.
        add("ret", 0)
        let b = boff - 27 * (boff / 27).rounded(.down)
        add("band", (Int(((sx(b - 22) - sx(-22)) / cw).rounded()) % 9 + 9) % 9)
        let third = 2 * Double.pi / 3, ang = e * DS / 21 + third * 0.2 / 24
        add("rollers", Int(((ang - third * (ang / third).rounded(.down)) / third * 24).rounded()) % 24)

        // cards: card j rides in under the reader in phase j and is read; the second of a pair slides onto the first as it
        // rides in; the pair leaves together as the next card rides in
        let more = Int((reach / DS).rounded(.up))
        for j in max(0, n - 4 - more)...(n + 2 + more) {
            let lv = (j | 1) + 1
            let at = n <= j ? Double(n - j - 1) + e : n < lv ? 0 : Double(n - lv) + e
            let o = j & 1 == 1 ? (n > j ? 1 : n == j ? e : 0) : 0
            let x = RX + at * DS + 15 * o
            if x + HW < -20 - reach || x - HW > 570 + reach { continue }
            let dx = sx(x) - RX, dy = -ch * (2 * o).rounded()            // the stack offset, in whole rows
            let card = j % 4, rd = j == n ? ph - MOVE : -1
            if rd >= 0 {                                                   // the part already read carries the reader's wash
                let xw = RX + dx - HW + 2 * HW * emove(clamp01(rd / READ))
                let cut = CGFloat(gx0 + cw * ((xw - gx0) / cw).rounded())
                add("cards", card * 2 + 1, key: "read\(card)", dx: dx, dy: dy, clip: CGRect(x: -1000, y: -1000, width: cut + 1000, height: 3000))
                add("cards", card * 2, key: "card\(card)", dx: dx, dy: dy, clip: CGRect(x: cut, y: -1000, width: 3000, height: 3000),
                    hides: false)
            } else {
                add("cards", card * 2, key: "card\(card)", dx: dx, dy: dy)
            }
        }

        // the reader: gantry, its light while it reads, and the corner brackets (they move out on drag)
        add("gantry", 0)
        let rd = ph - MOVE
        if rd >= 0 && rd < READ && dragK < 0.5 { add("sweep", 0, dx: sx(RX - HW + 2 * HW * emove(rd / READ)) - RX) }
        if let br = m.sheets["brackets"], let at = br.at {
            let g = 9 + 10 * dragK
            let corner: [(Double, Double)] = [(-1, -1), (1, -1), (-1, 1), (1, 1)]
            for (i, (kx, ky)) in corner.enumerated() {
                let cx = { (g: Double) in RX + kx * (HW + g) }, cy = { (g: Double) in CY + ky * (HH + g) - ky * 4 }
                add("brackets", i, key: "bracket\(i)", dx: sx(cx(g)) - sx(cx(9)), dy: sy(cy(g)) - sy(cy(9)), at: at[i])
            }
        }
        return out
    }

    /// The label above the gantry: the card's name decodes while it is read (14 ms a character), then stays. A drag (`dragK`
    /// above 0: pass the drag's target too, so its first frame counts) shows the current card's whole name at once, even if
    /// it was still riding in or decoding: the belt stops there. After the drag leaves, that name stays whole (`held`: its
    /// phase, BoxMotion.held) until the next card's decode begins. "Ready" is said once, in the box's title row.
    static func label(_ art: ConveyorArt, u: Double, dragK: Double, held: Int = -1) -> String {
        let n = Int((u / BoxMotion.P).rounded(.down)), rd = u - Double(n) * BoxMotion.P - BoxMotion.MOVE
        guard n >= 0 else { return "" }   // the launch intro's title card (Intro.swift): no name
        if dragK > 0 { return art.m.labels[n % art.m.labels.count] }
        if held >= 0, n == held || (n == held + 1 && rd < 0) { return art.m.labels[held % art.m.labels.count] }
        guard rd >= 0 else { return "" }
        let name = Array(art.m.labels[n % art.m.labels.count]), q = Int(rd / 14), vf = Int(u / (1000.0 / 30))
        let gl = Array(".:-=+*#%@")
        return String(name.enumerated().map { j, c in
            if j < q { return c }
            var h = UInt32(truncatingIfNeeded: (700_000_000 + j) ^ (vf &* 0x9E37_79B1))   // a glyph per character, per frame
            h = h &* 0x85EB_CA6B; h ^= h >> 13; h = h &* 0xC2B2_AE35; h ^= h >> 16
            return gl[Int(h % 9)]
        })
    }
}

/// The box's drag response: Electric in 4 pt cells inside the window, spreading from its centre. Each cell's threshold is its
/// rank in spread order (distance from the centre plus a Bayer offset across a 120 pt rim), so `p` is exactly the lit fraction.
/// Laid out on the 552 x 454 pt box and stretched to the box's size.
struct BoxDither: View, Equatable {
    let p: Double
    static let size = CGSize(width: 552, height: 454)
    private static let order: [CGRect] = {
        let bay: [Double] = [0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20,
                             62, 30, 54, 22, 3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37,
                             63, 31, 55, 23, 61, 29, 53, 21].map { ($0 + 0.5) / 64 }
        var cells: [(Double, CGRect)] = []
        for cy in 0..<114 { for cx in 0..<138 {
            let key = hypot((Double(cx) + 0.5) * 4 - 276, (Double(cy) + 0.5) * 4 - 227) + 120 * bay[(cy & 7) * 8 + (cx & 7)]
            cells.append((key, CGRect(x: cx * 4, y: cy * 4, width: 4, height: 4)))
        } }
        return cells.sorted { $0.0 < $1.0 }.map(\.1)
    }()

    var body: some View {
        Canvas { ctx, size in
            let n = min(Self.order.count, Int(p * Double(Self.order.count)))
            guard n > 0 else { return }
            let path = n == Self.order.count ? Path(CGRect(origin: .zero, size: size)) : Path { $0.addRects(Array(Self.order[0..<n])) }
                .applying(CGAffineTransform(scaleX: size.width / Self.size.width, y: size.height / Self.size.height))
            ctx.fill(path, with: .color(Theme.electric))
        }
        .allowsHitTesting(false)
    }
}

/// Discrete keyframes for the conveyor's layers over a run of moments, one per 1/30 s: for each layer and key path, the frames
/// where its value changes. Built off the main thread for the loop; for a drag's half second, on it.
struct ConveyorTracks: @unchecked Sendable {   // immutable once built; the values are CF/NS objects that are never mutated
    struct Track { var frames: [Int] = []; var values: [AnyObject] = [] }
    let count: Int                                       // moments
    private(set) var tracks: [String: [String: Track]] = [:]   // layer key -> key path -> track
    /// Parts that some nearer part hides or a clip cuts at some moment of the loop or of a held drag: only these get a mask,
    /// since a masked layer costs an offscreen pass on every frame.
    let masked: Set<String>

    init(_ art: ConveyorArt, _ moments: [(u: Double, dragK: Double)], masked: Set<String>? = nil) {
        count = moments.count
        self.masked = masked ?? Self.maskedParts(art)
        var last: [String: (key: [CGRect], path: CGPath)] = [:]
        for (f, mo) in moments.enumerated() {
            let items = ConveyorCanvas.items(art, u: mo.u, dragK: mo.dragK)
            var seen = Set<String>()
            for (z, it) in items.enumerated() {
                assert(!seen.contains(it.key), "two parts share the layer \(it.key)")
                seen.insert(it.key)
                put(it.key, "hidden", NSNumber(value: false), f)
                put(it.key, "zPosition", NSNumber(value: z), f)
                put(it.key, "position", NSValue(point: it.origin), f)
                put(it.key, "contents", art.surfaces[ObjectIdentifier(it.image)]!, f)
                guard self.masked.contains(it.key) else { continue }
                // the mask, in the layer's own coordinates: its clip, less every nearer part's hiding cells
                let size = Self.size(art, it.image), rect = CGRect(origin: it.origin, size: size)
                let hide = items[(z + 1)...].flatMap { $0.occ.filter { $0.intersects(rect) } }
                let key = [it.clip ?? .null, rect] + hide
                if let l = last[it.key], l.key == key { put(it.key, "mask.path", l.path, f); continue }
                var path = CGPath(rect: (it.clip ?? rect).intersection(rect).offsetBy(dx: -rect.minX, dy: -rect.minY), transform: nil)
                if !hide.isEmpty {
                    let holes = CGMutablePath()
                    holes.addRects(hide.map { $0.offsetBy(dx: -rect.minX, dy: -rect.minY) })
                    path = path.subtracting(holes)
                }
                last[it.key] = (key, path)
                put(it.key, "mask.path", path, f)
            }
            for k in ConveyorCanvas.keys where !seen.contains(k) { put(k, "hidden", NSNumber(value: true), f) }
        }
    }

    private mutating func put(_ layer: String, _ path: String, _ v: AnyObject, _ f: Int) {
        var t = tracks[layer, default: [:]][path, default: Track()]
        if let l = t.values.last, l === v || (l as? NSObject)?.isEqual(v) == true { return }
        t.frames.append(f); t.values.append(v)
        tracks[layer, default: [:]][path] = t
    }

    static func size(_ art: ConveyorArt, _ image: CGImage) -> CGSize {
        CGSize(width: CGFloat(image.width) / art.scale, height: CGFloat(image.height) / art.scale)
    }

    /// Which parts ever need a mask: any part a nearer one overlaps with hiding cells, or one with a clip, at any moment of the
    /// loop with the brackets at rest, half out or fully out (a drag holds the belt at some loop moment).
    static func maskedParts(_ art: ConveyorArt) -> Set<String> {
        var out = Set<String>()
        for k in [0.0, 0.5, 1.0] { for mo in BoxMotion.loop {
            let items = ConveyorCanvas.items(art, u: mo.u, dragK: k)
            for (z, it) in items.enumerated() where !out.contains(it.key) {
                let rect = CGRect(origin: it.origin, size: size(art, it.image))
                if it.clip != nil || items[(z + 1)...].contains(where: { $0.occ.contains { $0.intersects(rect) } }) { out.insert(it.key) }
            }
        } }
        return out
    }
}

/// The live conveyor: one Core Animation layer per part, showing its frames' surfaces, played by the keyframes of ConveyorTracks.
/// Shows `program` for `art`: the frames from its start, then the art's loop (or the last frame held). The label above the
/// gantry is a text layer the app sets on LabelSchedule's timer: the only per-frame app work, and only while a name decodes.
/// Reports whether its own window can be seen (covered or minimised: the belt holds).
///
/// The parts sit on `stage`, in box-body points, scaled by `layoutScale`. Art drawn for another layout scale (a live resize, until
/// the new art is in) is shown stretched for that while.
final class ConveyorLayerView: NSView {
    var onVisible: ((Bool) -> Void)?
    var layoutScale: CGFloat = 1 { didSet { if layoutScale != oldValue { place() } } }
    private let root = CALayer()
    private let stage = CALayer()
    private var labelText = ""
    private var parts: [String: CALayer] = [:]
    private let label = CATextLayer()
    private var labelTimer: Timer?
    private var labelRun: (art: ConveyorArt, program: BeltProgram, dates: AnyIterator<Date>)?
    private var shown: (art: ConveyorArt, t0: CFTimeInterval)?
    private var occlusion: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        root.isGeometryFlipped = true      // box-body coordinates: y runs down
        layer = root
        wantsLayer = true                  // layer-hosting: AppKit never draws into or animates these layers
        label.zPosition = 1000
        label.anchorPoint = .zero
        label.actions = ["contents": NSNull(), "string": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
        stage.anchorPoint = .zero
        stage.actions = ["transform": NSNull(), "sublayers": NSNull()]
        root.addSublayer(stage)
        root.addSublayer(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ art: ConveyorArt, _ program: BeltProgram) {
        if let s = shown, s.art === art, s.t0 == program.t0 { return }
        if shown?.art !== art { build(art) }
        shown = (art, program.t0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in parts.values { l.removeAllAnimations(); l.mask?.removeAllAnimations() }
        let run = ConveyorTracks(art, program.frames.map { ($0.u, $0.dragK) }, masked: art.loop.masked)
        let start = root.convertTime(program.t0, from: nil)
        set(run, last: true)
        if program.frames.count > 1 { play(run, begin: start, offset: 0, repeats: false) }
        if program.runs, let end = program.frames.last {
            let loopMs = Double(BoxMotion.loopFrames) * 1000 / 30
            let into = (end.u - BoxMotion.loopStart).truncatingRemainder(dividingBy: loopMs)
            set(art.loop, last: false, onlySteady: true)
            play(art.loop, begin: start + Double(program.frames.count - 1) / 30, offset: into / 1000, repeats: true)
        }
        CATransaction.commit()
        runLabel(art, program)
    }

    /// Sets the label now and at each of LabelSchedule's dates after now, until the program ends (a held belt: once).
    private func runLabel(_ art: ConveyorArt, _ program: BeltProgram) {
        labelTimer?.invalidate()
        labelRun = (art, program, LabelSchedule(program: program, labels: art.m.labels).entries(from: Date(), mode: .normal))
        labelTick()
    }
    private func labelTick() {
        guard let r = labelRun else { return }
        let now = Date(), m = r.program.motion(at: now)
        labelText = ConveyorCanvas.label(r.art, u: m.u, dragK: max(m.dragK, m.dragTo), held: m.held)
        place()
        var next = r.dates.next()
        while let n = next, n <= now { next = r.dates.next() }
        guard let next else { return }
        let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.labelTick() } }
        t.tolerance = 0.004
        RunLoop.main.add(t, forMode: .common)
        labelTimer = t
    }
    /// The stage at the layout scale, and the label: Departure Mono 11 pt, 22 from layout scale 1.5 (a pixel font: multiples
    /// of 11 keep it on its grid; BoxWindow.mono), tracking 1 pt per 11, Paper, centred on the card (x = 275) and on the row
    /// whose top is at 36 pt at layout 1: where the snapshot's SwiftUI Text sits. Its width is 8 pt a character at 11 pt; it
    /// sits on whole device pixels.
    private func place() {
        let size = BoxWindow.mono(layoutScale)
        let font = CTFontCreateWithName("DepartureMono-Regular" as CFString, size, nil)
        let text = NSAttributedString(string: labelText, attributes: [.font: font, .kern: size / 11, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Self.paper.cgColor])
        let w = ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil))
        let d = window?.backingScaleFactor ?? 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        stage.transform = CATransform3DMakeScale(layoutScale, layoutScale, 1)
        label.contentsScale = d
        label.string = text
        label.frame = CGRect(x: ((275 * layoutScale - w / 2) * d).rounded(.down) / d, y: (BoxWindow.labelTop(layoutScale) * d).rounded() / d,
                             width: w, height: 14 * size / 11)
        CATransaction.commit()
    }
    private static let paper = NSColor(srgbRed: 251 / 255, green: 251 / 255, blue: 248 / 255, alpha: 1)

    /// One layer per part (hidden until a track shows it), its mask if it ever needs one.
    private func build(_ art: ConveyorArt) {
        parts.values.forEach { $0.removeFromSuperlayer() }
        parts = [:]
        let first = ConveyorCanvas.items(art, u: BoxMotion.loopStart, dragK: 0)
        for key in ConveyorCanvas.keys {
            let l = CALayer()
            l.anchorPoint = .zero
            l.contentsScale = art.scale
            l.contentsGravity = .topLeft      // pixel for pixel at the art's layout; stretched (filtered) during a resize
            l.isHidden = true
            // every frame of a part has one size: take it from the loop's moments or the sheet
            if let img = first.first(where: { $0.key == key })?.image ?? Self.anyImage(art, key) {
                l.bounds = CGRect(origin: .zero, size: ConveyorTracks.size(art, img))
                l.contents = art.surfaces[ObjectIdentifier(img)]
            }
            if art.loop.masked.contains(key) {
                let m = CAShapeLayer()
                m.frame = l.bounds
                m.contentsScale = art.scale
                m.path = CGPath(rect: l.bounds, transform: nil)
                l.mask = m
            }
            stage.addSublayer(l)
            parts[key] = l
        }
    }
    private static func anyImage(_ art: ConveyorArt, _ key: String) -> CGImage? {
        let digit = key.last?.wholeNumberValue ?? 0
        switch key.dropLast() {
        case "card": return art.frames["cards"]?[digit * 2]
        case "read": return art.frames["cards"]?[digit * 2 + 1]
        case "bracket": return art.frames["brackets"]?[digit]
        default: return art.frames[key]?.first
        }
    }

    /// Model values: the run's last moment (`last`), or the loop's values that never change (`onlySteady`).
    private func set(_ t: ConveyorTracks, last: Bool, onlySteady: Bool = false) {
        for (key, paths) in t.tracks { for (path, track) in paths where !onlySteady || track.values.count == 1 {
            guard let v = track.values.last else { continue }
            target(key, path)?.setValue(v, forKeyPath: path == "mask.path" ? "path" : path)
        } }
    }
    private func target(_ key: String, _ path: String) -> CALayer? {
        path == "mask.path" ? parts[key]?.mask : parts[key]
    }

    private func play(_ t: ConveyorTracks, begin: CFTimeInterval, offset: Double, repeats: Bool) {
        let n = Double(t.count)
        for (key, paths) in t.tracks { for (path, track) in paths where track.values.count > 1 || !repeats {
            guard let layer = target(key, path) else { continue }
            let a = CAKeyframeAnimation(keyPath: path == "mask.path" ? "path" : path)
            a.calculationMode = .discrete
            a.values = track.values
            var times = track.frames.map { NSNumber(value: Double($0) / n) }
            times[0] = 0                                   // a part first shown later holds its first value until then (hidden)
            a.keyTimes = times + [1]
            a.duration = n / 30
            a.beginTime = begin
            a.timeOffset = offset
            a.repeatCount = repeats ? .infinity : 1
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
            layer.add(a, forKey: (repeats ? "loop." : "run.") + path)
        } }
    }

    // MARK: whole pixels, and this window's visibility

    /// The parts sit on whole points; put the view's origin on a whole backing pixel too, whatever SwiftUI's layout gave it.
    private func snap() {
        guard let w = window else { return }
        let r = w.convertToBacking(convert(bounds, to: nil)), s = w.backingScaleFactor
        let dx = (r.minX.rounded() - r.minX) / s, dy = (r.maxY.rounded() - r.maxY) / s
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.sublayerTransform = CATransform3DMakeTranslation(dx, -dy, 0)
        CATransaction.commit()
    }
    override func layout() { super.layout(); snap() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }
    override func setFrameOrigin(_ p: NSPoint) { super.setFrameOrigin(p); snap() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = occlusion { NotificationCenter.default.removeObserver(o) }
        occlusion = nil
        guard let w = window else { labelTimer?.invalidate(); labelRun = nil; return }   // off screen for good: no more label
        snap()
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w,
                                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportVisible() }
        }
        DispatchQueue.main.async { [weak self] in self?.reportVisible() }   // not inside SwiftUI's update; reads the state then
    }
    private func reportVisible() { onVisible?(window?.occlusionState.contains(.visible) ?? false) }
    deinit {
        if let o = occlusion { NotificationCenter.default.removeObserver(o) }
        labelTimer?.invalidate()
    }
}

/// The live conveyor for SwiftUI.
struct ConveyorLayers: NSViewRepresentable {
    let art: ConveyorArt
    let program: BeltProgram
    let layout: CGFloat
    let onVisible: (Bool) -> Void
    func makeNSView(context: Context) -> ConveyorLayerView { ConveyorLayerView(frame: .zero) }
    func updateNSView(_ v: ConveyorLayerView, context: Context) {
        v.onVisible = onVisible
        v.layoutScale = layout
        v.show(art, program)
    }
}

/// When the label above the gantry changes: every 1/30 s while a drag settles and while a card's name decodes, then once at
/// each phase's start (it clears). Nothing between, so the label is the only per-frame work, and only for its decode.
struct LabelSchedule: TimelineSchedule {
    let program: BeltProgram
    let labels: [String]

    func entries(from start: Date, mode: Mode) -> AnyIterator<Date> {
        let p = program, end = p.endDate, frame = 1.0 / 30
        var next: Date? = start
        return AnyIterator {
            guard let d = next else { return nil }
            if d < end { next = min(end, d.addingTimeInterval(frame)) }
            else if !p.runs { next = nil }
            else {
                let m = p.motion(at: d)
                var n = (m.u / BoxMotion.P).rounded(.down), ph = m.u - n * BoxMotion.P
                if ph > BoxMotion.P - 1 { n += 1; ph -= BoxMotion.P }   // within 1 ms of the next phase: it has begun
                let done = BoxMotion.MOVE + 14 * Double(labels[Int(n) % labels.count].count)   // fully decoded from here
                let at: Double                                                                   // belt ms into the phase
                if ph < BoxMotion.MOVE - 0.5 { at = BoxMotion.MOVE }
                else if ph < done - 0.5 { at = min(done, ph + 1000 * frame) }
                else { at = BoxMotion.P }
                next = d.addingTimeInterval(max(0.001, (at - ph) / 1000))   // always forward: a Date can't hold a sub-µs step
            }
            return d
        }
    }
}
