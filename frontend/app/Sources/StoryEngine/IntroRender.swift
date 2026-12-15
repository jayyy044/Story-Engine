import AppKit
import CoreText

// The launch intro's ASCII (Intro.swift plays it): docs/design/flow/intro/r3-reader.html with r3-kit.js and kit.js.
//
// Everything is drawn on the conveyor's own grid of Departure Mono cells, 183 x 77 cells of 6 x 11 font pixels over the
// 550 x 426 pt box body (2 font pixels per point, the prototype's 2x canvas), into a bitmap with one pixel per font pixel. In
// the 2x close-up that is one device pixel per font pixel at 1x and 2 x 2 at 2x, so nothing is resampled. At the start screen's
// own layout the bitmap is box-filtered to device pixels the way ConveyorArt draws the belt, so the handoff lands on the same
// pixels. The belt's cells are the start screen's own (Resources/Conveyor, placed by ConveyorCanvas.items); the title card is
// drawn and shaded here with the prototype's shade(). Every cell comes in from noise: specks, then up the ramp, then its glyph.

/// r3-reader.html's timing, in ms. `t`: since the intro began, on the intro's own clock (`slow`); `u`: the belt's clock (0: the
/// first photo starts to ride in).
enum IntroTiming {
    /// The owner asked for the intro a little slower (2026-12-14): its whole timeline, and the belt under it until the intro is
    /// over (BoxMotion.slowTo), play this many times slower than the prototype's. A skip's pull-back doesn't (IntroRun.pulled).
    static let slow = 1.15
    static let u0 = -2600.0, read = 1100.0                      // read: the title card's
    static let front = (dur: 1150.0, cell: 400.0, rim: 0.38)
    static let P = 2600.0, MOVE = 900.0, pull = 900.0, pullU = -100.0
    static let tRes = 300.0, unread = 0.1, tWash = 480.0, uOut = pullU + 150, maxD = 360.0
    /// The headline's first character starts to come in, ms into the pull-back (the rest follow 11 ms apart).
    static let heroIn = 300.0
    static let tag = Array("Your personal story engine")
    /// The pull-back's start (t) when not skipped.
    static let pullAt = pullU - u0
    /// The screen's 30 fps grid (the live belt's BeltProgram steps on it), in intro ms.
    static func tick(_ t: Double) -> Double { (t * slow * 0.03 + 1e-6).rounded(.down) / 0.03 / slow }
    static func u(_ t: Double) -> Double { u0 + tick(t) }
    /// The tagline has let go (the last of the intro's own motion on the belt's clock).
    static let quietU = uOut + 12 * Double(tag.count) + 240
    /// The title card has left the box on the belt's second move: the intro is over.
    static let doneU = P + MOVE
}

private let NZ = 0.3
@inline(__always) private func cl(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { v < a ? a : (v > b ? b : v) }
@inline(__always) private func jsRound(_ v: Double) -> Double { (v + 0.5).rounded(.down) }
private let BAY: [Double] = [0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20,
                             62, 30, 54, 22, 3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37,
                             63, 31, 55, 23, 61, 29, 53, 21].map { ($0 + 0.5) / 64 }
@inline(__always) private func bay(_ c: Int, _ r: Int) -> Double { BAY[(r & 7) * 8 + (c & 7)] }
private let emove = cubicBezier(0.76, 0, 0.24, 1), einv = cubicBezier(0, 0.76, 1, 0.24)
private func tone(_ e: Double) -> Double { e < NZ ? 0 : ((e - NZ) / (1 - NZ)) * ((e - NZ) / (1 - NZ)) }
/// r3-kit.js hash(): 32-bit integer mixing, to [0, 1).
private func ihash(_ a: Int, _ b: Int = 0, _ c: Int = 0) -> Double {
    let A = UInt32(truncatingIfNeeded: a), B = UInt32(truncatingIfNeeded: b), C = UInt32(truncatingIfNeeded: c)
    var h = (A ^ (B &* 0x27D4_EB2D) ^ (C &* 0x1656_67B1)) &* 0x9E37_79B1
    h ^= h >> 15; h = h &* 0x85EB_CA6B; h ^= h >> 13; h = h &* 0xC2B2_AE35; h ^= h >> 16
    return Double(h) / 4_294_967_296
}
/// A speck holds for about three 30 fps frames; a cell in noise shows one this often (none at 0, `dens` at NZ).
private func slot(_ c: Int, _ r: Int, _ clock: Double) -> Int { Int(((clock + 97 * ihash(c, r, 3)) / 97).rounded(.down)) }
private func speck(_ c: Int, _ r: Int, _ e: Double, _ clock: Double, _ dens: Double = 0.5) -> Bool { ihash(c, r, slot(c, r, clock)) < dens * e / NZ }
private let LIN: [Double] = (0..<256).map { i in let c = Double(i) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
private func srgb8(_ v: Double) -> Int { let v = cl(v); return Int(jsRound(255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055))) }
private let AS: [UInt8] = (0..<256).map { UInt8(srgb8(Double($0) / 255)) }

/// Premultiplied BGRA, as a little-endian UInt32 (A R G B from the top byte).
@inline(__always) private func argb(_ r: Int, _ g: Int, _ b: Int, _ a: Int) -> UInt32 {
    UInt32(a) << 24 | UInt32((r * a + 127) / 255) << 16 | UInt32((g * a + 127) / 255) << 8 | UInt32((b * a + 127) / 255)
}
private let NIGHT = argb(0x0A, 0x0A, 0x0C, 255), ELEC = argb(0x15, 0x15, 0xBD, 255)
private let PAPER: [UInt32] = (0..<256).map { argb(251, 251, 248, $0) }
/// Zeroed memory straight from the VM system (munmap it): returned to the system when freed, unlike a large malloc block.
private func vmAlloc(_ n: Int) -> UnsafeMutableRawPointer {
    guard let p = mmap(nil, max(1, n), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), p != MAP_FAILED else { fatalError("mmap \(n)") }
    return p
}
@inline(__always) private func over(_ s: UInt32, _ d: UInt32) -> UInt32 {
    if d == 0 || s >> 24 == 255 { return s }
    let k = 255 - (s >> 24)
    func ch(_ sh: UInt32) -> UInt32 { (((s >> sh) & 255) + (((d >> sh) & 255) * k + 127) / 255) << sh }
    return ch(24) | ch(16) | ch(8) | ch(0)
}

// MARK: shading (kit.js buildAtlas() and shade(), with the conveyor's settings)

/// The glyph atlas the conveyor is shaded with (conv.json's glyphs, in kit.js's order) and v3's shade(): each cell's 3 x 3
/// regions of linear light to a ramp glyph by tone, or an edge glyph by shape, and an alpha.
final class IntroShade {
    static let chars: [Character] = { var seen = Set<Character>(); return Array(" " + " .-:~+=*coO@" + ".,:;'\"`^-_=<>!|/\\()[]").filter { seen.insert($0).inserted } }()
    static func index(_ c: Character) -> Int { chars.firstIndex(of: c)! }
    static let speckGlyphs = Array(".,'`-:;_").map(index)
    let ink: [[Int32]]              // per glyph: its font pixels, as y * 64 + x in the cell
    let gv: [Double], gmn: [Double], maxw: [Double], gtop: Double
    private let ramp: [Int], edge: [Int], rampSet: Set<Int>
    private var flo = [Int](repeating: 0, count: 1024), fhi = [Int](repeating: 0, count: 1024), ffr = [Double](repeating: 0, count: 1024)
    private var lut = [UInt8](repeating: 255, count: 24 * 19683)
    private let tgl: [Double] = (0..<1024).map { pow(Double($0) / 1023, 0.6) }
    private let shp: [Int] = (0..<256).map { min(2, Int(jsRound(2 * pow(Double($0) / 255, 1.6)))) }

    init(glyphs: [[Int]]) {
        let iw = (glyphs.flatMap { $0 }.map { $0 == 0 ? 0 : Int.bitWidth - $0.leadingZeroBitCount }.max() ?? 5)
        let hx = Double(iw) / 3, hy = 11.0 / 3
        func ov(_ a: Double, _ b: Double, _ lo: Double, _ hi: Double) -> Double { max(0, min(b, hi) - max(a, lo)) }
        var gv = [Double](repeating: 0, count: glyphs.count * 9), gmax = 0.0
        ink = glyphs.map { rows in rows.enumerated().flatMap { y, bits in (0..<8).filter { bits >> $0 & 1 == 1 }.map { Int32(y * 64 + $0) } } }
        for (k, rows) in glyphs.enumerated() {
            for (y, bits) in rows.enumerated() { for x in 0..<8 where bits >> x & 1 == 1 {
                for j in 0..<3 { for i in 0..<3 {
                    gv[k * 9 + j * 3 + i] += ov(Double(x), Double(x + 1), Double(i) * hx, Double(i + 1) * hx) * ov(Double(y), Double(y + 1), Double(j) * hy, Double(j + 1) * hy)
                } }
            } }
            for q in 0..<9 { gv[k * 9 + q] /= hx * hy; gmax = max(gmax, gv[k * 9 + q]) }
        }
        for i in gv.indices { gv[i] /= gmax }
        self.gv = gv
        gmn = (0..<glyphs.count).map { k in (0..<9).reduce(0) { $0 + gv[k * 9 + $1] } / 9 }
        maxw = (0..<glyphs.count).map { k in (0..<9).map { gv[k * 9 + $0] }.max()! }
        let g = gmn
        ramp = Array(" .-:~+=*coO@").map(Self.index).enumerated().sorted { g[$0.element] < g[$1.element] || (g[$0.element] == g[$1.element] && $0.offset < $1.offset) }.map(\.element)
        rampSet = Set(Array(" .-:~+=*").map(Self.index))
        edge = Array(".,:;'\"`^-_=<>!|/\\()[]").map(Self.index)
        gtop = gmn[ramp.last!]
        for i in 0..<1024 {
            let inkv = Double(i) / 1023 * gtop
            var k = 0
            while k < ramp.count - 2 && gmn[ramp[k + 1]] <= inkv { k += 1 }
            let lo = gmn[ramp[k]], hi = gmn[ramp[k + 1]]
            flo[i] = ramp[k]; fhi[i] = ramp[k + 1]; ffr[i] = cl((inkv - lo) / (hi - lo))
        }
    }

    private func nearest(_ key: Int) -> UInt8 {
        var sk = key % 19683
        let m = (Double(key / 19683) + 0.5) / 24 * gtop
        var t = [Double](repeating: 0, count: 9), tt = 0.0
        for q in 0..<9 { t[q] = m * Double(sk % 3) / 2; sk /= 3; tt += t[q] * t[q] }
        var best = 0, be = 1e9
        for g in edge {
            var gg = 0.0, gt = 0.0
            for q in 0..<9 { let w = gv[g * 9 + q]; gg += w * w; gt += w * t[q] }
            let a = gg > 0 ? cl(gt / gg, 0.4, 1) : 0
            var e = 0.0
            for q in 0..<9 { let d = a * gv[g * 9 + q] - t[q]; e += d * d }
            if e < be - 1e-9 { be = e; best = g }
        }
        return be > 0.3 * tt ? 254 : UInt8(best)
    }
    @inline(__always) private func ign(_ c: Int, _ r: Int) -> Double {      // columns left of the box are negative: floored
        func fr(_ v: Double) -> Double { v - v.rounded(.down) }
        return fr(52.9829189 * fr(0.06711056 * Double(c) + 0.00583715 * Double(r)))
    }

    /// shade() for one cell (lift 0): its nine regions (linear light) to (glyph, sRGB-coded alpha); glyph 0 is no ink.
    func shade(_ R: UnsafePointer<Double>, _ c: Int, _ r: Int) -> (UInt8, UInt8) {
        var V = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        var m = 0.0, mn = 9.0, s = 0.0
        withUnsafeMutableBytes(of: &V) { raw in
            let v = raw.bindMemory(to: Double.self)
            for q in 0..<9 { let x = tgl[min(1023, Int(R[q] * 1023))]; v[q] = x; m = max(m, x); mn = min(mn, x); s += x }
        }
        if m < 0.025 { return (0, 0) }
        var g = 254, a = 0.0
        return withUnsafeBytes(of: &V) { raw -> (UInt8, UInt8) in
            let v = raw.bindMemory(to: Double.self)
            if m - mn > 0.7 * m && m - mn > 0.2 {
                let im = 254.99 / m
                var key = 0
                for q in stride(from: 8, through: 0, by: -1) { key = key * 3 + shp[Int(v[q] * im)] }
                key += min(23, Int(m * 24)) * 19683
                var gq = lut[key]
                if gq == 255 { gq = nearest(key); lut[key] = gq }
                g = Int(gq)
                if g != 254 {
                    var gg = 0.0, gt = 0.0
                    for q in 0..<9 { let w = gv[g * 9 + q]; gg += w * w; gt += w * v[q] * gtop }
                    a = gg > 0 ? gt / gg : 0
                }
            }
            if g == 254 {
                let t = min(1, s / 9), i = Int(t * 1023 + 0.5)
                g = ffr[i] > ign(c, r) ? fhi[i] : flo[i]
                a = 0.35 + 0.65 * t
                if g == 0 { return (0, 0) }
            }
            return (UInt8(g), AS[Int(cl(a, 0.4, 1) * 255)])
        }
    }

    /// A baked cell (glyph g, alpha A) at exposure e in (0, 1), the way r3-kit's exposeConveyor scales its regions by tone(e)
    /// before shade(). The bake keeps no regions, so they are estimated from the cell: a ramp glyph's tone from its alpha (exact:
    /// scaling regions by k scales every TGL value by k^0.6), an edge glyph's from its fit, which stays an edge while its
    /// contrast clears shade()'s 0.2. ponytail: estimate, not the regions; bake them if the climb ever needs to be exact.
    func expose(_ g: UInt8, _ A: UInt8, _ e: Double, _ c: Int, _ r: Int, _ clock: Double) -> (UInt8, UInt8) {
        if e <= 0 { return (0, 0) }
        if e < NZ {
            guard speck(c, r, e, clock) else { return (0, 0) }
            var R = [Double](repeating: 0, count: 9)
            R[Int(ihash(c, r, slot(c, r, clock) + 7) * 9)] = 0.5      // one region of the cell lit: a speck of its own shape
            return R.withUnsafeBufferPointer { shade($0.baseAddress!, c, r) }
        }
        let kk = pow(tone(e), 0.6), a = LIN[Int(A)], gi = Int(g)
        var t: Double
        if rampSet.contains(gi) { t = max(0, (a - 0.35) / 0.65) * kk }
        else {
            if kk * a * maxw[gi] / gtop > 0.2 { return (g, AS[Int(cl(a * kk, 0.4, 1) * 255)]) }
            t = a * gmn[gi] / gtop * kk
        }
        t = min(1, t)
        let i = Int(t * 1023 + 0.5), q = ffr[i] > ign(c, r) ? fhi[i] : flo[i]
        return q == 0 ? (0, 0) : (UInt8(q), AS[Int(cl(0.35 + 0.65 * t, 0.4, 1) * 255)])
    }
}

// MARK: the art

/// One intro's drawing state: the belt's cells, the title card's scene, and the bitmap they are drawn into.
///
/// The close-up reaches the window's edges: the grid runs `E` columns past each side of the box (what the window shows of the
/// 2x close-up), the belt's runs repeating, the cards riding in from the window's edge and the front reaching it. Array and
/// bitmap columns count from the leftmost of those; the box's own column c is at index c + E.
final class IntroArt {
    static let W0 = 1100, H = 852, cols0 = 183, rows = 77, oy = 2      // the box body's bitmap and its cell grid (font pixels)
    let E: Int, cols: Int, W: Int, px0: Int           // columns past each side; all columns; bitmap width; the body's first pixel
    let maxD: Double                                  // the front's reach: the farthest cell the close-up shows
    let art: ConveyorArt                              // the start screen's art for this layout (ConveyorCanvas.items places by it)
    private let m: ConveyorArt.Manifest
    private let cells: [UInt8]
    private let partOf: [ObjectIdentifier: (String, Int)]
    let shade: IntroShade
    // geometry, box-body points at layout 1
    let gx0, gy0, cw, ch, uo, RX, CY, HW, HH, DS, BT, GT, CT, CB: Double
    private let bandY: Int, bandRow0: Int, bandRows: Int
    private let fit: [[Double]], brackets: [[Int]]
    // the title card's scene: grey samples, 6 x 6 per cell over the band of rows it is drawn in
    private let sw: Int, shh: Int
    private let still: UnsafeMutablePointer<UInt8>    // the card (name and outline) at rest under the reader
    private let work: UnsafeMutablePointer<UInt8>
    private let ctx: CGContext
    // per frame
    private(set) var px: UnsafeMutableBufferPointer<UInt32>
    private var G: [UInt8], A: [UInt8], occ: [Bool]
    private var tg: [UInt8], ta: [UInt8], te: [Double], covered: [Bool]

    /// Loads the bake (off the main thread: it decodes and draws), for a start-screen area `width` pt wide. nil without the
    /// bundle's Conveyor resources.
    init?(art: ConveyorArt, width: CGFloat, dir: URL? = Bundle.main.resourceURL?.appendingPathComponent("Conveyor")) {
        guard let dir, let bin = try? Data(contentsOf: dir.appendingPathComponent("conv.bin")) else { return nil }
        self.art = art
        m = art.m
        // the close-up shows width / 4 body points either side of the reader (2 pt a body point, centred on it)
        let ext = Double(width) / 4 - m.rx
        E = ext > 0 ? Int((ext / 3).rounded(.up)) + 1 : 0
        cols = Self.cols0 + 2 * E; W = Self.W0 + 12 * E; px0 = 6 * E
        maxD = max(IntroTiming.maxD, hypot(Double(width) / 4, max(m.cy, 426 - m.cy)))
        G = [UInt8](repeating: 0, count: cols * Self.rows); A = G; occ = [Bool](repeating: false, count: cols * Self.rows)
        tg = [UInt8](repeating: 0, count: cols * 64); ta = tg; te = [Double](repeating: 0, count: cols * 64); covered = [Bool](repeating: false, count: cols * 64)
        cells = [UInt8](bin)
        var parts: [ObjectIdentifier: (String, Int)] = [:]
        for (name, imgs) in art.frames { for (i, img) in imgs.enumerated() { parts[ObjectIdentifier(img)] = (name, i) } }
        partOf = parts
        shade = IntroShade(glyphs: m.glyphs)
        gx0 = m.grid[0]; gy0 = m.grid[1]; cw = m.grid[2]; ch = m.grid[3]; uo = m.grid[4]
        RX = m.rx; CY = m.cy; HW = m.hw; HH = m.hh; DS = m.ds; BT = m.bt; GT = m.gt
        let (gx0, gy0, cw, ch, uo) = (gx0, gy0, cw, ch, uo)
        func sx(_ x: Double) -> Double { gx0 + (jsRound((x - gx0) / cw - 0.5) + 0.5) * cw }
        func sy(_ y: Double) -> Double { gy0 + jsRound((y - gy0 - uo) / ch) * ch + uo }
        CT = sy(m.cy - m.hh) - m.cy; CB = sy(m.cy + m.hh) - m.cy
        bandY = 2 + 11 * Int(((2 * (m.gt + 8) - 2) / 11).rounded(.down))
        bandRow0 = (bandY - Self.oy) / 11
        bandRows = Int(((2 * (m.cy + CB) + 8 - Double(bandY)) / 11).rounded(.up))
        // the reader's fittings in body points as the prototype draws them: its posts and four brackets
        let PX = m.hw + 18
        let gt = m.gt, bt = m.bt
        let posts = [m.rx - PX, m.rx + PX].map { [sx($0) - 1, gt + ch, 2, bt - gt - ch] }
        var br: [[Int]] = []
        for (cx, cy, dx, dy) in [(m.rx - m.hw - 9, m.cy - m.hh - 5, 1, 1), (m.rx + m.hw + 9, m.cy - m.hh - 5, -1, 1),
                                 (m.rx - m.hw - 9, m.cy + m.hh + 5, 1, -1), (m.rx + m.hw + 9, m.cy + m.hh + 5, -1, -1)] {
            let X = Int(jsRound(sx(cx))), Y = Int(jsRound(sy(cy)))
            br.append([min(X, X + 14 * dx) - 1, Y - 1, 16, 2]); br.append([X - 1, min(Y, Y + 14 * dy) - 1, 2, 16])
        }
        brackets = br
        fit = posts + br.map { $0.map(Double.init) }
        // the title card's scene
        sw = cols * 6; shh = bandRows * 6
        still = vmAlloc(sw * shh).assumingMemoryBound(to: UInt8.self)
        work = vmAlloc(sw * shh).assumingMemoryBound(to: UInt8.self)
        guard let c = CGContext(data: work, width: sw, height: shh, bitsPerComponent: 8, bytesPerRow: sw, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        // body points (y down) to samples: 2 a point across from the first column, 12/11 down, from the band's top row
        c.translateBy(x: 0, y: CGFloat(shh)); c.scaleBy(x: 1, y: -1)
        c.scaleBy(x: 2, y: 12.0 / 11); c.translateBy(x: -0.5 + 3 * CGFloat(E), y: -CGFloat(bandY) / 2)
        ctx = c
        px = UnsafeMutableBufferPointer(start: vmAlloc(4 * W * Self.H).assumingMemoryBound(to: UInt32.self), count: W * Self.H)
        drawCard()
        still.update(from: work, count: sw * shh)
    }
    deinit { munmap(still, sw * shh); munmap(work, sw * shh); munmap(px.baseAddress, 4 * px.count) }

    private func sx(_ x: Double) -> Double { gx0 + (jsRound((x - gx0) / cw - 0.5) + 0.5) * cw }

    /// The title card at rest under the reader: the name in Hubot Sans at full weight and narrowest width, white on black, its
    /// ink 80% of the card's width and centred, and the card's 1.3 pt edge (r3-reader.html drawCard()).
    private func drawCard() {
        let x0 = RX - HW, y0 = CY + CT, w = 2 * HW, h = CB - CT
        let d = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: "HubotSans-ExtraLight",
                                                      kCTFontVariationAttribute: [0x7767_6874 as UInt32: 800, 0x7764_7468 as UInt32: 75]] as CFDictionary)
        func line(_ size: CGFloat) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: "afterimg", attributes: [
                .font: CTFontCreateWithFontDescriptor(d, size, nil), .kern: -0.02 * size,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: CGFloat(srgb8(0.92)) / 255, alpha: 1)]))
        }
        let b100 = CTLineGetBoundsWithOptions(line(100), .useGlyphPathBounds)
        let l = line(100 * 0.8 * w / b100.width), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x0 + (w - b.width) / 2 - b.minX, y: y0 + (h + b.maxY + b.minY) / 2)
        CTLineDraw(l, ctx)
        ctx.restoreGState()
        ctx.setStrokeColor(gray: CGFloat(srgb8(0.9)) / 255, alpha: 1); ctx.setLineWidth(1.3)
        ctx.stroke(CGRect(x: x0, y: y0, width: w, height: h))
    }

    // MARK: one frame

    /// The title card's x (body points, on a column centre) at belt time u, or nil out of sight: the conveyor's maths for card -1,
    /// which rides in during phase -1, is read, and leaves with the next card's arrival (lv = 0).
    func cardX(_ u: Double) -> Double? {
        let n = Int((u / IntroTiming.P).rounded(.down)), ph = u - Double(n) * IntroTiming.P, e = emove(cl(ph / IntroTiming.MOVE))
        let x = RX + (Double(n) + e) * DS, reach = 3 * Double(E)
        return x - HW > 570 + reach || x + HW < -20 - reach ? nil : sx(x)
    }

    struct Parts: OptionSet {
        let rawValue: Int
        static let fittings = Parts(rawValue: 1), belt = Parts(rawValue: 2), title = Parts(rawValue: 4)
        static let all: Parts = [.fittings, .belt, .title]
    }
    /// The front's exposure for a cell (x, y body points) at t; 1 once the front is through.
    private func front(_ t: Double, _ x: Double, _ y: Double, _ c: Int, _ r: Int) -> Double {
        let f = IntroTiming.front
        guard t < f.dur else { return 1 }
        let d = (1 - f.rim) * min(1, hypot(x - RX, y - CY) / maxD) + f.rim * bay(c, r)
        return cl((t - d * (f.dur - f.cell)) / f.cell)
    }
    func frontDone(_ t: Double) -> Bool { t >= IntroTiming.front.dur }
    /// The reader's brackets' Electric (0 dark ... 1 lit) at t.
    func fittingsLevel(_ t: Double) -> Double {
        let rd = IntroTiming.u0 + t + IntroTiming.P - IntroTiming.MOVE, read = IntroTiming.read
        return rd < 0 ? 0 : rd < 150 ? rd / 150 : rd < read ? 1 : cl(1 - (rd - read) / 350)
    }

    // the title card's layer at `titleT`: its cells (by band cell), which it covers, and their exposures
    private var titleT = -1.0, title: (x0: Double, c0: Int, c1: Int)?
    /// The font-pixel rect the title layer covers (its cells, the line's and the card's), after a render with .title.
    private(set) var titleRect: (x: Int, y: Int, w: Int, h: Int)?

    private func prepTitle(_ t: Double) {
        if t == titleT { return }
        titleT = t
        let u = IntroTiming.u0 + t, rd = u + IntroTiming.P - IntroTiming.MOVE, read = IntroTiming.read, cols = self.cols, E = self.E
        for i in covered.indices { covered[i] = false; te[i] = 0; tg[i] = 0 }
        title = nil; titleRect = nil
        guard let cx = cardX(u) else { return }
        let x0 = cx - HW, y0 = CY + CT, w = 2 * HW, h = CB - CT, bY = Double(bandY)
        let lv = cl(rd / 120) * cl((read + 150 - rd) / 150), lit = lv > 0.05
        let lx = lit ? sx(RX - HW + 2 * HW * emove(cl(rd / read))) : -99
        let c0 = Int(((2 * x0 - 3 - 1) / 6).rounded(.down)) + E, c1 = Int(((2 * (x0 + w) + 3 - 1) / 6).rounded(.up)) + E   // indices
        let r0 = Int(((2 * y0 - 3 - bY) / 11).rounded(.down)), r1 = Int(((2 * (y0 + h) + 3 - bY) / 11).rounded(.up))
        title = (x0, c0, c1)
        // the scene: the card where it is now, then the reader's glow above it and its line
        let shift = Int(((cx - RX) / cw).rounded()) * 6
        for y in 0..<shh {
            let row = work + y * sw, src = still + y * sw
            row.update(repeating: 0, count: sw)
            let a = max(0, shift), b = min(sw, sw + shift)
            if b > a { (row + a).update(from: src + (a - shift), count: b - a) }
        }
        if lit {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: lx - 30, y: GT + 6, width: 60, height: y0 - GT - 6))
            let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [1, 0, 1, 0.2 * lv, 1, 0], locations: [0, 0.5, 1], count: 3)!
            ctx.drawLinearGradient(g, start: CGPoint(x: lx - 30, y: 0), end: CGPoint(x: lx + 30, y: 0), options: [])
            ctx.restoreGState()
            ctx.setStrokeColor(gray: CGFloat(srgb8(lv)) / 255, alpha: 1); ctx.setLineWidth(2)
            ctx.strokeLineSegments(between: [CGPoint(x: lx, y: GT + 8), CGPoint(x: lx, y: BT - 3)])
        }
        // each cell's exposure: the line above the card; the card's outline and the beam's own column with the belt; inside,
        // specks until the beam has passed, then up the ramp. c: the cell's index; bc: its column in the box's grid
        var R = [Double](repeating: 0, count: 9)
        var ca = cols, cb = 0, ra = bandRows, rb = 0
        for r in 0..<bandRows { for c in 0..<cols {
            let bc = c - E, x = Double(1 + bc * 6 + 3) / 2, y = (bY + Double(r * 11) + 5.5) / 2, p = r * cols + c
            if (c < c0 || c >= c1) && !(lit && abs(x - lx) < 32) { continue }
            let eA = front(t, x, y, bc, r + bandRow0)
            var e = 0.0
            if r < r0 && lit && abs(x - lx) < 32 && !hits(x - 1.5, y - 2.75, 3, 5.5) { e = eA }
            else if c < c0 || c >= c1 || r < r0 || r >= r1 { continue }
            else if x - 1.5 < x0 + 1 || x + 1.5 > x0 + w - 1 || y - 2.75 < y0 + 1 || y + 2.75 > y0 + h - 1 || abs(x - lx) < 1.5 { e = eA }
            else {
                let pr = cl((rd - passAt(x) + 80 * (bay(bc, r) - 0.5)) / IntroTiming.tRes)
                e = min(eA, IntroTiming.unread + (1 - IntroTiming.unread) * pr)
            }
            covered[p] = true; ca = min(ca, c); cb = max(cb, c + 1); ra = min(ra, r); rb = max(rb, r + 1)
            te[p] = e
            if e <= 0 { continue }
            if e < NZ {
                if speck(bc, r, e, t) { tg[p] = UInt8(IntroShade.speckGlyphs[Int(ihash(bc, r, slot(bc, r, t) + 7) * 8)]); ta[p] = 114 }
                continue
            }
            // the cell's nine regions (2 x 2 samples each, in linear light), darkened by its exposure as the prototype's black
            // fill over the cell (in sRGB)
            let k = e < 1 ? tone(e) : 1
            for j in 0..<3 { for i in 0..<3 {
                let s0 = (r * 6 + 2 * j) * sw + c * 6 + 2 * i
                var v = 0.0
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let b = Int(work[s0 + dy * sw + dx])
                    v += LIN[k < 1 ? Int((Double(b) * k).rounded()) : b]
                }
                R[j * 3 + i] = v / 4
            } }
            (tg[p], ta[p]) = R.withUnsafeBufferPointer { shade.shade($0.baseAddress!, bc, r) }
        } }
        // from the body's first font pixel (left of the box: negative)
        if cb > ca { titleRect = (1 + 6 * (ca - E), Self.oy + 11 * (bandRow0 + ra), 6 * (cb - ca), 11 * (rb - ra)) }
    }

    /// Draws the intro at time t (ms, on the 30 fps grid) into `px`: the reader's lit brackets, the belt through the front, and
    /// the title card's layer with its line and Electric wash, as `parts` asks; the belt past the box's sides only if `wide`.
    func render(_ t: Double, _ parts: Parts = .all, wide: Bool = false) {
        let u = IntroTiming.u0 + t, rd = u + IntroTiming.P - IntroTiming.MOVE, read = IntroTiming.read, cols = self.cols, E = self.E
        px.update(repeating: 0)
        prepTitle(t)

        // the reader's brackets light Electric while it reads, on 1 pt cells, under the belt's glyphs
        let d = fittingsLevel(t)
        if d > 0 && parts.contains(.fittings) {
            for b in brackets { for y in b[1]..<(b[1] + b[3]) { for x in b[0]..<(b[0] + b[2]) where d > BAY[(y & 7) * 8 + (x & 7)] {
                fill(px0 + 2 * x, 2 * y, 2, 2, ELEC)
            } } }
        }

        // the belt: the start screen's parts at belt time u, nearer parts hiding farther ones' cells, through the front
        if parts.contains(.belt) {
            composeBelt(u, wide: wide)
            let frontOn = !frontDone(t)
            for r in 0..<Self.rows { for c in (wide ? 0..<cols : E..<(E + Self.cols0)) {
                let p = r * cols + c, bc = c - E
                var g = G[p], a = A[p]
                if g == 0 { continue }
                let br = r - bandRow0
                if parts.contains(.title) && br >= 0 && br < bandRows && covered[br * cols + c] { continue }
                if frontOn {
                    let e = front(t, Double(2 + 3 * bc), 3.75 + 5.5 * Double(r), bc, r)
                    if e < 1 { (g, a) = shade.expose(g, a, e, bc, r, t); if g == 0 { continue } }
                }
                glyph(g, a, c, r)
            } }
        }

        // the title card's layer: Night under the card and the line, the wash under its glyphs, then the glyphs
        guard parts.contains(.title), let tl = title else { return }
        for r in 0..<bandRows { for c in 0..<cols where covered[r * cols + c] {
            fill(1 + 6 * c, Self.oy + 11 * (r + bandRow0), 6, 11, NIGHT)
        } }
        if rd >= 0 && rd < read + IntroTiming.tWash + IntroTiming.tRes {
            let xb = RX - HW + 2 * HW * emove(cl(rd / read)), y0 = CY + CT, h = CB - CT
            let X = px0 + Int(2 * tl.x0), Y = Int(jsRound(2 * y0 - Double(bandY))) + bandY
            let cx0 = X + 2, cx1 = X + Int(4 * HW) - 2, cy0 = Y + 2, cy1 = Y + Int(2 * h) - 2
            for i in 0..<Int(HW) {
                let dn = washAt(tl.x0 + 2 * Double(i) + 1, rd, xb)
                if dn <= 0 { continue }
                for j in 0..<Int((h / 2).rounded(.up)) where dn > bay(i, j) {
                    let fx = X + 4 * i, fy = Y + 4 * j
                    let ax = max(fx, cx0), bx = min(fx + 4, cx1), ay = max(fy, cy0), by = min(fy + 4, cy1)
                    if bx > ax && by > ay { fill(ax, ay, bx - ax, by - ay, ELEC) }
                }
            }
        }
        for r in 0..<bandRows { for c in 0..<cols {
            let p = r * cols + c
            if te[p] <= 0 || tg[p] == 0 { continue }
            glyph(tg[p], ta[p], c, r + bandRow0)
        } }
    }

    private func passAt(_ x: Double) -> Double { IntroTiming.read * einv(cl((x - (RX - HW)) / (2 * HW))) }
    /// The wash: a soft edge ahead of the line, and behind it a wash that thins with distance and dies 480 ms after the beam
    /// has passed.
    private func washAt(_ x: Double, _ rd: Double, _ xb: Double) -> Double {
        let since = rd - passAt(x), on = cl(rd / 120)
        return 0.9 * (since < 0 ? on * cl(1 - (x - xb) / 10) : pow(cl(1 - (xb - x) / 84), 1.3) * cl(1 - since / IntroTiming.tWash))
    }
    private func hits(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        fit.contains { r in x < r[0] + r[2] + 1 && r[0] - 1 < x + w && y < r[1] + r[3] + 1 && r[1] - 1 < y + h }
    }

    /// The belt's cells at belt time u: every part ConveyorCanvas places (far to near), each hidden where a nearer part hides
    /// cells. Before u = 0 (the title card's phase) the reader's own line is left out: the title card's layer draws it. `wide`:
    /// past the box's sides too, where the belt's runs repeat their own columns and cards ride in from as far as the close-up
    /// shows.
    private func composeBelt(_ u: Double, wide: Bool) {
        let cols = self.cols, E = self.E
        for i in G.indices { G[i] = 0; occ[i] = false }
        for it in ConveyorCanvas.items(art, u: u, dragK: 0, reach: wide ? 3 * Double(E) : 0).reversed() {
            if u < 0 && it.key == "sweep" { continue }
            guard let (name, f) = partOf[ObjectIdentifier(it.image)], let sh = m.sheets[name] else { continue }
            let o = sh.at?[f] ?? [sh.rect[0], sh.rect[1]]
            let dc = Int(((Double(it.origin.x) - o[0]) / cw).rounded()), dr = Int(((Double(it.origin.y) - o[1]) / ch).rounded())
            let cr = sh.cells[f], w = cr[2] - cr[0], h = cr[3] - cr[1], base = sh.off + f * 2 * w * h
            let c0 = cr[0] + dc + E, period = wide ? Self.period[name] : nil       // c0: the part's first column, as an index
            for r in 0..<h { for kk in (period == nil ? 0..<w : -c0..<(cols - c0)) {
                var k = kk                                    // past the part's ends: its own column a whole period in
                if let n = period { k = k < 0 ? (k % n + n) % n : k >= w ? w - n + (k - w) % n : k }
                let c = c0 + kk, rr = cr[1] + r + dr
                guard c >= 0, c < cols, rr >= 0, rr < Self.rows else { continue }
                let p = rr * cols + c, g = cells[base + r * w + k]
                if occ[p] || g == 0 { continue }
                if let clip = it.clip { let x = gx0 + (Double(c - E) + 0.5) * cw; if x < Double(clip.minX) || x > Double(clip.maxX) { continue } }
                G[p] = g; A[p] = cells[base + w * h + r * w + k]
            } }
            for rect in it.occ {
                let ca = Int(((Double(rect.minX) - gx0) / cw).rounded()) + E, cb = Int(((Double(rect.maxX) - gx0) / cw).rounded()) + E
                let ra = Int(((Double(rect.minY) - gy0) / ch).rounded()), rb = Int(((Double(rect.maxY) - gy0) / ch).rounded())
                let r0 = max(0, ra), r1 = min(Self.rows, rb), c0 = max(0, ca), c1 = min(cols, cb)
                if r1 > r0 && c1 > c0 { for r in r0..<r1 { for c in c0..<c1 { occ[r * cols + c] = true } } }
            }
        }
    }
    /// The belt's runs repeat every this many columns (the bake draws them across the box and a little past it): the cleats
    /// every 9 (27 pt), the rollers every 70 (three rollers, 210 pt). Their first and last periods are clear of the posts.
    private static let period = ["ret": 9, "band": 9, "rollers": 70]

    @inline(__always) private func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ v: UInt32) {
        let y0 = max(0, y), y1 = min(Self.H, y + h), x0 = max(0, x), x1 = min(W, x + w)
        guard y1 > y0, x1 > x0 else { return }
        for yy in y0..<y1 { for xx in x0..<x1 { px[yy * W + xx] = v } }
    }
    @inline(__always) private func glyph(_ g: UInt8, _ a: UInt8, _ c: Int, _ r: Int) {
        let s = PAPER[Int(a)], b = (Self.oy + 11 * r) * W + 1 + 6 * c
        for q in shade.ink[Int(g)] { let i = b + Int(q >> 6) * W + Int(q & 63); px[i] = over(s, px[i]) }
    }

    /// The bitmap as an image, one pixel per font pixel (copied: the next frame draws over `px`).
    func image(wide: Bool) -> CGImage {     // `wide`: with the columns past the box's sides; else the box's own
        let x0 = wide ? 0 : px0, w = W - 2 * x0, src = px.baseAddress!, W = self.W
        return Self.cgImage(w, Self.H) { o in for y in 0..<Self.H { (o + y * w).update(from: src + y * W + x0, count: w) } }
    }

    /// An image of premultiplied BGRA pixels that `fill` writes. Its pixels are mapped from the VM system and unmapped when the
    /// image is freed: large blocks from malloc stay in its cache after they are freed, and the intro makes many.
    static func cgImage(_ w: Int, _ h: Int, _ fill: (UnsafeMutablePointer<UInt32>) -> Void) -> CGImage {
        let n = 4 * w * h, p = vmAlloc(n)
        fill(p.assumingMemoryBound(to: UInt32.self))
        let provider = CGDataProvider(dataInfo: nil, data: p, size: n) { _, data, size in munmap(UnsafeMutableRawPointer(mutating: data), size) }!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// The bitmap box-filtered to device pixels at `p` device pixels per body point (font pixel j covers [j p/2, (j+1) p/2)),
    /// as ConveyorArt draws the belt's parts: the device pixels `rect` (from the body's origin). Rows in parallel.
    func boxed(p: Double, rect: (x: Int, y: Int, w: Int, h: Int)) -> CGImage {
        let f = p / 2
        func taps(_ i0: Int, _ n: Int, _ limit: Int) -> [(j: Int, w: [Float])] {
            (i0..<(i0 + n)).map { i in
                let a = Double(i), b = a + 1
                let j0 = max(0, Int((a / f).rounded(.down))), j1 = min(limit, Int((b / f).rounded(.up)))
                return (j0, (j0..<max(j0, j1)).map { j in Float(max(0, min(b, Double(j + 1) * f) - max(a, Double(j) * f))) })
            }
        }
        let tx = taps(rect.x, rect.w, Self.W0), ty = taps(rect.y, rect.h, Self.H), W = self.W, W0 = Self.W0, px0 = self.px0, src = UnsafeBufferPointer(px)
        return Self.cgImage(rect.w, rect.h) { o in
            DispatchQueue.concurrentPerform(iterations: (rect.h + 15) / 16) { band in
                var row = [SIMD4<Float>](repeating: .zero, count: W0)      // the body's font pixels, from its first
                for y in (band * 16)..<min(rect.h, band * 16 + 16) {
                    let t = ty[y]
                    if t.w.isEmpty { continue }
                    let lo = tx.first?.j ?? 0, hi = min(W0, (tx.last.map { $0.j + $0.w.count }) ?? 0)
                    for x in lo..<max(lo, hi) {
                        var v = SIMD4<Float>.zero
                        for (n, wt) in t.w.enumerated() {
                            let s = src[(t.j + n) * W + px0 + x]
                            if s != 0 { v += wt * SIMD4<Float>(Float(s >> 24), Float((s >> 16) & 255), Float((s >> 8) & 255), Float(s & 255)) }
                        }
                        row[x] = v
                    }
                    for x in 0..<rect.w {
                        let tt = tx[x]
                        var v = SIMD4<Float>.zero
                        for (n, wt) in tt.w.enumerated() { v += wt * row[tt.j + n] }
                        let q = (v + 0.5).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                        o[y * rect.w + x] = UInt32(q.x) << 24 | UInt32(q.y) << 16 | UInt32(q.z) << 8 | UInt32(q.w)
                    }
                }
            }
        }
    }
}

// MARK: the tagline

/// "Your personal story engine", printed by the beam above the reader in Departure Mono at 11 px (one pixel per font pixel),
/// each character from specks up the ramp, then let go the same way; in Electric's text tint (Theme.electricText).
final class IntroTagline {
    static let W = 8 * IntroTiming.tag.count + 2, H = 13
    private var glyphs: [Character: [Int32]] = [:]       // ink as y * 64 + x from the pen, y from the line box's top
    private let px: UnsafeMutableBufferPointer<UInt32>
    private let colour: [UInt32] = {
        let c = NSColor(Theme.electricText).usingColorSpace(.sRGB)!, v = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        return (0..<256).map { argb(v[0], v[1], v[2], $0) }
    }()

    init() {
        let font = CTFontCreateWithName("DepartureMono-Regular" as CFString, 11, nil)
        // CSS line box: 13 px, the font's ascent and descent centred in it
        let asc = CTFontGetAscent(font), desc = CTFontGetDescent(font), base = Int(((13 - (asc + desc)) / 2 + asc).rounded()) - 1   // - 1: as Chrome sets it (measured)
        let chars = Set(IntroTiming.tag + Array(" .-:~+=*") + IntroShade.speckGlyphs.map { IntroShade.chars[$0] })
        let n = 16
        for c in chars where c != " " {
            var buf = [UInt8](repeating: 0, count: n * n)
            buf.withUnsafeMutableBytes { raw in
                let g = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                g.setShouldAntialias(false)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(c), attributes: [
                    .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]))
                g.textPosition = CGPoint(x: 2, y: CGFloat(n - base))      // y up: the baseline `base` rows below the top
                CTLineDraw(line, g)
            }
            glyphs[c] = (0..<(n * n)).filter { buf[$0] > 127 }.map { Int32(($0 / n) * 64 + ($0 % n) - 2) }
        }
        px = .allocate(capacity: Self.W * Self.H)
    }
    deinit { px.deallocate() }     // 11 KB: malloc's

    /// The line at time t (ms on the 30 fps grid), or nil when nothing shows.
    func image(_ t: Double, rx: Double, hw: Double) -> CGImage? {
        let u = IntroTiming.u0 + t, rd = u + IntroTiming.P - IntroTiming.MOVE
        if u > IntroTiming.quietU { return nil }
        let x0 = jsRound(rx - Double(Self.W - 2) / 2)
        px.update(repeating: 0)
        var any = false
        for (j, c) in IntroTiming.tag.enumerated() where c != " " {
            let x = x0 + (Double(j) + 0.5) * 8
            let pass = IntroTiming.read * einv(cl((x - (rx - hw)) / (2 * hw)))
            let out = cl((u - IntroTiming.uOut - 12 * Double(j)) / 240)
            let e = min(cl((rd - pass + 60 * (bay(j, 3) - 0.5)) / 260), 1 - out)
            let ch: Character, op: Double
            if e >= 1 { ch = c; op = 1 }
            else if e <= 0 { continue }
            else if e < NZ {
                guard speck(j, 9, e, t, 0.6) else { continue }
                ch = IntroShade.chars[IntroShade.speckGlyphs[Int(ihash(j, 9, slot(j, 9, t) + 7) * 8)]]; op = 0.45
            } else { ch = Array(" .-:~+=*")[1 + min(6, Int((e - NZ) / (1 - NZ) * 7))]; op = 0.55 + 0.45 * (e - NZ) / (1 - NZ) }
            let s = colour[Int(jsRound(op * 255))]
            for q in glyphs[ch] ?? [] {
                let y = Int(q >> 6), xx = j * 8 + Int(q & 63)
                if y >= 0 && y < Self.H && xx >= 0 && xx < Self.W { px[y * Self.W + xx] = s; any = true }
            }
        }
        return any ? IntroArt.cgImage(Self.W, Self.H) { $0.update(from: px.baseAddress!, count: px.count) } : nil
    }
    /// The line's left edge in body points (the prototype centres it on the reader by its measured width, 8 px a character).
    static func left(rx: Double) -> Double { jsRound(rx - Double(W - 2) / 2) }
}
