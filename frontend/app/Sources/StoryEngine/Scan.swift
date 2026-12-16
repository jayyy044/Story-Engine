import AppKit
import CoreText
import QuartzCore
import SwiftUI

// The scan screen (docs/superpowers/specs/2026-12-15-scan-screen-design.md; the look and motion of
// docs/design/flow/scan-sim.html and terminal-atelier-v3.html): the running count, READING and SCORE, the window where each
// photo resolves from ASCII and lands on a pile of 3, the strip (a ruler past 17 photos), and at the end the weak photos and
// close calls marked, the summary line and Continue.

// MARK: timing

/// Every timing of the scan screen, in ms, in one place. Start values come from scan-sim.html (v3's read, and the real engine
/// as measured there); tune them here against the engine.
enum ScanTiming {
    /// photos.jsonl is checked this often while the engine runs (the sim: 250). A check reads only the bytes added since the last.
    static let poll = 100
    /// One photo's turn (v3's readShot): its ASCII at each cell height (pt at layout scale 1), coarse to fine, `step` ms each,
    static let steps = [16, 12, 8, 6, 4]
    static let step = 32
    /// then the photo develops over its ASCII.
    static let develop = 90
    /// Each window drops onto the pile: a spring of `drop` ms with `dropBounce` (it settles 1-2 px and about 0.2 deg past its
    /// spot, then rests), falling with its coarsest ASCII, which holds `fallHold` ms; the rest of the resolve comes as it lands.
    /// The window under it is nudged `nudgeAt` ms in, for `nudge` ms. (Distances and angles: ScanPlayer.fall, twist, lift.)
    static let drop = 300, fallHold = 100
    static let dropBounce = 0.35
    static let nudgeAt = 140, nudge = 70
    /// A photo's reveal lasts at least this long before the next may start (its resolve and develop fill it). A reveal starts
    /// only once its photo is prepared (decoded, its ASCII made), so nothing shows half-loaded.
    static let minReveal = 250
    /// The window may run this many photos behind the engine at the normal pace: a queue of prepared photos that smooths the
    /// engine's jitter (its lines come 0.2-0.45 s apart). One more behind: the short resolve (`fastSteps`, no minimum). Two
    /// more, or once the engine has exited: straight to the newest, the ones between settling into the strip without a turn.
    /// So the screen ends promptly when the engine does.
    static let buffer = 1
    static let fastSteps = [16, 8, 4]
    /// Photos prepared ahead of the engine, low priority, in the order it walks the folder (readdir), before their lines arrive.
    /// AFTERIMG_PREFETCH=n overrides it (0: off), to measure whether it slows the engine.
    static let prefetch = ProcessInfo.processInfo.environment["AFTERIMG_PREFETCH"].flatMap { Int($0) } ?? 2
    /// Reduce Motion: no resolve, no drop, no tilt; each photo crossfades in and shows at least `still`.
    static let still = 233, crossfade = 200
    /// The file name and score resolve from glyph noise, one character per `scramble`; the noise changes every `noise`.
    static let scramble = 11, noise = 33
    /// A grid cell's thumbnail fades in; when a new row starts, the grid scrolls up a row.
    static let cell = 200, scroll = 420
    /// The ending: the strip's marks fade in; the summary line and Continue come in.
    static let marks = 200, summary = 260
    /// Continue slides into the first step, Similar images.
    static let toReview = 560
    /// `--demo-scan` plays a recorded run at the real engine's pace as measured for the sim (scan-sim.html MEAS): model load,
    /// first photo, each later photo (the 42 measured intervals, in a fixed order), a SKIP line, last photo to review.json, exit.
    static let replay = (load: 101, first: 376, skip: 1, end: 20, exit: 5,
                         per: [329, 333, 337, 337, 339, 342, 344, 348, 352, 357, 357, 358, 361, 361, 361, 363, 374, 375, 376, 376, 377,
                               380, 381, 381, 383, 383, 384, 384, 386, 400, 410, 410, 411, 419, 431, 435, 435, 438, 453, 466, 471, 486])
}

private func sleep(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
private let EIN = Animation.timingCurve(0.19, 1, 0.22, 1, duration: 1)   // v3's "in" curve; .speed() sets the duration
private func ein(_ ms: Int) -> Animation { EIN.speed(1000 / Double(ms)) }

// MARK: ASCII

/// v3's asciiPhoto(): a photo as the ramp " .:-=+*#%@" in Departure Mono, Bone on Night, one bitmap pixel per device pixel.
/// The glyphs are the font's own pixels (drawn at 11 px, one font pixel a pixel, antialiasing off), scaled to the cell by area
/// with every device pixel ink or not, so the ASCII is crisp at 1x at every cell size.
enum Ascii {
    static let ramp = Array(" .:-=+*#%@")
    /// Each ramp glyph's font pixels in its 7 x 11 cell (the font's advance at 11 px; the ink sits on rows 2...9).
    private static let font: [[(x: Int, y: Int)]] = {
        let f = CTFontCreateWithName("DepartureMono-Regular" as CFString, 11, nil), n = 16
        return ramp.map { c in
            var buf = [UInt8](repeating: 0, count: n * n)
            buf.withUnsafeMutableBytes { raw in
                let g = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                g.setShouldAntialias(false)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(c), attributes: [
                    .font: f, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]))
                g.textPosition = CGPoint(x: 2, y: 6)    // y up: the baseline 10 rows from the top
                CTLineDraw(line, g)
            }
            return (0..<(n * n)).filter { buf[$0] > 127 }.map { (x: $0 % n - 2, y: $0 / n) }.filter { $0.x >= 0 && $0.x < 7 && $0.y < 11 }
        }
    }()

    /// The glyphs for cells `h` device pixels tall (and 7/11 of that wide): each glyph's device pixels in the cell, a pixel
    /// being ink when the font's ink covers at least 30% of it (so thin strokes survive in the smallest cells).
    static func cells(_ h: Int) -> (w: Int, h: Int, ink: [[(x: Int, y: Int)]]) {
        let w = max(2, Int((Double(h) * 7 / 11).rounded())), fx = Double(w) / 7, fy = Double(h) / 11
        func ov(_ a: Double, _ b: Double, _ lo: Double, _ hi: Double) -> Double { max(0, min(b, hi) - max(a, lo)) }
        let ink = font.map { px -> [(x: Int, y: Int)] in
            var cover = [Double](repeating: 0, count: w * h)
            for p in px {
                let x0 = Double(p.x) * fx, x1 = x0 + fx, y0 = Double(p.y) * fy, y1 = y0 + fy
                for y in Int(y0)..<min(h, Int(y1.rounded(.up))) { for x in Int(x0)..<min(w, Int(x1.rounded(.up))) {
                    cover[y * w + x] += ov(Double(x), Double(x + 1), x0, x1) * ov(Double(y), Double(y + 1), y0, y1)
                } }
            }
            return cover.indices.filter { cover[$0] >= 0.3 }.map { (x: $0 % w, y: $0 / w) }
        }
        return (w, h, ink)
    }

    /// v3's lumGrid(): the photo cover-cropped to a grid `cols` x `rows` whose whole is `aspect` (width / height), its luminance
    /// (sRGB values, Rec. 709 weights) stretched to 0...1 over a span of at least 0.2.
    static func lum(_ img: CGImage, cols: Int, rows: Int, aspect: Double) -> [Float] {
        let iw = Double(img.width), ih = Double(img.height)
        var sw = iw, sh = ih
        if iw / ih > aspect { sw = sh * aspect } else { sh = sw / aspect }
        var px = [UInt8](repeating: 0, count: cols * rows * 4)
        px.withUnsafeMutableBytes { raw in
            let g = CGContext(data: raw.baseAddress, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            g.interpolationQuality = .high
            let kx = Double(cols) / sw, ky = Double(rows) / sh
            g.draw(img, in: CGRect(x: -(iw - sw) / 2 * kx, y: -(ih - sh) / 2 * ky, width: iw * kx, height: ih * ky))
        }
        var L = [Float](repeating: 0, count: cols * rows), lo: Float = 1, hi: Float = 0
        for k in L.indices {
            let v = (0.2126 * Float(px[k * 4]) + 0.7152 * Float(px[k * 4 + 1]) + 0.0722 * Float(px[k * 4 + 2])) / 255
            L[k] = v; lo = min(lo, v); hi = max(hi, v)
        }
        let span = max(hi - lo, 0.2)
        return L.map { ($0 - lo) / span }
    }

    /// One frame, `w` x `h` device pixels, of cells `cellH` device pixels tall.
    static func frame(_ img: CGImage, w: Int, h: Int, cellH: Int) -> CGImage {
        let c = cells(cellH), cols = (w + c.w - 1) / c.w, rows = (h + c.h - 1) / c.h
        let L = lum(img, cols: cols, rows: rows, aspect: Double(cols * c.w) / Double(rows * c.h))
        let night: UInt32 = 0xFF0A_0A0C, bone: UInt32 = 0xFFAD_ACA6
        return IntroArt.cgImage(w, h) { o in
            o.update(repeating: night, count: w * h)
            for r in 0..<rows { for q in 0..<cols {
                let g = Int((L[r * cols + q] * 9).rounded())
                guard g > 0 else { continue }
                let x0 = q * c.w, y0 = r * c.h
                for p in c.ink[g] where x0 + p.x < w && y0 + p.y < h { o[(y0 + p.y) * w + x0 + p.x] = bone }
            } }
        }
    }
}

// MARK: geometry

/// The scan screen at one layout scale (the start screen's, StartScreen.placement) on a screen of `D` device pixels a point.
struct ScanGeometry: Equatable, Sendable {
    var layout: CGFloat = 1
    var D: CGFloat = 2
    /// The window's body: the box less its lines and its 26 pt title row (550 x 427 at layout 1), as BoxWindow's.
    var body: CGSize {
        CGSize(width: (552 * layout).rounded() - 2, height: (454 * layout).rounded() - (26 * layout).rounded() - 2)
    }
    /// A strip cell's side.
    var cell: CGFloat { (28 * layout).rounded() }
}

/// What one photo's turn needs, made off the main thread as its line arrives: the photo for its window on the pile, its ASCII
/// frames (the window's whole body; only for the turn, dropped after it) and its strip thumbnail.
struct ScanPrep: @unchecked Sendable {
    let g: ScanGeometry             // the layout and scale it was made for
    let image: CGImage              // the body's size, in device pixels
    let frames: [Int: CGImage]      // by cell height, pt at layout 1 (ScanTiming.steps)
    let thumb: CGImage?             // a strip cell's size

    /// The colour space everything is made in: the main screen's (ScanScreen sets it). Each image is made here, off the main
    /// thread, at exactly the device pixels it shows at and in the screen's space, so Core Animation shows it as it is. An
    /// image that needed resampling or colour matching was prepared on a queue the main thread then waited for at commit: a
    /// late frame as a photo developed (seen with `sample`, 2026-12-15).
    nonisolated(unsafe) static var space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func make(_ url: URL, _ g: ScanGeometry, ascii: Bool, thumb: Bool) -> ScanPrep? {
        let b = g.body, w = Int(b.width * g.D), h = Int(b.height * g.D)
        // decoded big enough that the body's crop needs no upscaling
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let pw = (props[kCGImagePropertyPixelWidth] as? Double) ?? 1, ph = (props[kCGImagePropertyPixelHeight] as? Double) ?? 1
        let cover = max(b.width / CGFloat(min(pw, ph)), b.height / CGFloat(min(pw, ph))) * CGFloat(max(pw, ph))
        guard let img = ThumbCache.decode(url, Int((max(b.width, b.height, cover) * g.D).rounded(.up))),
              let photo = fill(img, w, h) else { return nil }
        var frames: [Int: CGImage] = [:]
        if ascii {
            for s in ScanTiming.steps {
                if Task.isCancelled { return nil }
                frames[s] = fill(Ascii.frame(img, w: w, h: h, cellH: max(2, Int((CGFloat(s) * g.layout * g.D).rounded()))), w, h)
            }
        }
        return ScanPrep(g: g, image: photo, frames: frames, thumb: thumb ? Self.thumb(url, g) : nil)
    }
    /// A strip cell's photo, the cell's size.
    static func thumb(_ url: URL, _ g: ScanGeometry) -> CGImage? {
        let px = Int(g.cell * g.D)
        return ThumbCache.decode(url, px * 3).flatMap { fill($0, px, px) }
    }
    /// `img` scaled to cover `w` x `h` pixels, centred and cropped, in the screen's colour space.
    static func fill(_ img: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        let iw = CGFloat(img.width), ih = CGFloat(img.height), k = max(CGFloat(w) / iw, CGFloat(h) / ih)
        ctx.draw(img, in: CGRect(x: (CGFloat(w) - iw * k) / 2, y: (CGFloat(h) - ih * k) / 2, width: iw * k, height: ih * k))
        return ctx.makeImage()
    }
}

// MARK: the player

/// Text that resolves from glyph noise, left to right (v3's scramble()).
@MainActor @Observable
final class Scramble {
    private(set) var text: String
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let noise = Array(".:-=+*#%@")

    init(_ text: String = "") { self.text = text }

    func set(_ target: String, still: Bool) {
        task?.cancel()
        guard !still else { text = target; return }
        let chars = Array(target), t0 = ContinuousClock.now, salt = Int.random(in: 0..<1_000_000)
        task = Task { [weak self] in
            for frame in 0... {
                guard let self, !Task.isCancelled else { return }
                let n = Int((ContinuousClock.now - t0) / .milliseconds(ScanTiming.scramble))
                self.text = String(chars.indices.map { k in
                    if k < n || chars[k] == " " { return chars[k] }
                    var h = UInt32(truncatingIfNeeded: salt &+ k &* 977) ^ (UInt32(truncatingIfNeeded: frame) &* 0x9E37_79B1)
                    h = (h ^ (h >> 13)) &* 0x85EB_CA6B; h ^= h >> 16
                    return Self.noise[Int(h % UInt32(Self.noise.count))]
                })
                if n >= chars.count { return }
                await sleep(ScanTiming.noise)
            }
        }
    }
}

/// Plays a scan: photos arrive from the engine (`arrive`), each gets its turn in the window at the pace of ScanTiming, catching
/// up when the engine runs ahead; when review.json is in (`finish`) the last photo lands and the ending shows.
@MainActor @Observable
final class ScanPlayer {
    /// A window on the pile (v1's window: frame, title row, the photo in its body), the newest on top. `drop` 0 is the top of
    /// its fall, 1 at rest; `nudge`: the window dropped on it knocks it.
    struct Card: Identifiable {
        let id: Int; let slot: Int; let file: String; var image: CGImage?; var angle = 0.0; var drop = 1.0; var nudge = false
    }
    enum Mark { case weak }
    /// The pile's looping pattern, a photo taking slot (its turn) % 3: tilts in degrees (left, right, slight left) and small
    /// offsets in pt at layout 1, so it reads hand-dropped rather than spun on one centre.
    static let angles = [-2.0, 2.5, -1.0]
    static let offsets = [CGSize(width: -7, height: 4), CGSize(width: 6, height: -5), CGSize(width: 1, height: 7)]
    /// A drop starts this far from its spot (pt at layout 1), upright, this much larger (closer), and turns into its tilt.
    static let fall = CGSize(width: -6, height: -26), lift = 0.045

    let total: Int
    let folder: URL
    private(set) var photos: [PhotoInfo] = []      // photos.jsonl's photo lines so far, in the engine's order
    private(set) var count = 0                     // shown in the big count
    let title = Scramble("Starting"), reading = Scramble(), score = Scramble()
    private(set) var ascii: CGImage?               // the top window's body while it resolves
    private(set) var pile: [Card] = []             // oldest first: the newest is on top
    private(set) var settled: Set<Int> = []        // photos the strip or ruler shows as read
    private(set) var thumbs: [Int: CGImage] = [:]  // grid cells: every photo read (ponytail: ~3 KB each at 1x, 12 at 2x;
                                                   // release far-off rows if folders reach the thousands)
    private(set) var ended = false
    private(set) var marks: [Int: Mark] = [:]
    private(set) var summary = (photos: 0, weak: 0, sets: 0)
    var still = false                              // Reduce Motion
    var geometry = ScanGeometry()
    /// --snapshot-scan maps its photos to the sample files.
    @ObservationIgnored var source: ((String) -> URL)?
    /// A turn's ASCII is on screen (FrameMonitor watches the frames then).
    @ObservationIgnored private(set) var resolving = false

    @ObservationIgnored private var finished = false
    @ObservationIgnored private var wake: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var preps: [String: Task<ScanPrep?, Never>] = [:]   // by file: on arrival, or ahead of it
    @ObservationIgnored private var order: [String] = []    // the folder's photos as the engine walks them (prefetch)
    @ObservationIgnored private var shown = -1               // the last photo that had its turn, or was skipped past
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var turns = 0
    @ObservationIgnored private var monitor: FrameMonitor?

    init(total: Int, folder: URL) {
        self.total = total
        self.folder = folder
    }

    func url(_ i: Int) -> URL { url(photos[i].file) }
    func url(_ file: String) -> URL { source?(file) ?? folder.appendingPathComponent(file) }

    func start() {
        if ScanLog.on { monitor = FrameMonitor(self) }
        order = Self.engineOrder(folder)
        prefetch(from: 0)
        loop = Task { await run() }
    }

    /// The folder's photos in the order the engine reads them: std::filesystem::directory_iterator is readdir, unsorted, and
    /// so is this (no sorting; hidden files and non-photos left out).
    static func engineOrder(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(StoryFiles.isPhoto)
    }
    func stop() {
        loop?.cancel()
        preps.values.forEach { $0.cancel() }
        preps = [:]
        monitor?.stop()
        resume()
    }

    /// New photos.jsonl lines. Only the photos count (imageCount's files): .DS_Store and a .mov's SKIP lines don't. Each is
    /// prepared now, unless it was prepared ahead; then the next files the engine will read are.
    func arrive(_ lines: [PhotoInfo]) {
        let new = lines.filter { StoryFiles.isPhoto($0.file) }
        guard !new.isEmpty else { return }
        for p in new {
            ScanLog.note("arrive \(photos.count) \(p.file) \(preps[p.file] == nil ? "not prefetched" : "prefetched")")
            photos.append(p)
            if p.type != "SKIP" { prepare(p.file, .userInitiated) }
        }
        if let k = order.firstIndex(of: new.last!.file) { prefetch(from: k + 1) }
        // keep only what can still show: the photos waiting for their turn, and the prefetched ones
        let keep = Set(photos[(shown + 1)...].map(\.file)).union(order.dropFirst((order.firstIndex(of: new.last!.file) ?? order.count) + 1).prefix(ScanTiming.prefetch))
        for (f, t) in preps where !keep.contains(f) { t.cancel(); preps[f] = nil }
        resume()
    }

    private func prefetch(from k: Int) {
        let seen = Set(photos.map(\.file))
        for f in order.dropFirst(k).prefix(ScanTiming.prefetch) where !seen.contains(f) { prepare(f, .utility) }
    }

    /// review.json is in: the marks and the summary wait for the last photo to land.
    func finish(_ review: Review, scores: [String: Double]) {
        ScanLog.note("review in")
        let weak = Set(review.flagged)      // close calls included (AppState.load)
        for (i, p) in photos.enumerated() where weak.contains(p.file) { marks[i] = .weak }
        summary = (photos.count, review.flagged.count, review.groups.count)
        finished = true
        resume()
    }

    private func resume() { wake?.resume(); wake = nil }

    private func run() async {
        while !Task.isCancelled {
            let back = photos.count - 1 - shown
            if back > 0 {
                let jump = finished || back > ScanTiming.buffer + 1, next = jump ? photos.count - 1 : shown + 1
                for i in (shown + 1)..<next { ScanLog.note("skip \(i)"); settle(i, nil) }
                await turn(next, fast: jump || back > ScanTiming.buffer)
                shown = next
                continue
            }
            if finished { break }
            await withCheckedContinuation { wake = $0 }
        }
        guard !Task.isCancelled else { return }
        ScanLog.note("ended")
        monitor?.stop()
        withAnimation(still ? .linear(duration: 0.2) : ein(ScanTiming.summary)) { ended = true }
    }

    private func prepare(_ file: String, _ priority: TaskPriority) {
        guard preps[file] == nil else { return }
        let url = url(file), g = geometry, ascii = !still
        preps[file] = Task.detached(priority: priority) {
            let p = ScanPrep.make(url, g, ascii: ascii, thumb: true)
            ScanLog.note("ready \(file)\(p == nil ? " (failed)" : "")")
            return p
        }
    }

    /// Photo i's turn, once it is prepared: count, name and score; its ASCII from coarse to fine; the photo develops over it and
    /// its window lands on the pile. At least ScanTiming.minReveal unless catching up.
    private func turn(_ i: Int, fast: Bool) async {
        let p = photos[i]
        if p.type != "SKIP" { prepare(p.file, .userInitiated) }
        guard let task = preps[p.file] else { settle(i, nil); return }     // a SKIP line (it couldn't be decoded): no turn
        var prep = await task.value          // nothing changes on screen until the photo is ready
        preps[p.file] = nil
        // made for another size: prefetched before the screen set its size and scale, or before the window was resized
        if let made = prep, made.g != geometry {
            let url = url(i), g = geometry, ascii = !still
            ScanLog.note("remake \(p.file)")
            prep = await Task.detached(priority: .userInitiated) { ScanPrep.make(url, g, ascii: ascii, thumb: true) }.value
        }
        guard !Task.isCancelled else { return }
        guard let prep else { settle(i, nil); return }
        let t0 = ContinuousClock.now
        ScanLog.note("reveal \(i)")
        count = i + 1
        title.set(p.file, still: still)
        reading.set(p.file, still: still)
        score.set(p.score.map { String(format: "%.2f", $0) } ?? "–", still: still)
        turns += 1
        let id = turns
        if still || prep.frames.isEmpty {               // one window at a time, upright, no resolve: a crossfade
            ascii = nil
            withAnimation(.easeInOut(duration: Double(ScanTiming.crossfade) / 1000)) {
                pile = [Card(id: id, slot: 0, file: p.file, image: prep.image)]
            }
            ScanLog.note("photo \(i)")
            settle(i, prep.thumb)
            await sleep(ScanTiming.still)
            return
        }
        // a new window drops onto the pile with its coarsest ASCII, into its slot's tilt; the window three turns back fades
        // from under the pile
        let slot = (id - 1) % 3, steps = fast ? ScanTiming.fastSteps : ScanTiming.steps
        resolving = true
        ascii = prep.frames[steps[0]]
        withAnimation(ein(ScanTiming.drop)) { pile.removeAll { $0.slot == slot } }
        pile.append(Card(id: id, slot: slot, file: p.file, angle: Self.angles[slot], drop: 0))
        await sleep(16)             // a frame at the top of the fall
        if let k = pile.firstIndex(where: { $0.id == id }) {
            withAnimation(.spring(duration: Double(ScanTiming.drop) / 1000, bounce: ScanTiming.dropBounce)) { pile[k].drop = 1 }
        }
        if let under = pile.dropLast().last?.id { Task { await nudge(under) } }
        await sleep(fast ? ScanTiming.step : ScanTiming.fallHold)
        // the rest of the resolve as it lands
        for s in steps.dropFirst() {
            if Task.isCancelled { resolving = false; return }
            if let f = prep.frames[s] { ascii = f }
            await sleep(ScanTiming.step)
        }
        if Task.isCancelled { resolving = false; return }
        // the photo develops over its ASCII
        if let k = pile.firstIndex(where: { $0.id == id }) { withAnimation(ein(ScanTiming.develop)) { pile[k].image = prep.image } }
        ScanLog.note("photo \(i)")
        settle(i, prep.thumb)
        await sleep(ScanTiming.develop)
        resolving = false
        if Task.isCancelled { return }
        ascii = nil
        if !fast { await sleep(ScanTiming.minReveal - Int((ContinuousClock.now - t0) / .milliseconds(1))) }
    }

    /// The window under a drop is knocked down a little as the drop lands, and comes back.
    private func nudge(_ id: Int) async {
        await sleep(ScanTiming.nudgeAt)
        guard let k = pile.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOut(duration: Double(ScanTiming.nudge) / 3000)) { pile[k].nudge = true }
        await sleep(ScanTiming.nudge / 3)
        guard let k = pile.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOut(duration: Double(ScanTiming.nudge) * 2 / 3000)) { pile[k].nudge = false }
    }

    /// Photo i is read: the grid shows it (its thumbnail fades in when it's ready).
    private func settle(_ i: Int, _ thumb: CGImage?) {
        guard !settled.contains(i) else { return }
        settled.insert(i)
        count = max(count, i + 1)
        preps[photos[i].file]?.cancel()
        preps[photos[i].file] = nil
        let fade: Animation? = still ? nil : ein(ScanTiming.cell)
        if let thumb { withAnimation(fade) { thumbs[i] = thumb }; return }
        guard photos[i].type != "SKIP" else { return }
        let url = url(i), g = geometry
        Task {
            guard let t = await Task.detached(priority: .utility, operation: { ScanPrep.thumb(url, g) }).value else { return }
            withAnimation(fade) { thumbs[i] = t }
        }
    }

    /// --snapshot-scan: the screen at one moment, everything made now. `n` photos read (the last 3 on the pile); `step`: the
    /// next photo's ASCII at that cell height, its window `fall` of the way down (past 1: the settle); `review`: the ending.
    func pin(_ lines: [PhotoInfo], read n: Int, step: Int? = nil, fall: Double = 1, review: (Review, [String: Double])? = nil) {
        photos = lines
        for i in 0..<n {
            settled.insert(i)
            thumbs[i] = ScanPrep.thumb(url(i), geometry)
            guard i >= n - (still ? 1 : 3), let prep = ScanPrep.make(url(i), geometry, ascii: false, thumb: false) else { continue }
            let slot = still ? 0 : i % 3
            pile.append(Card(id: i + 1, slot: slot, file: lines[i].file, image: prep.image, angle: still ? 0 : Self.angles[slot]))
        }
        var current = n - 1
        if let step, n < lines.count, let prep = ScanPrep.make(url(n), geometry, ascii: true, thumb: false), let f = prep.frames[step] {
            let slot = n % 3
            pile.removeAll { $0.slot == slot }
            pile.append(Card(id: n + 1, slot: slot, file: lines[n].file, angle: Self.angles[slot], drop: fall))
            ascii = f
            current = n
        }
        count = current + 1
        if current >= 0 {
            let p = lines[current]
            title.set(p.file, still: true); reading.set(p.file, still: true)
            score.set(p.score.map { String(format: "%.2f", $0) } ?? "–", still: true)
        }
        if let (r, s) = review { finish(r, scores: s); ended = true }
    }
}

/// AFTERIMG_SCAN_LOG=1: the scan's moments on stderr, in seconds from the scan's start: each line's arrival, its ASCII and its
/// photo on screen (the state change; the screen shows it at the next frame), photos skipped while catching up, the end.
enum ScanLog {
    static let on = ProcessInfo.processInfo.environment["AFTERIMG_SCAN_LOG"] != nil
    nonisolated(unsafe) static var t0 = Date()
    static func note(_ s: @autoclosure () -> String) {
        guard on else { return }
        FileHandle.standardError.write(Data(String(format: "%8.3f %@\n", Date().timeIntervalSince(t0), s()).utf8))
    }
}

/// With ScanLog on: the display's frames while a turn's ASCII is on screen. A frame that comes more than 1.5 refresh periods
/// after the one before is counted late (the main thread missed it).
@MainActor
final class FrameMonitor: NSObject {
    private weak var player: ScanPlayer?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0, late = 0, worst = 0.0

    init(_ p: ScanPlayer) {
        player = p
        super.init()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard let p = player, p.resolving, last > 0 else { return }
        let dt = l.timestamp - last, period = l.targetTimestamp - l.timestamp
        frames += 1
        worst = max(worst, dt)
        if dt > 1.5 * period { late += 1; ScanLog.note(String(format: "late frame: %.1f ms", dt * 1000)) }
    }
    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        ScanLog.note(String(format: "frames during the resolves: %d, late: %d, worst %.1f ms", frames, late, worst * 1000))
    }
}

// MARK: the screen

/// The left column (count, READING and SCORE, strip) and the window, where the start screen's text and box are, so the box
/// stays put; at the end the summary line and Continue in a row above them, as v3's review header. A scan can't be stopped
/// (the owner: once it starts there's no point); quitting the app stops the engine (Engine.run).
struct ScanScreen: View {
    @Environment(AppState.self) private var state
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let p = state.player {
            GeometryReader { geo in
                let D: CGFloat = displayScale > 1.5 ? 2 : 1, at = StartScreen.placement(geo.size, D: D), s = at.s
                let col = (552 * s).rounded(), wh = (454 * s).rounded()
                ZStack(alignment: .topLeading) {
                    header(p, s).frame(width: 2 * col + at.gap, height: (40 * s).rounded())
                        .padding(.leading, at.left).padding(.top, at.top - (102 * s).rounded())
                    ScanColumn(player: p, s: s).frame(width: col, height: wh, alignment: .topLeading)
                        .padding(.leading, at.left).padding(.top, at.top)
                    ScanPile(player: p, s: s).frame(width: col, height: wh)
                        .padding(.leading, at.left + col + at.gap).padding(.top, at.top)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .onAppear {
                    p.geometry = ScanGeometry(layout: s, D: D)
                    if let cs = NSScreen.main?.colorSpace?.cgColorSpace { ScanPrep.space = cs }
                }
                .onChange(of: ScanGeometry(layout: s, D: D)) { _, g in p.geometry = g }
            }
            .onAppear { p.still = reduceMotion }
            .onChange(of: reduceMotion) { p.still = reduceMotion }
        }
    }

    private func header(_ p: ScanPlayer, _ s: CGFloat) -> some View {
        let enter: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8))
        return HStack(spacing: 24) {
            if p.ended {
                summary(p, s).transition(enter)
            }
            Spacer(minLength: 0)
            if p.ended {
                ContinueButton(s: s) {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.2)
                                  : .timingCurve(0.76, 0, 0.24, 1, duration: Double(ScanTiming.toReview) / 1000)) { state.continueToReview() }
                }
                .transition(enter)
            }
        }
    }

    /// "17 photos, 7 flagged, 2 sets of similar images", as v3's .rh h2: the flagged count in Signal ("flagged", not "weak": the owner, 2026-12-15).
    private func summary(_ p: ScanPlayer, _ s: CGFloat) -> some View {
        let n = p.summary
        let weak = Text(n.weak == 0 ? "none flagged" : "\(n.weak) flagged").foregroundStyle(n.weak == 0 ? Theme.paper : Theme.signal)
        let sets = n.sets == 0 ? "no similar images" : n.sets == 1 ? "1 set of similar images" : "\(n.sets) sets of similar images"
        return (Text(n.photos == 1 ? "1 photo, " : "\(n.photos) photos, ") + weak + Text(", \(sets)"))
            .font(Theme.sans(32 * s)).tracking(-0.96 * s).foregroundStyle(Theme.paper)
            .lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

struct ScanColumn: View {
    let player: ScanPlayer
    let s: CGFloat

    /// --snapshot-scan's comparison: the labels in Departure Mono 22, Bone (shipped: Hubot Sans 13.5).
    static var monoLabels = false

    var body: some View {
        let digits = player.total >= 100 ? 3 : 2
        let n = String(min(player.count, max(player.total, player.count))).leftPadded(digits)
        VStack(alignment: .leading, spacing: 0) {
            (Text(n).foregroundStyle(Theme.paper) + Text("/\(player.total)").foregroundStyle(Theme.bone))
                .font(Theme.sans(76 * s, 380).monospacedDigit()).tracking(-3.42 * s)
                .frame(height: (80 * s).rounded(), alignment: .leading)
                .padding(.top, (-12 * s).rounded())
                .accessibilityLabel("\(player.count) of \(player.total) photos read")
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: (12 * s).rounded()) {
                row("READING", player.reading)
                row("SCORE", player.score)
            }
            .padding(.top, (34 * s).rounded())
            Spacer(minLength: 0)
            ScanGrid(player: player, s: s)
        }
    }

    /// The label in Hubot Sans 13.5 pt (scaled with the layout), regular, Bone, caps with slight tracking: secondary to the
    /// value, in Hubot Sans 22 pt at weight 350, tabular digits, Paper, on the label's baseline.
    private func row(_ label: String, _ value: Scramble) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Group {
                if Self.monoLabels { Text(label).font(Theme.mono(22)).tracking(Theme.monoTracking * 2) }
                else { Text(label).font(Theme.sans(13.5 * s, 400)).tracking(0.6 * s) }
            }
            .foregroundStyle(Theme.bone)
            .frame(width: ((Self.monoLabels ? 120 : 88) * s).rounded(), alignment: .leading)
            ScrambleText(value: value, font: Theme.sans(22 * s, 350).monospacedDigit(), tracking: 0, colour: Theme.paper)
        }
    }
}

private extension String {
    func leftPadded(_ n: Int) -> String { count >= n ? self : String(repeating: "0", count: n - count) + self }
}

/// A Scramble's text, alone in its view so its 30 fps changes redraw only this.
private struct ScrambleText: View {
    let value: Scramble
    let font: Font
    let tracking: CGFloat
    let colour: Color
    init(value: Scramble, font: Font, tracking: CGFloat, colour: Color) {
        self.value = value; self.font = font; self.tracking = tracking; self.colour = colour
    }
    init(value: Scramble, size: CGFloat, colour: Color) {   // Departure Mono at `size`
        self.init(value: value, font: Theme.mono(size), tracking: Theme.monoTracking * size / 11, colour: colour)
    }
    var body: some View {
        Text(value.text).font(font).tracking(tracking).foregroundStyle(colour).lineLimit(1).truncationMode(.middle)
    }
}


/// Every photo read, in order, as a grid from the bottom left: 28 pt cells 32 pt apart, as many to a row as the column holds.
/// A new row comes in below, the rows above moving up; `rows` rows are in view and older ones scroll out of the top, fading
/// (whole pixels at 1x). At the end flagged photos (close calls included) dim with v3's Signal underline (2 pt, 8 pt under); a grid taller than its view can then be scrolled.
struct ScanGrid: View {
    let player: ScanPlayer
    let s: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var back: CGFloat = 0        // scrolled back at the end, pt

    static let rows = 5
    /// The grid's measures at layout scale s in a column `width` wide; `height` holds `rows` rows, the underline under the
    /// last, and a 20 pt band above where the oldest fade out.
    static func metrics(_ s: CGFloat, width: CGFloat) -> (cell: CGFloat, pitch: CGFloat, row: CGFloat, cols: Int, mark: CGFloat, fade: CGFloat, height: CGFloat) {
        let cell = (28 * s).rounded(), pitch = (32 * s).rounded(), row = (44 * s).rounded(), mark = (10 * s).rounded()
        let fade = (20 * s).rounded()
        return (cell, pitch, row, max(1, Int((width + pitch - cell) / pitch)), mark, fade, CGFloat(rows - 1) * row + cell + mark + fade)
    }

    var body: some View {
        GeometryReader { geo in
            let m = Self.metrics(s, width: geo.size.width), n = max(player.total, player.photos.count)
            let started = max(1, (min(max(player.settled.count, 1), max(n, 1)) + m.cols - 1) / m.cols)    // rows begun
            let over = CGFloat(max(0, started - Self.rows)) * m.row       // how far the grid is taller than its view
            // during the scan only the rows in view and the two above (scrolling out); all of them once it can be scrolled
            let from = player.ended ? 0 : max(0, started - Self.rows - 2) * m.cols
            ZStack(alignment: .topLeading) {
                ForEach(from..<min(n, started * m.cols), id: \.self) { i in
                    GridCell(thumb: player.thumbs[i], mark: player.ended ? player.marks[i] : nil,
                             cell: m.cell, under: m.mark, s: s)
                        .offset(x: CGFloat(i % m.cols) * m.pitch, y: CGFloat(i / m.cols) * m.row)
                }
            }
            .modifier(PixelOffset(y: m.fade + CGFloat(Self.rows - started) * m.row + min(back, over), D: displayScale > 1.5 ? 2 : 1))
            .animation(player.still ? nil : ein(ScanTiming.scroll), value: started)
            .animation(player.still ? nil : ein(ScanTiming.marks), value: player.ended)
            .frame(width: geo.size.width, height: m.height, alignment: .topLeading)
            .clipped()
            .overlay(alignment: .top) {     // the fade: Night over the top band (a mask redrew every cell offscreen each frame)
                LinearGradient(colors: [Theme.night, Theme.night.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: m.fade).allowsHitTesting(false)
            }
            .overlay { if player.ended && over > 0 { ScrollCatcher { back = min(over, max(0, back + $0)) } } }
        }
        .frame(height: Self.metrics(s, width: 0).height)
        .accessibilityHidden(true)
    }

}

/// A grid cell, by value: a new thumbnail redraws only its own cell.
private struct GridCell: View {
    let thumb: CGImage?
    let mark: ScanPlayer.Mark?
    let cell, under, s: CGFloat

    var body: some View {
        ZStack {
            if let thumb {
                Image(decorative: thumb, scale: CGFloat(thumb.width) / cell).frame(width: cell, height: cell)
                    .opacity(mark == .weak ? 0.45 : 1).transition(.opacity)
            } else {
                Rectangle().strokeBorder(Theme.rule)
            }
        }
        .frame(width: cell, height: cell)
        .overlay(alignment: .bottom) {
            if mark != nil {
                // flagged (close calls too, since 2026-12-15): Signal, the cell's width
                Rectangle().fill(Theme.signal)
                    .frame(width: cell, height: (2 * s).rounded())
                    .offset(y: under).transition(.opacity)
            }
        }
    }
}

/// An offset in whole device pixels, also while it animates.
private struct PixelOffset: ViewModifier, Animatable {
    var y: CGFloat
    let D: CGFloat
    var animatableData: CGFloat { get { y } set { y = newValue } }
    func body(content: Content) -> some View { content.offset(y: (y * D).rounded() / D) }
}

/// Scroll-wheel and trackpad scrolling over a view, as a change in pt (positive: the content moves down).
private struct ScrollCatcher: NSViewRepresentable {
    let scrolled: (CGFloat) -> Void
    final class V: NSView {
        var scrolled: (CGFloat) -> Void = { _ in }
        override func scrollWheel(with e: NSEvent) { scrolled(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12) }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.scrolled = scrolled }
}

/// The pile: up to 3 windows (v1's: the 1 px Bone frame, the title row with the mark and the file name centred, the photo
/// filling the body), each dropped onto the pile and tilted as a whole to its slot's angle and offset, the newest on top,
/// casting a soft shadow onto those under it. Empty until the first photo is ready.
private struct ScanPile: View {
    let player: ScanPlayer
    let s: CGFloat

    var body: some View {
        ZStack {
            ForEach(player.pile) { c in
                let o = player.still ? .zero : ScanPlayer.offsets[c.slot]
                ScanCard(player: player, card: c, top: c.id == player.pile.last?.id, s: s)
                    .modifier(Drop(t: c.drop, angle: c.angle, s: s))
                    .offset(x: (o.width * s).rounded(), y: (o.height * s).rounded() + (c.nudge ? (2 * s).rounded() : 0))
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.count == 0 ? "Starting" : "Reading \(player.title.text)")
    }
}

/// A window's fall onto the pile, `t` 0 (the top of the fall: above and off its spot, larger, upright, its shadow wide and
/// soft, transparent) to 1 (at rest, tilted, its shadow tight). The spring carries `t` a little past 1 and back: the settle.
/// Transforms and a shadow only: the window's contents aren't redrawn as it falls.
private struct Drop: ViewModifier, Animatable {
    var t: Double
    let angle: Double
    let s: CGFloat
    var animatableData: Double { get { t } set { t = newValue } }

    func body(content: Content) -> some View {
        let u = 1 - t, up = max(0, u)
        content
            .background {
                Rectangle().fill(.black)
                    .shadow(color: .black.opacity(0.6), radius: (6 + 16 * up) * s, y: (3 + 14 * up) * s)
            }
            .scaleEffect(1 + ScanPlayer.lift * u)
            .rotationEffect(.degrees(angle * t))
            .offset(x: ScanPlayer.fall.width * s * u, y: ScanPlayer.fall.height * s * u)
            .opacity(min(1, 3 * t))
    }
}

private struct ScanCard: View {
    let player: ScanPlayer
    let card: ScanPlayer.Card
    let top: Bool                // the newest: its title scrambles, its body shows the ASCII while it resolves
    let s: CGFloat

    var body: some View {
        let title = (26 * s).rounded(), mono = BoxWindow.mono(s), mark = (7 * s).rounded(), b = player.geometry.body
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Theme.night)
            ZStack(alignment: .topLeading) {
                if top, let a = player.ascii {
                    Image(decorative: a, scale: player.geometry.D)      // filtered: on a tilted window
                        .frame(width: b.width, height: b.height, alignment: .topLeading).clipped()
                }
                if let image = card.image {     // develops over the ASCII
                    Image(decorative: image, scale: CGFloat(image.width) / b.width).interpolation(.high)
                        .frame(width: b.width, height: b.height, alignment: .topLeading).clipped()
                        .transition(.opacity)
                }
            }
            .frame(width: b.width, height: b.height, alignment: .topLeading).clipped()
            .padding(.top, title + 1).padding(.leading, 1)
            VStack(spacing: 0) {
                ZStack {
                    Group {
                        if top { ScrambleText(value: player.title, size: mono, colour: Theme.bone) }
                        else { Text(card.file).font(Theme.mono(mono)).tracking(Theme.monoTracking * mono / 11)
                                .foregroundStyle(Theme.bone).lineLimit(1).truncationMode(.middle) }
                    }
                    .padding(.horizontal, (24 * s).rounded())
                    Rectangle().fill(Theme.paper).frame(width: mark, height: mark)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, (10 * s).rounded())
                }
                .frame(height: title)
                Rectangle().fill(Theme.bone).frame(height: 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 1)
            Rectangle().strokeBorder(Theme.bone)
        }
        .compositingGroup()      // the window tilts as one card
    }
}

/// Continue, built as the start screen's CTA (Screens.swift `cta`): an Electric slab, the label and a ⌘↵ keycap. On hover
/// the lit face (Paper, Electric text) wipes in from the side, the CTA's curve on a drag (the owner, 2026-12-15: "mimic the
/// first button").
private struct ContinueButton: View {
    let s: CGFloat
    let action: () -> Void
    @State private var lit = false
    var body: some View {
        Button(action: action) {
            face(ink: false)
                .overlay {
                    face(ink: true)
                        .mask { GeometryReader { g in Rectangle().offset(x: lit ? 0 : g.size.width) } }
                        .animation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.28), value: lit)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { lit = $0 }
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel("Continue")
    }
    private func face(ink: Bool) -> some View {
        let fg = ink ? Theme.electric : Theme.paper
        return HStack(spacing: (22 * s).rounded()) {
            Text("Continue").font(Theme.sans(15 * s, 500)).tracking(-0.075 * s)
            Keycap(color: fg, layout: s, keys: "\u{2318}\u{21B5}")
                .overlay(Rectangle().strokeBorder(fg.opacity(0.5)))
        }
        .foregroundStyle(fg)
        .padding(.leading, (20 * s).rounded()).padding(.trailing, (14 * s).rounded())
        .frame(height: (48 * s).rounded())
        .background(Rectangle().fill(ink ? Theme.paper : Theme.electric))
    }
}
