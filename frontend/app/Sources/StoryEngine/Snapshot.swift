import AppKit
import CryptoKit
import SwiftUI

/// Renders each screen offscreen to a PNG, with real data from a folder that the
/// engine has already processed. Used to review the design; not part of normal use.
@MainActor
enum Snapshot {
    static let size = CGSize(width: 1240, height: 820)

    static func run(out: URL, folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        introPlayed = true      // the start screen as it is after the launch intro, not the intro

        let state = AppState()
        state.autosave = false   // never write into the photo folder from here
        state.folder = folder
        do { try state.load() } catch {
            FileHandle.standardError.write(Data("snapshot: can't load \(folder.path)/.story: \(error)\n".utf8))
            exit(1)
        }
        state.left = []
        state.decided = []
        let review = state.review!

        // Warm the thumbnail cache so the photos are there on the first frame.
        let everyone = Set(review.flagged + review.groups.joined())
        for f in everyone { _ = ThumbCache.shared.load(state.url(f), 720) }
        if let first = review.flagged.first { _ = ThumbCache.shared.load(state.url(first), 1800) }

        // The bundled fonts must resolve by name, or every screen silently falls back to the system font.
        for name in ["HubotSans-ExtraLight", "DepartureMono-Regular"] {
            print("font \(name): \(NSFont(name: name, size: 11) == nil ? "MISSING" : "ok")")
        }
        render(state, "1-start") { state.phase = .start }
        renderView(VStack(spacing: 0) { TitleBar(); StartScreen(pinned: .init(u: BoxMotion.still, dragK: 1, p: 1, over: true)) }
                    .background(Theme.night).environment(state).environment(DropState()).preferredColorScheme(.dark),
                   size: size, to: out.appendingPathComponent("1b-start-drag.png"))
        render(state, "2-running") { state.phase = .running; state.total = 53; state.player = ScanPlayer(total: 53, folder: folder) }
        render(state, "3-near-copies") {   // the biggest set decided (Keep top score) and folded into its pile, the others open
            state.phase = .review; state.step = .groups
            if let biggest = review.groups.max(by: { $0.count < $1.count }) { state.keepOnlyTop(biggest); state.folded.insert(biggest) }
        }
        render(state, "4-weak") {      // entered after the set choice: a flagged photo left out in its set is not shown
            state.step = .flagged
            for f in state.flaggedShown.prefix(2) { state.left.insert(f) }
        }
        render(state, "5-summary") { state.step = .summary }
        // the scan and the review steps at the smallest window
        for (name, setup) in [("2-running", { state.phase = .running }), ("3-near-copies", { state.phase = .review; state.step = .groups }),
                              ("4-weak", { state.step = .flagged }), ("5-summary", { state.step = .summary })] {
            setup()
            renderView(RootView().environment(state).preferredColorScheme(.dark), size: StartScreen.minWindow,
                       to: out.appendingPathComponent("\(name)-min.png"))
        }
        // The whole near-copies page (tall), so every set is visible, including
        // sets with photos that are also weak (both tags show).
        state.step = .groups
        renderView(RootView().environment(state).preferredColorScheme(.dark),
                   size: CGSize(width: 1240, height: 2400), to: out.appendingPathComponent("6-near-copies-all.png"))
        render(state, "7-failed") { state.phase = .failed("Error: could not finish writing embeddings.f32") }
        // the loupe over the Flagged step, as it opens: at its second photo (both arrows), at the default and the smallest
        // window; at its first (no left arrow); and zoomed in as far as it goes
        state.phase = .review
        state.step = .flagged
        let order = state.loupeOrder
        for f in order { _ = ThumbCache.shared.load(state.url(f), 1800) }
        if let first = order.first {
            let opening = order.count > 2 ? order[1] : first
            render(state, "8-loupe") { state.loupe = opening }
            renderView(RootView().environment(state).preferredColorScheme(.dark), size: StartScreen.minWindow,
                       to: out.appendingPathComponent("8-loupe-min.png"))
            render(state, "8-loupe-first") { state.loupe = first }
            render(state, "8-loupe-zoomed") { state.loupe = opening; state.loupeScale = 100 }
            print("loupe: \(opening), \(order.count) photos on its page")
        }
        state.loupe = nil
        // Empty states: a folder with nothing weak and no near-copies.
        state.review = Review(median: review.median, flagBelow: review.flagBelow, flagged: [], groups: [])
        render(state, "9-empty-near-copies") { state.step = .groups }
        render(state, "10-empty-weak") { state.step = .flagged }
        // every flagged photo already left out in its set: the Flagged step has nothing left to show
        render(state, "11-weak-all-in-sets") {
            state.step = .groups
            let inSets = review.groups.map { $0.min { (state.score($0) ?? 0) < (state.score($1) ?? 0) }! }
            state.review = Review(median: review.median, flagBelow: review.flagBelow, flagged: inSets, groups: review.groups)
            state.left = Set(inSets)
            state.step = .flagged
        }

        print("snapshots written to \(out.path)")

        func render(_ state: AppState, _ name: String, _ setup: () -> Void) {
            setup()
            renderView(RootView().environment(state).preferredColorScheme(.dark),
                       size: size, to: out.appendingPathComponent("\(name).png"))
        }
    }

    /// The start screen's conveyor at fixed moments, at screen scale 1 or 2, to set beside the prototype's frames at the
    /// same belt time (`StoryEngine --snapshot-box <out dir> <scale>`). Drag moments replay the window's motion on a 30 fps clock.
    static func runBox(out: URL, scale: CGFloat) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard ConveyorArt.load(layout: 1, screen: scale) != nil else {
            FileHandle.standardError.write(Data("snapshot-box: no conveyor art in the bundle\n".utf8))
            exit(1)
        }
        let P = BoxMotion.P, frame = 1000.0 / 30
        var moments: [(String, BoxWindow.Pinned)] = [
            ("idle-1-a-in", .init(u: 4 * P + 450, dragK: 0, p: 0, over: false)),
            ("idle-2-a-read", .init(u: 4 * P + 1350, dragK: 0, p: 0, over: false)),
            ("idle-3-b-stacked", .init(u: 5 * P + 2000, dragK: 0, p: 0, over: false)),
            ("idle-4-c-carries-pair", .init(u: 6 * P + 450, dragK: 0, p: 0, over: false)),
            ("idle-5-d-stacked", .init(u: 7 * P + 2000, dragK: 0, p: 0, over: false)),
            ("still", .init(u: BoxMotion.still, dragK: 0, p: 0, over: false)),
        ]
        func pin(_ m: BoxMotion, _ over: Bool) -> BoxWindow.Pinned { .init(u: m.u, dragK: m.dragK, p: m.p, over: over) }
        func run(_ m: inout BoxMotion, _ frames: Int) { for _ in 0..<frames { m.advance(frame) } }
        func dragged() -> BoxMotion { var m = BoxMotion(); m.u = 5 * P + 2000; m.setDrag(true); return m }   // a virtual clock: advance() moves it
        var d = dragged()
        moments.append(("drag-0000", pin(d, true))); run(&d, 6)
        moments.append(("drag-0200", pin(d, true))); run(&d, 6)
        moments.append(("drag-0400", pin(d, true))); run(&d, 18)
        moments.append(("drag-full", pin(d, true)))
        var l = dragged(); run(&l, 33); l.setDrag(false); run(&l, 4)
        moments.append(("leave-0133", pin(l, false)))
        var o = dragged(); run(&o, 33); o.drop(); run(&o, 6)
        moments.append(("drop-0200", pin(o, true)))
        for (name, p) in moments {
            renderView(BoxWindow(pinned: p).environment(DropState()).background(Theme.night).preferredColorScheme(.dark),
                       size: CGSize(width: 552, height: 454), scale: scale, to: out.appendingPathComponent("box-\(name).png"))
        }
        let state = AppState()
        state.autosave = false
        for (name, p) in moments where ["idle-3-b-stacked", "drag-full"].contains(name) {
            renderView(VStack(spacing: 0) { TitleBar(); StartScreen(pinned: p) }.background(Theme.night)
                        .environment(state).environment(DropState()).preferredColorScheme(.dark),
                       size: size, scale: scale, to: out.appendingPathComponent("window-\(name).png"))
        }
        // the start screen at the smallest window (scale 0.8), the default, two bigger ones (a maximised 1920 x 1080 screen)
        // and the largest scale, 1.6
        for (w, h) in [(StartScreen.minWindow.width, StartScreen.minWindow.height), (1240, 820), (1600, 1000), (1920, 1080), (1984, 1312)] {
            renderView(VStack(spacing: 0) { TitleBar(); StartScreen(pinned: moments[2].1) }.background(Theme.night)
                        .environment(state).environment(DropState()).preferredColorScheme(.dark),
                       size: CGSize(width: w, height: h), scale: scale, to: out.appendingPathComponent("start-\(Int(w))x\(Int(h)).png"))
        }
        // the title bar on the start screen, then while a scan runs and in review with a 79-character folder name, at the
        // narrowest and the default width
        let long = "Summer 2026 roadtrip through the high desert, night skies and the coast (all)"
        for (phase, name) in [(AppState.Phase.start, "start"), (.running, "scan"), (.review, "review")] {
            state.folder = phase == .start ? nil : URL(fileURLWithPath: "/tmp/" + long + "xy", isDirectory: true)
            state.phase = phase
            for w in [StartScreen.minWindow.width, 1240] {
                renderView(TitleBar().background(Theme.night).environment(state).preferredColorScheme(.dark),
                           size: CGSize(width: w, height: TitleBar.height), scale: scale,
                           to: out.appendingPathComponent("titlebar-\(name)-\(Int(w)).png"))
            }
        }
        print("folder name: \(state.folder!.lastPathComponent.count) characters")
        // each card alone, unread, as drawn for a 1920 x 1080 window (Paper on Night): to set beside the picked renders
        if let a = ConveyorArt.load(layout: StartScreen.scale(CGSize(width: 1920, height: 1080 - TitleBar.height)), screen: scale),
           let cards = a.frames["cards"] {
            for (k, img) in cards.enumerated() where k % 2 == 0 {
                guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { continue }
                let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
                ctx.setFillColor(CGColor(srgbRed: 10 / 255, green: 10 / 255, blue: 12 / 255, alpha: 1)); ctx.fill(r); ctx.draw(img, in: r)
                try? NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])?
                    .write(to: out.appendingPathComponent("card-\(k / 2).png"))
            }
        }
        print("box snapshots at \(Int(scale))x written to \(out.path)")
    }

    /// `StoryEngine --check-belt`: the Core Animation belt's assumptions, on the bundled art. Exits non-zero on a failure.
    static func checkBelt() {
        guard let art = ConveyorArt.load(layout: 1, screen: 1) else { print("check-belt: no conveyor art in the bundle"); exit(1) }
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        // the loop repeats exactly, so a keyframe loop of 12 phases plays the belt forever
        let L = Double(BoxMotion.loopFrames) * 1000 / 30
        for mo in BoxMotion.loop where ConveyorCanvas.items(art, u: mo.u, dragK: 0) != ConveyorCanvas.items(art, u: mo.u + L, dragK: 0) {
            check(false, "loop differs at u \(mo.u)"); break
        }
        // the belt doesn't jump across a phase boundary (it stands still there; the rollers restart their angle each phase)
        for n in 4..<16 {
            let u = Double(n) * BoxMotion.P
            func belt(_ u: Double) -> [ConveyorCanvas.Item] { ConveyorCanvas.items(art, u: u, dragK: 0).filter { ["band", "rollers"].contains($0.key) } }
            check(belt(u - 0.01) == belt(u + 0.01), "belt jumps at phase \(n)")
        }
        // the launch program runs into the loop; its keyframes are built on the main thread when the art arrives
        let launch = BeltProgram(BoxMotion(), moving: true)
        let t = Date()
        _ = ConveyorTracks(art, launch.frames.map { ($0.u, $0.dragK) }, masked: art.loop.masked)
        print(String(format: "launch run: %d frames, keyframes built in %.0f ms", launch.frames.count, Date().timeIntervalSince(t) * 1000))
        check(launch.runs && abs(launch.frames.last!.u - BoxMotion.loopStart) < 1, "launch ends at u \(launch.frames.last!.u)")
        // the label schedule moves forward, sparsely, and the label never changes between entries more than a frame apart
        let t0 = launch.date0
        var it = LabelSchedule(program: launch, labels: art.m.labels).entries(from: t0, mode: .normal), prev = t0, count = 0
        _ = it.next()
        while let d = it.next(), d.timeIntervalSince(t0) < 120 {
            count += 1
            check(d > prev, "schedule not increasing at \(d.timeIntervalSince(t0))")
            if d.timeIntervalSince(prev) > 0.04 {
                func label(_ x: Date) -> String { let m = launch.motion(at: x); return ConveyorCanvas.label(art, u: m.u, dragK: m.dragK) }
                let a = label(prev.addingTimeInterval(0.001)), b = label(d.addingTimeInterval(-0.001))
                check(a == b, "label changed between entries at \(prev.timeIntervalSince(t0)): \(a) / \(b)")
            }
            prev = d
        }
        print("label entries in 120 s: \(count); masked parts: \(art.loop.masked.sorted())")
        // a drag from the loop settles in about half a second and holds; leaving runs back into the loop
        var m = launch.motion(at: t0.addingTimeInterval(20)); m.setDrag(true)
        let drag = BeltProgram(m, at: t0.addingTimeInterval(20), moving: true)
        check(!drag.runs && drag.frames.count < 40, "drag took \(drag.frames.count) frames")
        var l = drag.motion(at: t0.addingTimeInterval(22)); l.setDrag(false)
        let leave = BeltProgram(l, at: t0.addingTimeInterval(22), moving: true)
        check(leave.runs && leave.frames.count < 40, "leave took \(leave.frames.count) frames")
        // a drag shows the card's whole name; after it leaves (riding in, decoding, read) the name stays whole until the next
        // card's decode begins
        for ph in [300.0, 950, 2000] {
            var m = BoxMotion(); m.u = 6 * BoxMotion.P + ph; m.setDrag(true)
            let d0 = Date(), drag = BeltProgram(m, at: d0, moving: true)
            var l = drag.motion(at: d0.addingTimeInterval(1)); l.setDrag(false)
            let leave = BeltProgram(l, at: d0.addingTimeInterval(1), moving: true), whole = art.m.labels[6 % art.m.labels.count]
            check(ConveyorCanvas.label(art, u: m.u, dragK: m.dragTo, held: m.held) == whole, "drag at \(ph) ms doesn't show \(whole)")
            for k in 0..<300 {
                let x = leave.motion(at: d0.addingTimeInterval(1 + Double(k) / 30))
                let s = ConveyorCanvas.label(art, u: x.u, dragK: x.dragK, held: x.held)
                if x.u >= 7 * BoxMotion.P + BoxMotion.MOVE { check(s != whole, "label still \(s) as the next card decodes"); break }
                check(s == whole, "label after a leave at \(ph) ms, frame \(k): '\(s)'")
            }
        }
        // the launch intro's belt: frame by frame where the intro draws it until the intro is over, then at the belt's own
        // speed; the change falls where the belt stands still, and nothing steps further than a frame of the belt's own speed
        let ib = BeltProgram(IntroBelt(u0: IntroTiming.u0, date: Date()).motion, moving: true)
        for k in 1..<ib.frames.count {
            let u = ib.frames[k].u, du = u - ib.frames[k - 1].u
            if u <= IntroTiming.doneU { check(abs(u - IntroTiming.u(Double(k) * 1000 / 30 / IntroTiming.slow)) < 1e-6, "intro belt at frame \(k): u \(u)") }
            else { check(abs(du - 1000.0 / 30) < 1e-6 || ib.frames[k - 1].u < IntroTiming.doneU, "belt after the intro steps \(du) ms at frame \(k)") }
            check(du > 0 && du <= 1000.0 / 30 + 1e-6, "intro belt steps \(du) ms at frame \(k)")
        }
        func at(_ u: Double) -> [String] {   // where each part is and which frame it shows (the reader's own parts aside)
            ConveyorCanvas.items(art, u: u, dragK: 0).filter { $0.key != "sweep" && !$0.key.hasPrefix("read") }
                .map { "\($0.key) \($0.origin) \(ObjectIdentifier($0.image).hashValue)" }
        }
        check(at(IntroTiming.doneU - 1) == at(IntroTiming.doneU + 1), "the belt moves where the intro's slow-down ends")
        print(String(format: "intro belt: %d frames, at its own speed from u %.0f (frame %d)", ib.frames.count, IntroTiming.doneU,
                     ib.frames.firstIndex { $0.u >= IntroTiming.doneU } ?? -1))
        // however the launch intro ends (done, cut short at any moment, or held while the window was hidden), the belt goes on
        // with cards on it: the reader never sweeps an empty belt under a blank label
        var swept = 0
        for u in stride(from: IntroTiming.u0, through: IntroTiming.doneU, by: 50) {
            var m = IntroBelt(u0: u, date: Date()).motion
            m.afterIntro()
            let d0 = Date(), after = BeltProgram(m, at: d0, moving: true)
            for k in 0..<150 {
                let x = after.motion(at: d0.addingTimeInterval(Double(k) / 30)), items = ConveyorCanvas.items(art, u: x.u, dragK: 0)
                guard items.contains(where: { $0.key == "sweep" }) else { continue }
                swept += 1
                if ConveyorCanvas.label(art, u: x.u, dragK: 0).isEmpty || !items.contains(where: { $0.key.hasPrefix("read") }) {
                    check(false, "after an intro ended at u \(Int(u)): the reader sweeps an empty belt at u \(Int(x.u))"); break
                }
            }
        }
        print("after the intro: \(swept) frames of the reader's sweep checked")
        // the same through the real end paths: the start screen with the launch intro over it, offscreen, the intro cut short
        // mid-way by a width-only resize (the layout scale holds: no new art replans the box) or by a move to a 2x screen (new
        // art, whose task was made while the intro ran, replans 250 ms on); within a tick the box's belt is the loop's, with
        // cards on it and their names, and no later replan takes it back to the intro's
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { print("FAIL the intro's end paths not checked: Reduce Motion is on"); bad += 1 } else {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let state = AppState()
            state.autosave = false
            func root(_ D: CGFloat) -> AnyView { AnyView(RootView().environment(state).environment(\.displayScale, D).preferredColorScheme(.dark)) }
            func spin(_ secs: Double, until ok: () -> Bool) -> Bool {
                let end = Date().addingTimeInterval(secs)
                while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
                return ok()
            }
            for (what, screen) in [("a resize", false), ("a move to a 2x screen", true)] {
                introPlayed = false
                var plans: [(at: Date, belt: BeltProgram)] = []
                BoxWindow.planned = { plans.append((Date(), $0)) }
                let host = NSHostingView(rootView: root(1))
                let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false
                win.contentView = host
                defer { BoxWindow.planned = nil; win.contentView = nil; win.close() }
                func u(_ p: (at: Date, belt: BeltProgram), _ at: Date? = nil) -> Double { p.belt.motion(at: at ?? p.at).u }
                guard spin(3, until: { plans.last.map { u($0, Date()) < -1000 } ?? false }) else {
                    check(false, "\(what): the intro's belt never came under the box"); continue
                }
                _ = spin(0.3) { false }                                     // mid-intro
                let n = plans.count, t0 = Date()
                if screen { host.rootView = root(2) } else { win.setContentSize(CGSize(width: 1340, height: 820)) }   // layout 1 both
                guard spin(1, until: { plans.count > n }) else { check(false, "\(what): no new belt after the intro ended"); continue }
                let first = plans[n], ms = first.at.timeIntervalSince(t0) * 1000, u1 = u(first)
                check(ms <= 1000.0 / 30, "\(what): the new belt came \(Int(ms)) ms after the intro ended, not within a tick")
                _ = spin(1) { false }                                       // the new screen's art arrives and replans
                let late = plans[n...].filter { $0.at.timeIntervalSince(t0) > 0.2 }
                print(String(format: "the intro cut short by %@ at u %.0f: the box's belt replanned %.1f ms later at u %.0f; %d replans after, at u %@",
                             what, u(plans[n - 1], t0), ms, u1, late.count, late.map { String(Int(u($0))) }.joined(separator: ", ")))
                if screen { check(!late.isEmpty, "\(what): the new art never replanned the box") }
                for p in plans[n...] where u(p) < u1 - 1 {
                    check(false, "\(what): a replan \(Int(p.at.timeIntervalSince(t0) * 1000)) ms after the intro ended took the belt back to u \(Int(u(p)))")
                }
                let now = Date(), m = plans.last!.belt.motion(at: now), after = BeltProgram(m, at: now, moving: true)
                check(ConveyorCanvas.items(art, u: m.u, dragK: 0).contains { $0.key.hasPrefix("card") || $0.key.hasPrefix("read") },
                      "\(what): no card on the belt after the intro ended (u \(Int(m.u)))")
                var sw = 0
                for k in 0..<150 {
                    let x = after.motion(at: now.addingTimeInterval(Double(k) / 30)), items = ConveyorCanvas.items(art, u: x.u, dragK: 0)
                    guard items.contains(where: { $0.key == "sweep" }) else { continue }
                    sw += 1
                    if ConveyorCanvas.label(art, u: x.u, dragK: 0).isEmpty || !items.contains(where: { $0.key.hasPrefix("read") }) {
                        check(false, "\(what): after the intro, the reader sweeps an empty belt at u \(Int(x.u))"); break
                    }
                }
                check(sw > 0, "\(what): the reader never swept in 5 s after the intro ended")
            }
        }
        print(bad == 0 ? "check-belt ok" : "check-belt: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    @discardableResult
    static func renderView<V: View>(_ view: V, size: CGSize, scale: CGFloat? = nil, to url: URL) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .environment(\.displayScale, scale ?? NSScreen.main?.backingScaleFactor ?? 2))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // let SwiftUI finish (and animations end)
        return capture(host, size: size, scale: scale ?? window.backingScaleFactor, to: url)
    }

    /// `host` as it is drawn now, to a PNG at `url`.
    @discardableResult
    static func capture(_ host: NSView, size: CGSize, scale s: CGFloat, to url: URL) -> NSBitmapImageRep? {
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * s), pixelsHigh: Int(size.height * s),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size   // points: the rep's pixel size sets the scale
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        return rep
    }
}

// MARK: the scan screen

extension Snapshot {
    /// The 17 sample photos (docs/design/assets/photos) as the real engine read them: its photos.jsonl order, scores and sizes,
    /// and its review.json (recorded 2026-12-15 on a scratch copy).
    nonisolated static let samples: [PhotoInfo] = [
        ("hike-summit-01", 0.8178, 1500, 1125), ("concert-crowd-01", 0.5144, 1125, 1500), ("concert-crowd-02", 0.5262, 1500, 1125),
        ("weak-roadtrip-blur", 0.3823, 1500, 1000), ("weak-concert-blur", 0.1197, 1200, 1500), ("roadtrip-windshield-01", 0.6095, 1500, 1000),
        ("party-lights-02", 0.6468, 1500, 997), ("party-lights-01", 0.2049, 999, 1500), ("burst-sunset-b", 0.4893, 1500, 1000),
        ("burst-sunset-a", 0.5048, 1500, 1000), ("weak-party-dark", 0.4157, 1500, 1000), ("burst-valley-b", 0.6026, 1000, 1500),
        ("burst-valley-a", 0.5894, 1000, 1500), ("hike-trail-01", 0.8, 1500, 1000), ("party-cheers-01", 0.5646, 1001, 1500),
        ("city-night-01", 0.4903, 1500, 1000), ("city-night-02", 0.5682, 1500, 1000),
    ].map { PhotoInfo(file: $0.0 + ".jpg", type: "JPEG", score: $0.1, w: $0.2, h: $0.3) }
    nonisolated static let sampleReview = Review(median: 0.5262, flagBelow: 0.4735,
                                     flagged: ["weak-concert-blur.jpg", "party-lights-01.jpg", "weak-roadtrip-blur.jpg", "weak-party-dark.jpg"],
                                     groups: [["burst-sunset-b.jpg", "burst-sunset-a.jpg"], ["burst-valley-b.jpg", "burst-valley-a.jpg"]])

    /// `StoryEngine --snapshot-scan <out dir> <scale>`: the scan screen at fixed moments, at screen scale 1 or 2, from the
    /// sample photos: the first photo resolving, a drop (mid-fall, landing, at rest), the pile of 3, the grid mid-way, the
    /// ending (close calls in light Signal, then in Electric), and a 150-photo folder's grid mid-way and at the end; then the
    /// live player, 17 photos at the engine's pace and 150 fast. Each frame asserts the grid's cells drawn.
    static func runScan(out: URL, scale: CGFloat) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repo.deleteLastPathComponent() }
        let dir = repo.appendingPathComponent("docs/design/assets/photos")
        let scores = Dictionary(uniqueKeysWithValues: samples.map { ($0.file, $0.score!) })
        // 150 photos: img_0001... in the sample order, repeating; weak where the sample is, each name a photo of its own
        let big = (0..<150).map { k -> PhotoInfo in
            let p = samples[k % 17]
            return PhotoInfo(file: String(format: "img_%04d.jpg", k + 1), type: "JPEG", score: p.score, w: p.w, h: p.h)
        }
        let sampleOf = Dictionary(uniqueKeysWithValues: big.enumerated().map { ($1.file, samples[$0 % 17].file) })
        let bigReview = Review(median: sampleReview.median, flagBelow: sampleReview.flagBelow,
                               flagged: big.filter { sampleReview.flagged.contains(sampleOf[$0.file]!) }.map(\.file),
                               groups: (0..<16).map { ["img_\($0)a", "img_\($0)b"] })
        let bigScores = Dictionary(uniqueKeysWithValues: big.map { ($0.file, $0.score!) })
        let moments: [(String, [PhotoInfo], Int, Int?, Review?, Double)] = [
            ("1-first-resolving", samples, 0, 12, nil, 1),
            ("1b-drop-midfall", samples, 3, 16, nil, 0.45),
            ("1c-drop-landing", samples, 3, 8, nil, 1.07),
            ("1d-drop-rest", samples, 3, 4, nil, 1),
            ("2-pile-of-3", samples, 3, nil, nil, 1),
            ("3-grid-midway", samples, 9, 6, nil, 1),
            ("4-end-yellow", samples, 17, nil, sampleReview, 1),
            ("6-grid-midway-150", big, 70, 8, nil, 1),
            ("7-grid-end-150", big, 150, nil, bigReview, 1),
        ]
        let content = CGSize(width: size.width, height: size.height - TitleBar.height)
        var bad = 0
        // the grid's cells in view with n photos read: the rows begun, up to ScanGrid.rows of them (the bottom one partly full)
        let cols = ScanGrid.metrics(StartScreen.placement(content, D: scale).s, width: gridWidth(scale)).cols
        func inView(_ n: Int) -> Int { n - max(0, (n + cols - 1) / cols - ScanGrid.rows) * cols }
        func expectStrip(_ rep: NSBitmapImageRep?, _ want: Int, _ name: String, upTo most: Int? = nil) {
            let got = rep.map { gridCells($0, scale: scale) } ?? -1, most = most ?? want
            print("\(name): \(got) grid thumbnails drawn (want \(want == most ? "\(want)" : "\(want)-\(most)"))")
            if got < want || got > most { bad += 1; print("FAIL \(name): the grid drew \(got) thumbnails, want \(want)-\(most)") }
        }
        for (name, lines, n, step, review, fall) in moments {
            let state = AppState()
            state.autosave = false
            state.folder = URL(fileURLWithPath: "/Users/owner/Pictures/Summer 2026", isDirectory: true)
            state.total = lines.count
            let p = ScanPlayer(total: lines.count, folder: dir)
            p.source = { dir.appendingPathComponent(sampleOf[$0] ?? $0) }
            p.geometry = ScanGeometry(layout: StartScreen.scale(content), D: scale)
            let sc = lines.count == 150 ? bigScores : scores      // as AppState.load: close calls flagged with the rest
            p.pin(lines, read: n, step: step, fall: fall, review: review.map { ($0.flaggingCloseCalls(sc), sc) })
            state.player = p
            state.phase = .running
            let rep = renderView(RootView().environment(state).preferredColorScheme(.dark), size: size, scale: scale,
                                 to: out.appendingPathComponent("scan-\(name).png"))
            expectStrip(rep, inView(n), name)
            if name == "3-grid-midway" {     // the owner's comparison: the labels in Departure Mono 22, Bone (shipped: Hubot Sans)
                ScanColumn.monoLabels = true
                renderView(RootView().environment(state).preferredColorScheme(.dark), size: size, scale: scale,
                           to: out.appendingPathComponent("scan-3b-midway-mono-labels.png"))
                ScanColumn.monoLabels = false
            }
        }

        // The live path: the player as a scan plays it (turns, catching up, thumbnails made off the main thread), fed the
        // samples at the engine's measured pace, captured mid-scan and at the end. The strip must show every photo read.
        let state = AppState()
        state.autosave = false
        state.folder = URL(fileURLWithPath: "/Users/owner/Pictures/Summer 2026", isDirectory: true)
        state.total = samples.count
        let p = ScanPlayer(total: samples.count, folder: dir)
        state.player = p
        state.phase = .running
        let host = NSHostingView(rootView: RootView().environment(state).preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height).environment(\.displayScale, scale))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func spin(_ secs: Double, until ok: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(secs)
            while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        spin(0.2)
        p.start()
        Task { @MainActor in
            let R = ScanTiming.replay
            for (k, line) in samples.enumerated() {
                try? await Task.sleep(for: .milliseconds(k == 0 ? R.load + R.first : R.per[(k * 7) % R.per.count]))
                p.arrive([line])
            }
            try? await Task.sleep(for: .milliseconds(R.end + R.exit))
            p.finish(sampleReview.flaggingCloseCalls(scores), scores: scores)
        }
        spin(10) { p.settled.count >= 9 }
        let settledBefore = p.settled.count    // read at least 250 ms before the capture: their thumbnails have faded in
        spin(0.25)
        expectStrip(capture(host, size: size, scale: scale, to: out.appendingPathComponent("scan-8-live-midway.png")),
                    settledBefore, "8-live-midway", upTo: p.settled.count)
        spin(10) { p.ended }
        spin(0.8)
        expectStrip(capture(host, size: size, scale: scale, to: out.appendingPathComponent("scan-9-live-end.png")), samples.count, "9-live-end")
        p.stop()

        // 150 photos, live, a line every 60 ms (catching up: skips, rows scrolling in): the grid's last 5 rows at the end
        state.total = big.count
        let q = ScanPlayer(total: big.count, folder: dir)
        q.source = { dir.appendingPathComponent(sampleOf[$0] ?? $0) }
        state.player = q
        spin(0.2)
        q.start()
        Task { @MainActor in
            for line in big { try? await Task.sleep(for: .milliseconds(60)); q.arrive([line]) }
            q.finish(bigReview.flaggingCloseCalls(bigScores), scores: bigScores)
        }
        spin(30) { q.ended }
        spin(1.0)
        expectStrip(capture(host, size: size, scale: scale, to: out.appendingPathComponent("scan-10-live-150-end.png")), inView(150), "10-live-150-end")
        q.stop()
        window.contentView = nil
        print(bad == 0 ? "scan snapshots at \(Int(scale))x written to \(out.path)" : "snapshot-scan: \(bad) failed")
        if bad > 0 { exit(1) }
    }

    /// The grid's column width in a rendered window at `scale`.
    static func gridWidth(_ scale: CGFloat) -> CGFloat {
        (552 * StartScreen.placement(CGSize(width: size.width, height: size.height - TitleBar.height), D: scale).s).rounded()
    }

    /// The grid's cells in view in a rendered window (`Snapshot.size`, at `scale`) that show a photo: cells whose inside is
    /// mostly not Night (an unread cell is Night inside its Rule outline), or that have the weak underline (a dark photo
    /// dimmed to 0.45 is close to Night).
    static func gridCells(_ rep: NSBitmapImageRep, scale: CGFloat) -> Int {
        let content = CGSize(width: size.width, height: size.height - TitleBar.height)
        let at = StartScreen.placement(content, D: scale), s = at.s, wh = (454 * s).rounded()
        let m = ScanGrid.metrics(s, width: gridWidth(scale))
        func far(_ x: CGFloat, _ y: CGFloat, _ by: CGFloat) -> Bool {
            guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB) else { return false }
            return max(abs(c.redComponent * 255 - 10), abs(c.greenComponent * 255 - 10), abs(c.blueComponent * 255 - 12)) > by
        }
        var n = 0
        for r in 0..<ScanGrid.rows {
            let y0 = TitleBar.height + at.top + wh - m.mark - m.cell - CGFloat(r) * m.row
            for k in 0..<m.cols {
                let x0 = at.left + CGFloat(k) * m.pitch
                var lit = 0, all = 0
                for y in stride(from: y0 + 4, to: y0 + m.cell - 4, by: 1 / scale) {
                    for x in stride(from: x0 + 4, to: x0 + m.cell - 4, by: 1 / scale) { all += 1; if far(x, y, 6) { lit += 1 } }
                }
                let line = far(x0 + m.cell / 2, y0 + m.cell + m.mark - 1, 60)
                if (all > 0 && Double(lit) / Double(all) > 0.2) || line { n += 1 }
            }
        }
        return n
    }

    /// `StoryEngine --check-stream`: PhotoStream on a photos.jsonl written in chunks that split lines (one inside a character),
    /// with a line without a score and a SKIP line, and on stale files. Exits non-zero on a failure.
    nonisolated static func checkStream() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("check-stream-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("photos.jsonl")
        let a = #"{"file": "a.jpg", "type": "JPEG", "score": 0.5262, "emb": 0, "w": 1500, "h": 1000, "time": -1.000, "make": "", "model": ""}"# + "\n"
        let b = #"{"file": "b é.jpg", "type": "JPEG", "score": 0.1197, "emb": 1, "w": 1000, "h": 1500}"# + "\n"
        let c = #"{"file": "c.heic", "type": "HEIC", "w": 10, "h": 10, "time": -1.000, "make": "", "model": ""}"# + "\n"   // the model failed on it
        let d = #"{"file": ".DS_Store", "type": "SKIP"}"# + "\n"
        let all = Data((a + b + c + d).utf8), A = a.utf8.count, B = b.utf8.count
        let e = Array(all).firstIndex(of: 0xC3)!                    // é's first byte
        func write(_ data: Data, append: Bool) {
            if !append { try! data.write(to: url) ; return }
            let h = try! FileHandle(forWritingTo: url); try! h.seekToEnd(); try! h.write(contentsOf: data); try! h.close()
        }
        func names(_ ps: [PhotoInfo]) -> String { ps.map(\.file).joined(separator: ",") }
        func read(_ s: inout PhotoStream) -> [PhotoInfo] {
            do { return try s.poll() } catch { check(false, "poll stopped: \(error)"); return [] }
        }
        func stops(_ s: inout PhotoStream) -> Bool { do { _ = try s.poll(); return false } catch { return true } }

        // a file from an earlier run, last written an hour ago: not read, and not once the engine has truncated it either
        write(all, append: false)
        try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: url.path)
        var s = PhotoStream(url, since: Date())
        check(read(&s).isEmpty, "a file an hour old was read")
        // the engine rewrites it, a chunk at a time: the split lines come out whole, once, in order
        let cuts = [0, 10, A + 5, e + 1, A + B - 1, all.count]   // nothing, part of a, a and part of b, into é, all of b but its newline, the rest
        let want = ["", "", "a.jpg", "", "", "b é.jpg,c.heic,.DS_Store"]
        var got: [PhotoInfo] = []
        for k in 0..<cuts.count {
            write(all.subdata(in: (k == 0 ? 0 : cuts[k - 1])..<cuts[k]), append: k > 0)
            let batch = read(&s)
            check(names(batch) == want[k], "after \(cuts[k]) bytes: got [\(names(batch))], want [\(want[k])]")
            got += batch
        }
        check(read(&s).isEmpty, "a poll with nothing new returned lines")
        check(s.offset == UInt64(all.count), "offset \(s.offset), file \(all.count)")
        check(got.map(\.score) == [0.5262, 0.1197, nil, nil], "scores \(got.map(\.score))")
        check(got.last?.type == "SKIP" && got.first?.w == 1500, "fields \(got)")
        // a file written less than a second before the run (the slack the hour-old check allows): still not read until rewritten
        write(Data((a + b).utf8), append: false)
        var t = PhotoStream(url, since: Date())
        check(read(&t).isEmpty, "a file written just before the run was read")
        Thread.sleep(forTimeInterval: 0.01)
        write(Data(c.utf8), append: false)
        check(names(read(&t)) == "c.heic", "the rewritten file wasn't read")
        // the file changing under the reader (an orphaned engine on the same folder): the scan stops, nothing wrong is read.
        // Truncated, with a shorter line:
        var u = PhotoStream(url, since: Date())
        Thread.sleep(forTimeInterval: 0.01)
        write(Data((a + b).utf8), append: false)
        check(names(read(&u)) == "a.jpg,b é.jpg", "the truncation case's first read")
        let h = try! FileHandle(forWritingTo: url); try! h.truncate(atOffset: 0); try! h.write(contentsOf: Data(c.utf8)); try! h.close()
        check(stops(&u), "a truncated photos.jsonl wasn't noticed")
        // a new inode under the same growing file is not a replacement: exFAT/FAT32 (SD cards) give an empty file a made-up
        // inode that changes at its first write (audit, reproduced). Here the file is recreated with the same lines plus one:
        var v = PhotoStream(url, since: Date())
        Thread.sleep(forTimeInterval: 0.01)
        write(Data(a.utf8), append: false)
        check(names(read(&v)) == "a.jpg", "the new-inode case's first read")
        try! FileManager.default.removeItem(at: url)
        try! Data((a + b).utf8).write(to: url)
        check(names(read(&v)) == "b é.jpg", "a new inode on a growing photos.jsonl stopped the scan (exFAT, SD cards)")
        // ponytail: a file replaced by a longer one between two polls (100 ms) isn't caught; shorter is (the truncation case).
        // a second writer past the end (a hole of zero bytes, then its line):
        var w = PhotoStream(url, since: Date())
        Thread.sleep(forTimeInterval: 0.01)
        write(Data(a.utf8), append: false)
        check(names(read(&w)) == "a.jpg", "the second-writer case's first read")
        write(Data(repeating: 0, count: 40) + Data(b.utf8), append: true)
        check(stops(&w), "a second writer's hole wasn't noticed")
        print(bad == 0 ? "check-stream ok: \(got.count) lines from \(cuts.count) chunks" : "check-stream: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-prep`: a photo prepared (prefetched) before the scan screen set its real size and scale is made
    /// again for them before it shows: its ASCII and its photo match the screen's body in device pixels. Exits non-zero on a
    /// failure.
    @MainActor static func checkPrep() {
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repo.deleteLastPathComponent() }
        let dir = repo.appendingPathComponent("docs/design/assets/photos")
        func spin(_ secs: Double, until ok: () -> Bool) {
            let end = Date().addingTimeInterval(secs)
            while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        let p = ScanPlayer(total: samples.count, folder: dir)
        p.start()                                   // prefetches the engine's first files at the default size (layout 1, 2x)
        spin(0.5) { false }
        p.geometry = ScanGeometry(layout: 0.8, D: 1)    // then the screen sets the real one: a 1x display, a smaller window
        let first = ScanPlayer.engineOrder(dir)[0], line = samples.first { $0.file == first }!
        p.arrive([line])
        let w = Int(p.geometry.body.width * p.geometry.D)
        var bad = 0
        spin(5) { p.ascii != nil }
        if p.ascii?.width != w { bad += 1; print("FAIL the ASCII of \(first) is \(p.ascii?.width ?? -1) px wide, want \(w)") }
        spin(5) { p.pile.last?.image != nil }
        if p.pile.last?.image?.width != w { bad += 1; print("FAIL the photo of \(first) is \(p.pile.last?.image?.width ?? -1) px wide, want \(w)") }
        p.stop()
        print(bad == 0 ? "check-prep ok: \(first) shown at \(w) px, made again for the screen's size" : "check-prep: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-closecalls`: Review.closeCalls on fixed inputs. Exits non-zero on a failure.
    nonisolated static func checkCloseCalls() {
        var bad = 0
        func check(_ r: Review, _ scores: [String: Double], _ want: [String], _ what: String) {
            let got = r.closeCalls(scores)
            if got != want { bad += 1; print("FAIL \(what): got \(got), want \(want)") }
        }
        // cut 0.4, median 0.5: close calls score in [0.4, 0.44)
        let r = Review(median: 0.5, flagBelow: 0.4, flagged: ["w1", "w2"], groups: [])
        check(r, ["w1": 0.3, "a": 0.6, "b": 0.45, "c": 0.9], [], "none qualify")
        check(r, [:], [], "no photos")
        check(r, ["a": 0.41, "b": 0.5, "w1": 0.2], ["a"], "fewer than 3")
        check(r, ["a": 0.43, "b": 0.401, "c": 0.42, "d": 0.415, "e": 0.439], ["b", "d", "c"], "the 3 closest above the cut")
        check(r, ["a": 0.4, "b": 0.39999, "w1": 0.4], ["a"], "exactly at the cut (a flagged one there stays out)")
        check(r, ["w2": 0.41, "a": 0.42], ["a"], "a flagged photo above the cut stays out")
        check(r, ["b": 0.41, "a": 0.41, "c": 0.41, "d": 0.41], ["a", "b", "c"], "ties go by name")
        check(r, ["a": 0.4399, "b": 0.4401], ["a"], "the top of the band is out")
        // the sample folder's real review: 3 of its 4 candidates (0.4893, 0.4903, 0.5048; not 0.5144)
        let scores = Dictionary(uniqueKeysWithValues: Snapshot.samples.map { ($0.file, $0.score!) })
        check(Snapshot.sampleReview, scores, ["burst-sunset-b.jpg", "city-night-01.jpg", "burst-sunset-a.jpg"], "the samples")
        // AppState.load: close calls join the flagged list once; a photo left out earlier that the review no longer lists
        // (a rescan moved it out of the close calls) stays flagged and left out; one no longer in the folder is dropped
        MainActor.assumeIsolated {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("afterimg-check-\(UUID().uuidString)")
            let s = dir.appendingPathComponent(".story")
            try! FileManager.default.createDirectory(at: s, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let lines = [("w.jpg", 0.3), ("c1.jpg", 0.41), ("x.jpg", 0.47), ("k.jpg", 0.6)]
            try! (lines.map { "{\"file\": \"\($0.0)\", \"type\": \"jpg\", \"score\": \($0.1)}" }.joined(separator: "\n") + "\n")
                .write(to: s.appendingPathComponent("photos.jsonl"), atomically: true, encoding: .utf8)
            try! #"{"median": 0.5, "flag_below": 0.4, "flagged": ["w.jpg"], "groups": []}"#
                .write(to: s.appendingPathComponent("review.json"), atomically: true, encoding: .utf8)
            try! #"{"flagged": [], "groups": [], "removed": ["x.jpg", "gone.jpg"]}"#
                .write(to: s.appendingPathComponent("choices.json"), atomically: true, encoding: .utf8)
            let st = AppState()
            st.autosave = false
            st.folder = dir
            do { try st.load(enter: false) } catch { bad += 1; print("FAIL load: \(error)") }
            let f = st.review?.flagged ?? []
            if f != ["w.jpg", "c1.jpg", "x.jpg"] { bad += 1; print("FAIL flagged at load: \(f)") }
            if st.left != ["x.jpg"] { bad += 1; print("FAIL a left-out photo the review no longer lists lost its choice: \(st.left)") }
        }
        print(bad == 0 ? "check-closecalls ok" : "check-closecalls: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-choices`: in a temp folder of 2 sets of similar images, one with a flagged photo, the photo kept in
    /// each set and a flagged photo left out reach .story/choices.json by the autosave (no save called here), and read back the
    /// same; the Flagged step skips the flagged photo left out in its set, and its list holds while photos change on it.
    /// Prints the choices.json. Exits non-zero on a failure.
    @MainActor static func checkChoices() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        // new-format review.json fields, and their fallbacks
        let r1 = try! JSONDecoder().decode(Review.self, from: Data(#"{"median":0.5,"flag_below":0.45,"flag_ratio":0.85,"scorer":"x/1","flagged":[],"groups":[]}"#.utf8))
        check(r1.flagRatio == 0.85 && r1.scorer == "x/1", "review.json flag_ratio and scorer decode")
        let r0 = try! JSONDecoder().decode(Review.self, from: Data(#"{"median":0.5,"flag_below":0.45,"flagged":[],"groups":[]}"#.utf8))
        check(r0.flagRatio == 0.9 && r0.scorer == "clipiqa+-rn50/768", "old review.json falls back to 0.9 and the default scorer")
        // photos.jsonl emb
        let pInfo = try! JSONDecoder().decode(PhotoInfo.self, from: Data(#"{"file":"a.jpg","type":"JPEG","score":0.5,"emb":7}"#.utf8))
        check(pInfo.emb == 7, "PhotoInfo.emb decodes")
        // choices.json round-trip with the new optional maps, and an old file without them
        let c0 = Choices(flagged: [], groups: [], removed: ["a.jpg"], removedOn: ["a.jpg": "similar"], how: ["a.jpg": "keep_top"])
        let rt = try! JSONDecoder().decode(Choices.self, from: try! JSONEncoder().encode(c0))
        check(rt.removedOn == ["a.jpg": "similar"] && rt.how == ["a.jpg": "keep_top"], "choices.json keeps removedOn and how")
        let oldC = try! JSONDecoder().decode(Choices.self, from: Data(#"{"flagged":[],"groups":[],"removed":[]}"#.utf8))
        check(oldC.removedOn == nil && oldC.how == nil, "old choices.json decodes without the new maps")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("afterimg-choices-\(UUID().uuidString)")
        let s = dir.appendingPathComponent(".story")
        try! FileManager.default.createDirectory(at: s, withIntermediateDirectories: true)
        // set 1's top score is in the middle of its list, so "the first one" can't pass for "the top one"; no score is a close call
        let lines = [("blur.jpg", 0.2), ("s1-b.jpg", 0.62), ("s1-top.jpg", 0.81), ("s1-weak.jpg", 0.31), ("s2-a.jpg", 0.7),
                     ("s2-b.jpg", 0.66), ("solo.jpg", 0.75)]
        try! (lines.map { "{\"file\": \"\($0.0)\", \"type\": \"JPEG\", \"score\": \($0.1)}" }.joined(separator: "\n") + "\n")
            .write(to: s.appendingPathComponent("photos.jsonl"), atomically: true, encoding: .utf8)
        let sets = [["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], ["s2-a.jpg", "s2-b.jpg"]]
        try! #"{"median": 0.62, "flag_below": 0.4, "flagged": ["blur.jpg", "s1-weak.jpg"], "groups": [["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], ["s2-a.jpg", "s2-b.jpg"]]}"#
            .write(to: s.appendingPathComponent("review.json"), atomically: true, encoding: .utf8)

        let st = AppState()
        st.autosave = true      // the window's default: every choice is saved as it is made
        st.folder = dir
        do { try st.load() } catch { check(false, "load: \(error)") }
        check(AppState.Step.allCases.map(\.title) == ["Similar images", "Flagged photos", "Summary"],
              "step order \(AppState.Step.allCases.map(\.title))")
        check(st.step == .groups, "load lands on \(st.step), want Similar images")
        check(st.review?.groups == sets, "sets at load: \(st.review?.groups ?? [])")
        check(!st.isDecided(sets[0]) && !st.isDecided(sets[1]), "a fresh load has decided sets: \(st.decided)")
        st.keepOnlyTop(sets[0])                     // Similar images: Keep top score on set 1
        st.keepAll(sets[1])                         // Keep all on set 2: no photo changes, the set is decided
        check(st.isDecided(sets[0]) && st.isDecided(sets[1]), "Keep top score / Keep all left sets undecided: \(st.decided)")
        let saved = (try? Data(contentsOf: StoryFiles.choices(dir))).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
        check(saved?.groups.map(\.decided) == [true, true], "Keep all on set 2 wasn't saved: decided \(saved?.groups.map(\.decided) ?? [])")
        st.step = .flagged                          // Next: flagged photos
        check(st.flaggedShown == ["blur.jpg"], "the Flagged step shows \(st.flaggedShown), want [blur.jpg] (s1-weak.jpg was left out in its set)")
        st.toggle("blur.jpg")                       // Leave out, on the Flagged step
        st.toggle("s1-weak.jpg")                    // put back from elsewhere (an Undo of set 1's choice): no card appears
        check(st.flaggedShown == ["blur.jpg"], "the Flagged step's list changed while it was open: \(st.flaggedShown)")
        st.toggle("s1-weak.jpg")
        check(st.saveError == nil, "save: \(st.saveError ?? "")")

        let text = (try? String(contentsOf: StoryFiles.choices(dir), encoding: .utf8)) ?? ""
        if let c = try? JSONDecoder().decode(Choices.self, from: Data(text.utf8)) {
            check(c.groups.map(\.files) == sets, "groups[].files \(c.groups.map(\.files))")
            let kept = c.groups.map { g in g.files.filter { !g.removed.contains($0) } }
            check(kept == [["s1-top.jpg"], ["s2-a.jpg", "s2-b.jpg"]], "kept per set \(kept), want set 1's top score only and all of set 2")
            check(c.groups.map(\.removed) == [["s1-b.jpg", "s1-weak.jpg"], []], "groups[].removed \(c.groups.map(\.removed))")
            check(c.groups.map(\.decided) == [true, true], "groups[].decided \(c.groups.map(\.decided))")
            check(c.flagged == [.init(file: "blur.jpg", removed: true), .init(file: "s1-weak.jpg", removed: true)], "flagged \(c.flagged)")
            check(c.removed == ["blur.jpg", "s1-b.jpg", "s1-weak.jpg"], "removed \(c.removed)")
        } else { check(false, "no readable choices.json at \(StoryFiles.choices(dir).path)") }

        // the folder opened again: the same choices come back, and the Flagged step still skips only the set's photo
        let again = AppState()
        again.folder = dir
        do { try again.load() } catch { check(false, "reload: \(error)") }
        check(again.left == st.left, "reopened with \(again.left.sorted()), want \(st.left.sorted())")
        check(again.isDecided(sets[0]) && again.isDecided(sets[1]), "reopened, the decided sets are \(again.decided)")
        again.step = .flagged
        check(again.flaggedShown == ["blur.jpg"], "reopened, the Flagged step shows \(again.flaggedShown), want [blur.jpg]")
        // a set's photo left out on the Flagged page stays there after Summary and Back, and a click on its own tab (audit)
        again.step = .groups
        again.keepAll(sets[0])                      // set 1 kept whole: s1-weak is reviewed on the Flagged page
        again.step = .flagged
        check(Set(again.flaggedShown) == ["blur.jpg", "s1-weak.jpg"], "after Keep all, the Flagged step shows \(again.flaggedShown)")
        again.toggle("s1-weak.jpg")                 // Leave out, on the Flagged page
        again.step = .summary
        again.step = .flagged                       // Back
        again.step = .flagged                       // its tab, clicked while open
        check(Set(again.flaggedShown) == ["blur.jpg", "s1-weak.jpg"],
              "a photo left out on the Flagged page vanished after Summary and Back: \(again.flaggedShown)")
        // the chosen button clicked again (the owner, 2026-12-16): the set undecided, its photos back, saved, one Undo step
        let um = UndoManager()
        um.groupsByEvent = false
        again.undo = um
        um.beginUndoGrouping(); again.keepOnlyTop(sets[1]); um.endUndoGrouping()   // set 2: Keep top score, s2-b left out
        again.folded.insert(sets[1])                                             // and folded, as its pile
        um.beginUndoGrouping(); again.undecide(sets[1]); um.endUndoGrouping()      // Keep top score, clicked again
        let back = (try? Data(contentsOf: StoryFiles.choices(dir))).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
        check(!again.isDecided(sets[1]) && !again.left.contains("s2-b.jpg") && !again.folded.contains(sets[1]),
              "Keep top score again: decided \(again.isDecided(sets[1])), left \(again.left.sorted()), folded \(again.folded.contains(sets[1]))")
        check(back?.groups[1].decided == false && back?.groups[1].removed == [], "Keep top score again saved \(String(describing: back?.groups[1]))")
        um.undo()
        check(again.isDecided(sets[1]) && again.left.contains("s2-b.jpg"), "⌘Z after Keep top score again: decided \(again.isDecided(sets[1])), left \(again.left.sorted())")
        um.beginUndoGrouping(); again.keepAll(sets[1]); um.endUndoGrouping()       // Keep all, then Keep all again
        um.beginUndoGrouping(); again.undecide(sets[1]); um.endUndoGrouping()
        let back2 = (try? Data(contentsOf: StoryFiles.choices(dir))).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
        check(!again.isDecided(sets[1]) && again.left.isDisjoint(with: sets[1]) && back2?.groups[1].decided == false,
              "Keep all again: decided \(again.isDecided(sets[1])), left \(again.left.sorted()), saved \(String(describing: back2?.groups[1]))")
        um.undo()
        check(again.isDecided(sets[1]) && again.left.isDisjoint(with: sets[1]), "⌘Z after Keep all again: decided \(again.isDecided(sets[1]))")
        again.undo = nil
        again.continueToReview()                    // the scan's Continue (and so a Rescan's) lands on step 1
        check(again.step == .groups, "Continue lands on \(again.step), want Similar images")
        // a choices.json from before sets could be decided (no "decided"): it loads, its photos still left out; the set with
        // a photo left out counts as decided (a removal was a choice), the untouched one doesn't
        try! #"{"flagged": [{"file": "blur.jpg", "removed": true}], "groups": [{"files": ["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], "removed": ["s1-b.jpg"]}, {"files": ["s2-a.jpg", "s2-b.jpg"], "removed": []}], "removed": ["blur.jpg", "s1-b.jpg"]}"#
            .write(to: StoryFiles.choices(dir), atomically: true, encoding: .utf8)
        let old = AppState()
        old.folder = dir
        do { try old.load() } catch { check(false, "old-format load: \(error)") }
        check(old.left == ["blur.jpg", "s1-b.jpg"], "old-format choices.json: left out \(old.left.sorted())")
        check(old.isDecided(sets[0]) && !old.isDecided(sets[1]), "old-format choices.json: decided \(old.decided), want set 1 only")
        check(!FileManager.default.fileExists(atPath: StoryFiles.dir(dir).appendingPathComponent("choices.unreadable.json").path),
              "old-format choices.json was set aside as unreadable")
        try? FileManager.default.removeItem(at: dir)

        print(text)
        print(bad == 0 ? "check-choices ok" : "check-choices: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-rows`: the even rows (PhotoRows.rows) on mixed shapes at several widths: every photo once, in
    /// order; every row but the last fills the width within 1 pt; the last isn't stretched (it keeps the target height and
    /// fits). Then the Similar images page in an offscreen window: a set folding above the view leaves what's on screen
    /// where it was, and one folding in view doesn't scroll the page. Exits non-zero on a failure.
    @MainActor static func checkRows() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let aspects: [CGFloat] = [1.5, 0.75, 1.333, 0.5625, 2.4, 1, 1.5, 0.667, 3.5, 1.778, 0.8, 1.5, 1.5]
        for width: CGFloat in [1184, 936, 500, 200] {
            for n in [1, 2, 5, aspects.count] {
                let a = Array(aspects.prefix(n)), rows = PhotoRows.rows(a, width: width, height: 230, gap: 20)
                check(rows.flatMap { Array($0.range) } == Array(a.indices), "\(n) photos at \(width): rows \(rows.map(\.range))")
                for (k, r) in rows.enumerated() {
                    let w = a[r.range].reduce(0) { $0 + $1 * r.height } + 20 * CGFloat(r.range.count - 1)
                    let last = k == rows.count - 1
                    if !last || abs(w - width) <= 1 { check(abs(w - width) <= 1, "\(n) photos at \(width): row \(k) is \(w) wide") }
                    else { check(r.height == 230 && w < width, "\(n) photos at \(width): last row \(w) wide at height \(r.height), want 230 and narrower") }
                }
            }
        }

        // the page: 4 sets of 3 photos, set 1 decided and open; Points are from the top of the document
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("afterimg-rows-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.4, green: 0.5, blue: 0.3, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        let sets = (1...4).map { g in (1...3).map { "g\(g)-\($0).png" } }
        for f in sets.joined() { try! png.write(to: dir.appendingPathComponent(f)) }
        let ui = AppState()
        ui.autosave = false
        ui.folder = dir
        ui.photos = Dictionary(uniqueKeysWithValues: sets.joined().enumerated().map {
            ($1, PhotoInfo(file: $1, type: "PNG", score: 0.5 + Double($0) / 100, w: 1500, h: 1000)) })
        ui.review = Review(median: 0.5, flagBelow: 0.1, flagged: [], groups: sets)
        ui.phase = .review
        ui.step = .groups
        ui.keepAll(sets[0])
        ui.keepAll(sets[1])
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -8000, y: -8000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: RootView().environment(ui).preferredColorScheme(.dark))
        window.orderFrontRegardless()
        func settle(_ t: Double = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
        settle(0.8)
        if let sv = find(window.contentView!), let doc = sv.documentView {
            /// how far the view is from the document's top, and the document's height
            func at() -> (top: CGFloat, height: CGFloat) {
                let b = sv.contentView.bounds, h = doc.frame.height
                return (doc.isFlipped ? b.minY : h - b.maxY, h)
            }
            func scroll(_ top: CGFloat) {
                let h = doc.frame.height, b = sv.contentView.bounds
                sv.contentView.scroll(to: NSPoint(x: b.minX, y: doc.isFlipped ? top : h - top - b.height))
                sv.reflectScrolledClipView(sv.contentView)
                settle()
            }
            scroll(260)                               // set 1's header is above the view, its photos partly in it
            let before = at()
            ui.folded.insert(sets[0]); settle(0.8)    // its fold comes due (or an Undo) while it's up there
            let after = at(), shrank = before.height - after.height
            check(shrank > 100, "set 1 didn't fold: the page went from \(before.height) to \(after.height) tall")
            check(abs((before.top - after.top) - shrank) <= 1,
                  "a set folding above the view moved the page: the view went from \(before.top) to \(after.top) down, the page shrank \(shrank)")
            scroll(20)                                // set 2 in view
            let before2 = at()
            ui.folded.insert(sets[1]); settle(0.8)
            let after2 = at()
            check(before2.height - after2.height > 100 && abs(after2.top - before2.top) <= 1,
                  "a set folding in view: the page \(before2.height) to \(after2.height) tall, the view \(before2.top) to \(after2.top) down")
        } else { check(false, "no NSScrollView on the Similar images page") }
        window.orderOut(nil)
        try? FileManager.default.removeItem(at: dir)

        print(bad == 0 ? "check-rows ok" : "check-rows: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-loupe`: what a render can't show. The loupe's left and right go through the page it was opened
    /// from in the page's order (Similar images only the open photo's set, top score first; Flagged its shown list; Summary
    /// its list, fixed for the visit), stop at both ends, and every new photo opens at fit. Exits non-zero on a failure.
    @MainActor static func checkLoupe() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let st = AppState()
        st.autosave = false
        let scores = [("blur.jpg", 0.2), ("dark.jpg", 0.3), ("s1-b.jpg", 0.62), ("s1-top.jpg", 0.81), ("s1-weak.jpg", 0.31),
                      ("s2-a.jpg", 0.66), ("s2-b.jpg", 0.7)]
        st.photos = Dictionary(uniqueKeysWithValues: scores.map { ($0.0, PhotoInfo(file: $0.0, type: "JPEG", score: $0.1, w: 4000, h: 3000)) })
        let sets = [["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], ["s2-a.jpg", "s2-b.jpg"]]
        st.review = Review(median: 0.62, flagBelow: 0.4, flagged: ["blur.jpg", "dark.jpg", "s1-weak.jpg"], groups: sets)
        st.phase = .review

        /// From `start`, `by` pressed again and again (more times than there are photos): the photos seen, in turn.
        func walk(_ start: String, _ by: Int) -> [String] {
            st.loupe = start
            var seen = [start]
            for _ in 0..<(st.loupeOrder.count + 2) { st.loupeGo(by); if seen.last != st.loupe { seen.append(st.loupe!) } }
            return seen
        }
        func pages(_ step: String, _ want: [String]) {
            st.loupe = want[0]   // on Similar images the order is the open photo's set
            check(st.loupeOrder == want, "\(step): order \(st.loupeOrder), want \(want)")
            check(walk(want[0], 1) == want, "\(step): right from the first goes \(walk(want[0], 1)), want \(want) and a stop")
            check(walk(want.last!, -1) == want.reversed(), "\(step): left from the last goes \(walk(want.last!, -1))")
            st.loupe = want[0]; st.loupeGo(-1)
            check(st.loupe == want[0], "\(step): left at the first photo went to \(st.loupe ?? "nil"), want a stop")
            st.loupe = want.last; st.loupeGo(1)
            check(st.loupe == want.last, "\(step): right at the last photo went to \(st.loupe ?? "nil"), want a stop")
        }

        st.step = .groups   // set 2's top score is listed second, so "listed order" can't pass for "top score first"
        // each set on its own: right stops at set 1's last photo, left at set 2's first (the owner, 2026-12-16)
        pages("Similar images, set 1", ["s1-top.jpg", "s1-b.jpg", "s1-weak.jpg"])
        pages("Similar images, set 2", ["s2-b.jpg", "s2-a.jpg"])
        // zoom: back to fit on a new photo, by key or arrow; kept when an end stops the move (the photo didn't change)
        st.loupe = "s1-b.jpg"; st.loupeScale = 3; st.loupePan = CGSize(width: 40, height: -20)
        st.loupeGo(1)
        check(st.loupe == "s1-weak.jpg" && st.loupeScale == 1 && st.loupePan == .zero,
              "next photo opened at zoom \(st.loupeScale), pan \(st.loupePan), want fit")
        st.loupe = "s2-a.jpg"; st.loupeScale = 3
        st.loupeGo(1)
        check(st.loupeScale == 3, "a stop at the end reset the zoom to \(st.loupeScale)")
        st.loupeScale = 2; st.loupe = "s1-top.jpg"
        check(st.loupeScale == 1, "a photo opened from the page kept zoom \(st.loupeScale)")

        st.keepOnlyTop(sets[0])   // s1-weak, flagged, is left out in its set: not on the Flagged page
        st.step = .flagged
        pages("Flagged", ["blur.jpg", "dark.jpg"])
        st.toggle("blur.jpg")
        st.step = .summary
        pages("Summary", ["blur.jpg", "s1-b.jpg", "s1-weak.jpg"])
        st.toggle("s1-b.jpg")     // put back on the Summary page: it stays on the page, and in the loupe's order
        check(st.loupeOrder == ["blur.jpg", "s1-b.jpg", "s1-weak.jpg"], "Summary's order changed on Put back: \(st.loupeOrder)")
        st.loupe = "s2-a.jpg"     // not on this page (can't happen from a click): no arrows
        check(st.loupeNeighbour(-1) == nil && st.loupeNeighbour(1) == nil, "a photo off the page has neighbours")

        // the loupe itself, in an offscreen window that never activates the app, driven by synthetic keys and clicks: what
        // a click on the dimmed page, on the panel or its controls, and the keys do (the backdrop first took no click: a tap
        // gesture there never fired, a Button does). Points are from the top left of a 1240 x 820 window: the panel sits
        // TitleBar.height + 12 from the top and 28 from the other edges (Loupe).
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("afterimg-loupe-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.6, green: 0.4, blue: 0.3, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        for f in ["a.png", "b.png", "c.png"] { try! png.write(to: dir.appendingPathComponent(f)) }
        let ui = AppState()
        ui.autosave = false
        ui.folder = dir
        ui.review = Review(median: 0.5, flagBelow: 0.4, flagged: ["a.png", "b.png", "c.png"], groups: [])
        ui.phase = .review
        ui.step = .flagged
        ui.loupe = "b.png"
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -8000, y: -8000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: RootView().environment(ui).preferredColorScheme(.dark))
        window.orderFrontRegardless()
        func settle(_ t: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        // through the app (its local monitors see it, as a real key's would); `page`: straight to the window, for what the
        // page under the loupe would do with it
        func key(_ code: UInt16, _ c: String, page: Bool = false) {
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                let send: (NSEvent) -> Void = page ? { window.sendEvent($0) } : { NSApp.sendEvent($0) }
                send(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, characters: c,
                                                  charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
            }
            settle()
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: size.height - y), modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)!)
                settle(0.05)
            }
            settle()
        }
        let open = { (f: String) in ui.loupe = f; settle() }
        settle(0.8)
        key(124, "\u{F703}"); check(ui.loupe == "c.png", "→ went to \(ui.loupe ?? "nil"), want c.png")
        key(124, "\u{F703}"); check(ui.loupe == "c.png", "→ at the last photo went to \(ui.loupe ?? "nil")")
        key(123, "\u{F702}"); check(ui.loupe == "b.png", "← went to \(ui.loupe ?? "nil"), want b.png")
        key(36, "\r", page: true); check(ui.step == .flagged && ui.loupe == "b.png", "Return under the loupe: step \(ui.step), loupe \(ui.loupe ?? "nil")")
        click(size.width / 2 + 25, size.height - 28 - 26)      // + in the zoom bar (−, the percentage, +, Fit, centred)
        check(ui.loupeScale > 1, "+ left the zoom at \(ui.loupeScale)")
        click(size.width - 28 - 32, 428)                        // the right arrow, mid-height beside the photo
        check(ui.loupe == "c.png" && ui.loupeScale == 1, "the right arrow: \(ui.loupe ?? "nil") at zoom \(ui.loupeScale), want c.png at fit")
        click(size.width / 2, 428); check(ui.loupe == "c.png", "a click on the photo closed the loupe")
        click(300, 84); check(ui.loupe == "c.png", "a click on the header closed the loupe")
        key(123, "\u{F702}"); check(ui.loupe == "b.png", "← after clicks in the panel went to \(ui.loupe ?? "nil"), want b.png")
        click(14, 428); check(ui.loupe == nil, "a click on the dimmed page left the loupe open")
        open("b.png"); click(size.width - 28 - 18 - 56, 84); check(ui.loupe == nil, "Done left the loupe open")
        open("b.png"); key(124, "\u{F703}"); check(ui.loupe == "c.png", "→ after a reopen went to \(ui.loupe ?? "nil"), want c.png")
        key(53, "\u{1B}"); check(ui.loupe == nil, "Esc after a reopen left the loupe open")
        for _ in 0..<5 {   // reopened again and again: the keys still reach it every time (they went nowhere: audit)
            open("a.png"); key(124, "\u{F703}"); check(ui.loupe == "b.png", "→ after reopens went to \(ui.loupe ?? "nil")")
            key(53, "\u{1B}"); check(ui.loupe == nil, "Esc after reopens left the loupe open")
        }
        open("b.png"); key(124, "\u{F703}", page: false)
        ui.loupe = nil; settle(); key(124, "\u{F703}"); check(ui.loupe == nil, "→ with the loupe closed opened it: \(ui.loupe ?? "nil")")
        window.orderOut(nil)
        try? FileManager.default.removeItem(at: dir)

        print(bad == 0 ? "check-loupe ok" : "check-loupe: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }
}

// MARK: the decisions store
extension Snapshot {
    nonisolated fileprivate static func storeRow(id: String, decision: String = "kept") -> DecisionRow {
        DecisionRow(photoID: id, step: "similar", decision: decision, how: "keep_top", folder: "/f", file: "\(id).jpg", scanID: "/f@1",
                    scorer: "sc", ratioUsed: 0.9, score: 0.5, median: 0.5, x: 1, setIndex: 0, setSize: 2, setTop: true, ts: 1)
    }

    /// `StoryEngine --store-crash-child <path>` (checks only, run by checkStore): 500 rows into one transaction, then SIGKILL
    /// before its COMMIT.
    nonisolated static func storeCrashChild(_ url: URL) -> Never {
        let s = try! DecisionStore(url: url)
        s.beforeCommit = { print("store-crash-child: 500 rows in, killed before COMMIT"); fflush(stdout); kill(getpid(), SIGKILL) }
        try! s.write(decisions: (0..<500).map { storeRow(id: "c\($0)") }, embeddings: [])
        print("store-crash-child: not killed")
        exit(1)
    }

    /// `StoryEngine --check-store`: DecisionStore in temp folders: its schema and pragmas, replace and ignore, a failing batch
    /// rolled back whole, a corrupt file renamed aside, the busy timeout, and a writer killed mid-transaction. Exits non-zero
    /// on a failure.
    nonisolated static func checkStore() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("check-store-\(UUID().uuidString)")
        func store(_ name: String) -> URL {
            let d = root.appendingPathComponent(name)
            try! fm.createDirectory(at: d, withIntermediateDirectories: true)
            return d.appendingPathComponent("decisions.sqlite")
        }
        func dirListing(_ u: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: u.deletingLastPathComponent().path)) ?? [] }
        func row(id: String, decision: String = "kept") -> DecisionRow { storeRow(id: id, decision: decision) }
        // embeddings are 1,024 float32s (4,096 bytes)
        let vecA = Data((0..<4096).map { UInt8($0 % 251) }), vecB = Data(repeating: 0x02, count: 4096), vecC = Data(repeating: 0xC3, count: 4096)
        do {
            // schema and pragmas
            let s = try DecisionStore(url: store("main"))
            check(s.corruptNotice == nil, "a new store has a corrupt notice")
            check(s.scalar("PRAGMA journal_mode") == "wal", "WAL")
            check(s.scalar("PRAGMA synchronous") == "2", "synchronous FULL")
            check(s.scalar("PRAGMA user_version") == "1", "user_version 1")
            check(s.scalar("SELECT count(*) FROM sqlite_master WHERE name='decisions_scorer_step'") == "1", "index exists")
            // a reason that ends in a period (SQLite's often do) doesn't get a second one
            let copy = StoreError.open("table decisions already exists.").localizedDescription
            check(copy == "Couldn't save your decisions: table decisions already exists. It retries at the next step.", "error copy: \(copy)")
            // the same (photo_id, step) again replaces; the same embedding again is ignored
            try s.write(decisions: [row(id: "p1", decision: "kept")], embeddings: [("p1", "sc", vecA)])
            try s.write(decisions: [row(id: "p1", decision: "dropped")], embeddings: [("p1", "sc", vecB)])
            check(s.scalar("SELECT decision FROM decisions WHERE photo_id='p1'") == "dropped", "row replaced")
            check(s.scalar("SELECT count(*) FROM decisions") == "1", "one row per photo and step")
            check(s.scalar("SELECT hex(vec) FROM embeddings WHERE photo_id='p1'") == vecA.hexUpper, "embedding insert-or-ignore keeps the first")
            let cols = "SELECT step, file, ratio_used, x, set_index, set_size, set_top, ts FROM decisions"
            check(s.rows(cols) == [["similar", "p1.jpg", "0.9", "1.0", "0", "2", "1", "1"]], "columns round-trip: \(s.rows(cols))")
            // a failing batch commits nothing (the checks-only failAfterRows throws inside the transaction after 1 row)
            s.failAfterRows = 1
            check((try? s.write(decisions: [row(id: "p2"), row(id: "p3")], embeddings: [])) == nil, "bad batch throws")
            s.failAfterRows = nil
            check(s.scalar("SELECT count(*) FROM decisions WHERE photo_id='p2'") == "0", "bad batch rolled back whole")
            try s.write(decisions: [row(id: "p4")], embeddings: [])
            check(s.scalar("SELECT count(*) FROM decisions") == "2", "the store writes again after a rolled-back batch")
            // an embedding that isn't 4,096 bytes fails its whole batch, so it can't block the real one (insert-or-ignore)
            check((try? s.write(decisions: [row(id: "p5")], embeddings: [("p5", "sc", Data(count: 4095))])) == nil, "a 4,095-byte embedding throws")
            check((try? s.write(decisions: [row(id: "p5")], embeddings: [("p5", "sc", Data())])) == nil, "an empty embedding throws")
            check(s.scalar("SELECT count(*) FROM decisions") == "2" && s.scalar("SELECT count(*) FROM embeddings WHERE photo_id='p5'") == "0",
                  "a batch with a wrong-size embedding committed: \(s.rows("SELECT photo_id, length(vec) FROM embeddings"))")
            try s.write(decisions: [row(id: "p5")], embeddings: [("p5", "sc", vecC)])
            check(s.scalar("SELECT hex(vec) FROM embeddings WHERE photo_id='p5'") == vecC.hexUpper, "the real embedding after a rejected one")
            // reviews: INSERT OR IGNORE keeps the first
            try s.startReview(ReviewRow(scanID: "/f@1", folder: "/f", scorer: "sc", ratioUsed: 0.9, startedTS: 10))
            try s.startReview(ReviewRow(scanID: "/f@1", folder: "/g", scorer: "sc", ratioUsed: 0.9, startedTS: 20))
            check(s.rows("SELECT folder, started_ts, finished_ts, fitted FROM reviews") == [["/f", "10", "NULL", "0"]], "review insert-or-ignore: \(s.rows("SELECT * FROM reviews"))")
        } catch { check(false, "main store: \(error)") }
        do {
            // corrupt file: renamed aside, fresh store, notice set
            let url2 = store("corrupt")
            try! Data("not a database".utf8).write(to: url2)
            try! Data("junk wal".utf8).write(to: URL(fileURLWithPath: url2.path + "-wal"))
            let s2 = try DecisionStore(url: url2)
            check(s2.corruptNotice != nil, "corrupt notice")
            check(dirListing(url2).contains { $0.hasPrefix("decisions.corrupt-") }, "corrupt file kept beside")
            let aside = dirListing(url2).filter { $0.hasPrefix("decisions.corrupt-") }.sorted()
            check(aside.first?.hasSuffix(".sqlite") == true && aside.contains(aside[0] + "-wal"), "renamed aside with its -wal: \(aside)")
            check(aside.first.flatMap { try? String(contentsOf: url2.deletingLastPathComponent().appendingPathComponent($0), encoding: .utf8) } == "not a database", "the corrupt file's bytes are kept")
            check(s2.scalar("PRAGMA user_version") == "1" && s2.scalar("PRAGMA quick_check") == "ok", "the fresh store after a corrupt one")
            let again = try DecisionStore(url: url2)
            check(again.corruptNotice == nil, "a healthy store reopened got a corrupt notice")
        } catch { check(false, "corrupt store: \(error)") }
        do {
            // a full save replaces its scan's rows of that step in the same transaction; a refused or failed batch deletes
            // nothing; other steps, other scans and embeddings stay
            let s = try DecisionStore(url: store("replace"))
            var flagged = row(id: "f1"), otherScan = row(id: "o1")
            flagged.step = "flagged"; otherScan.scanID = "/f@2"
            try s.write(decisions: [row(id: "r1"), row(id: "r2"), flagged, otherScan], embeddings: [("r1", "sc", vecA)])
            func ids() -> String? { s.scalar("SELECT group_concat(photo_id) FROM (SELECT photo_id FROM decisions ORDER BY photo_id)") }
            let replacing = (step: "similar", scanID: "/f@1", keepFiles: [String]())
            check((try? s.write(decisions: [row(id: "r3")], embeddings: [("r3", "sc", Data(count: 4095))], replacing: replacing)) == nil
                  && ids() == "f1,o1,r1,r2", "a refused batch (bad embedding size) deletes nothing: \(ids() ?? "nil")")
            s.failAfterRows = 1
            check((try? s.write(decisions: [row(id: "r3"), row(id: "r4")], embeddings: [], replacing: replacing)) == nil
                  && ids() == "f1,o1,r1,r2", "a failed batch deletes nothing: \(ids() ?? "nil")")
            s.failAfterRows = nil
            try s.write(decisions: [row(id: "r3")], embeddings: [], replacing: replacing)
            check(ids() == "f1,o1,r3" && s.scalar("SELECT count(*) FROM embeddings") == "1",
                  "a full save replaces its scan's rows of that step only, embeddings kept: \(ids() ?? "nil")")
        } catch { check(false, "replace: \(error)") }
        do {
            // busy: a second connection holding a write lock for 200 ms, with a 1,000 ms timeout, succeeds; held past 300 ms
            // with a 100 ms timeout throws .busy
            let url4 = store("busy")
            nonisolated(unsafe) let holder = try DecisionStore(url: url4)   // its COMMIT comes from another thread
            let patient = try DecisionStore(url: url4, busyMillis: 1000), hasty = try DecisionStore(url: url4, busyMillis: 100)
            check(hasty.scalar("PRAGMA busy_timeout") == "100", "busyMillis sets the timeout: \(hasty.scalar("PRAGMA busy_timeout") ?? "nil")")
            _ = holder.scalar("BEGIN IMMEDIATE")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { _ = holder.scalar("COMMIT") }
            let t0 = Date()
            do { try patient.write(decisions: [row(id: "b1")], embeddings: []) } catch { check(false, "a 200 ms lock with a 1,000 ms timeout: \(error)") }
            check(Date().timeIntervalSince(t0) > 0.15, "the write didn't wait for the lock (\(Date().timeIntervalSince(t0)) s)")
            _ = holder.scalar("BEGIN IMMEDIATE")
            let t1 = Date()
            var got: StoreError?
            do { try hasty.write(decisions: [row(id: "b2")], embeddings: []) } catch { got = error }
            if case .busy? = got {} else { check(false, "a held lock with a 100 ms timeout: \(String(describing: got)), want .busy") }
            // loose: SQLite counts requested sleep, which timer coalescing stretches in a background process (~0.7 s seen)
            check(Date().timeIntervalSince(t1) < 2, "gave up after \(Date().timeIntervalSince(t1)) s")
            Thread.sleep(forTimeInterval: 0.3 - Date().timeIntervalSince(t1))
            _ = holder.scalar("COMMIT")
            check(holder.scalar("SELECT group_concat(photo_id) FROM decisions") == "b1", "busy rows: \(holder.scalar("SELECT group_concat(photo_id) FROM decisions") ?? "nil")")
        } catch { check(false, "busy store: \(error)") }
        do {
            // kill mid-transaction: the child writes 500 rows inside BEGIN IMMEDIATE and SIGKILLs itself before COMMIT
            let url3 = store("killed")
            let child = Process(), out = Pipe()
            child.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
            child.arguments = ["--store-crash-child", url3.path]
            child.standardOutput = out
            try child.run()
            child.waitUntilExit()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            check(child.terminationReason == .uncaughtSignal, "child was killed")
            check(child.terminationStatus == SIGKILL && said.contains("500 rows in"), "the child: signal \(child.terminationStatus), said \(said)")
            let s3 = try DecisionStore(url: url3)
            check(s3.corruptNotice == nil && !dirListing(url3).contains { $0.contains("corrupt") }, "the killed store was set aside as corrupt")
            check(s3.scalar("PRAGMA quick_check") == "ok" && s3.scalar("SELECT count(*) FROM decisions") == "0", "kill mid-transaction: store consistent, nothing half-written")
        } catch { check(false, "kill mid-transaction: \(error)") }
        try? fm.removeItem(at: root)
        print(bad == 0 ? "check-store ok" : "check-store: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }
}

// MARK: the decisions recorder
extension Snapshot {
    /// Quit and window close save the Similar-images clicks and wait for the store (Lifecycle.install, as App uses it).
    @MainActor static func checkQuit() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("check-quit-\(UUID().uuidString)")
        func makeFolder(_ name: String, _ files: [String], sets: [[String]], size: Int = 20) -> URL {
            let dir = root.appendingPathComponent(name), s = StoryFiles.dir(dir)
            try! fm.createDirectory(at: s, withIntermediateDirectories: true)
            try! files.enumerated().map { "{\"file\": \"\($1)\", \"type\": \"JPEG\", \"score\": 0.\(500 + $0)}" }.joined(separator: "\n")
                .write(to: s.appendingPathComponent("photos.jsonl"), atomically: true, encoding: .utf8)
            for f in files { try! (Data("photo \(name)/\(f)".utf8) + Data(count: size)).write(to: dir.appendingPathComponent(f)) }
            try! JSONSerialization.data(withJSONObject: ["median": 0.5, "flag_below": 0.1, "flagged": [String](), "groups": sets])
                .write(to: StoryFiles.review(dir))
            return dir
        }
        func state(_ dir: URL, _ name: String) -> (AppState, Recorder, (String) -> String?) {
            let st = AppState()
            st.autosave = false
            st.folder = dir
            let rec = Recorder(storeURL: root.appendingPathComponent("\(name)/decisions.sqlite")) { _ in }
            st.recorder = rec
            Lifecycle.install(state: st, recorder: rec)
            do { try st.load() } catch { check(false, "load: \(error)") }
            rec.waitUntilIdle()
            return (st, rec, { try! DecisionStore(url: root.appendingPathComponent("\(name)/decisions.sqlite")).scalar($0) })
        }
        let set1 = ["s1-a.jpg", "s1-b.jpg", "s1-c.jpg"], set2 = ["s2-a.jpg", "s2-b.jpg"]
        let dir = makeFolder("f1", set1 + set2, sets: [set1, set2])
        let (st, _, q) = state(dir, "q1")
        st.keepAll(set1)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        check(q("SELECT count(*) FROM decisions WHERE step='similar'") == "3", "quit mid-Similar saves the decided set")
        // quit while a big save is still hashing
        let names = (0..<300).map { String(format: "p%03d.jpg", $0) }
        let bigSets = stride(from: 0, to: 300, by: 3).map { Array(names[$0..<$0 + 3]) }
        let (big, _, q2) = state(makeFolder("big", names, sets: bigSets, size: 2 << 20), "q2")
        for g in bigSets { big.keepAll(g) }
        big.step = .flagged
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        check(q2("SELECT count(*) FROM decisions") == "300", "quit waits for the queued save to commit")
        // Other folder flushes first
        let (st2, rec2, q4) = state(makeFolder("f2", ["s2-a.jpg", "s2-b.jpg"], sets: [set2]), "q4")
        st2.keepAll(set2); st2.startOver(); rec2.waitUntilIdle()
        check(q4("SELECT count(*) FROM decisions WHERE file LIKE 's2-%'") == "2", "Other folder flushes mid-step")
        // window close
        let (st3, _, q3) = state(makeFolder("f3", set1, sets: [set1]), "q3")
        st3.keepAll(set1)
        // a panel closing (Open Folder…'s) neither saves nor waits for the queue
        NSApplication.shared.setActivationPolicy(.prohibited)
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [], backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: panel)
        check(q3("SELECT count(*) FROM decisions") == "0", "a panel closing saved: \(q3("SELECT count(*) FROM decisions") ?? "nil") rows")
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: nil)
        check(q3("SELECT count(*) FROM decisions") == "3", "window close flushes mid-step")
        // Rescan waits for the queued save before the engine starts (it rewrites embeddings.f32); replay stands in for the engine
        let (rs, _, q5) = state(makeFolder("big2", names, sets: bigSets, size: 2 << 20), "q5")
        for g in bigSets { rs.keepAll(g) }
        rs.replay = true
        rs.scan()
        check(q5("SELECT count(*) FROM decisions") == "300", "Rescan waits for the queued save before starting the engine")
        // --demo-scan: RootView's launch drops the recorder, so demo clicks never reach the store (a folder of no photos
        // fails at once instead of playing)
        let demo = AppState()
        demo.recorder = Recorder(storeURL: root.appendingPathComponent("demo/decisions.sqlite")) { _ in }
        let empty = root.appendingPathComponent("empty")
        try! fm.createDirectory(at: empty, withIntermediateDirectories: true)
        AppState.launch = (empty, true)
        let host = NSHostingView(rootView: RootView().environment(demo).preferredColorScheme(.dark))
        host.frame = CGRect(origin: .zero, size: StartScreen.minWindow)
        let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(AppState.launch == nil && demo.replay && !demo.autosave, "the demo launch didn't run")
        check(demo.recorder == nil, "--demo-scan keeps the recorder: demo clicks would be saved")
        check(AppPaths.decisionsStore.path.hasSuffix("Library/Application Support/afterimg/decisions.sqlite"), "store path")
        try? fm.removeItem(at: root)
        print(bad == 0 ? "check-quit ok" : "check-quit: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }

    /// `StoryEngine --check-decisions`, part A, the Recorder alone, in a temp folder: SimilarRows, photo_id and its cache,
    /// embeddings copied from embeddings.f32, odd names, skipped files and short embeddings, and the error line. Exits
    /// non-zero on a failure.
    @MainActor static func checkDecisions() {
        var bad = 0
        func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("check-decisions-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("it's \"café\" 🎉")
        try! fm.createDirectory(at: StoryFiles.dir(folder), withIntermediateDirectories: true)
        func sha256Hex(of d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
        func idle(_ r: Recorder) { r.waitUntilIdle(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }   // and onError's calls on main
        // embeddings.f32: 7 whole rows, then 100 bytes of an 8th (an interrupted scan)
        func embRow(_ i: Int) -> Data { Data((0..<DecisionStore.embeddingBytes).map { UInt8(($0 * 7 + i * 13) % 256) }) }
        func embRowHex(_ i: Int) -> String { embRow(i).hexUpper }
        try! ((0..<7).reduce(Data()) { $0 + embRow($1) } + embRow(7).prefix(100))
            .write(to: StoryFiles.dir(folder).appendingPathComponent("embeddings.f32"))
        // photos: s1-top.jpg is 2.5 MiB, so it is hashed in several chunks; IMG_1 copy.jpg has IMG_1.jpg's bytes; gone.jpg
        // isn't on disk; failed.jpg has no score
        let odd = "it's \"x\" 🎉.jpg"
        let list: [(String, Double?, Int?)] = [
            ("s1-top.jpg", 0.8, 2), ("s1-b.jpg", 0.6, 0), ("s1-weak.jpg", 0.4, 1),
            ("IMG_1.jpg", 0.5, 3), ("IMG_1 copy.jpg", 0.5, 4), (odd, 0.5, 5), ("gone.jpg", 0.5, 6), ("late.jpg", 0.5, 7),
            ("past.jpg", 0.5, 1000), ("noemb.jpg", 0.5, nil), ("failed.jpg", nil, nil)]
        let ph = Dictionary(uniqueKeysWithValues: list.map { ($0.0, PhotoInfo(file: $0.0, type: "JPEG", score: $0.1, w: 1, h: 1, emb: $0.2)) })
        let topBytes = Data((0..<(5 << 19)).map { UInt8($0 % 253) })
        func bytes(_ f: String) -> Data { f == "s1-top.jpg" ? topBytes : Data("photo \(f == "IMG_1 copy.jpg" ? "IMG_1.jpg" : f)".utf8) }
        for (f, _, _) in list where f != "gone.jpg" { try! bytes(f).write(to: folder.appendingPathComponent(f)) }
        let set1 = ["s1-top.jpg", "s1-b.jpg", "s1-weak.jpg"]
        let set2 = ["IMG_1.jpg", "IMG_1 copy.jpg", odd, "gone.jpg", "late.jpg", "past.jpg", "noemb.jpg", "failed.jpg"]
        let rv = Review(median: 0.5, flagBelow: 0.45, flagRatio: 0.9, scorer: "sc", flagged: [], groups: [set1, set2])
        let topID = sha256Hex(of: topBytes), dupID = sha256Hex(of: bytes("IMG_1.jpg")), lateID = sha256Hex(of: bytes("late.jpg"))

        // SimilarRows, pure
        let rows = SimilarRows.build(review: rv, photos: ph, left: ["s1-b.jpg", "s1-weak.jpg"], decided: [set1], how: [:])
        check(rows.count == 3 && rows.allSatisfy { $0.setIndex == 0 && $0.setSize == 3 }, "decided set 1 only, all members")
        check(rows.first { $0.file == "s1-top.jpg" }!.setTop && rows.first { $0.file == "s1-top.jpg" }!.decision == "kept", "top kept")
        check(rows.allSatisfy { $0.how == "keep_top" }, "derived how: only top kept gives keep_top")
        check(SimilarRows.build(review: rv, photos: ph, left: [], decided: [], how: [:]).isEmpty, "undecided sets save nothing")
        let rows2 = SimilarRows.build(review: rv, photos: ph, left: [], decided: [set2], how: ["IMG_1 copy.jpg": "hand"])
        check(rows2.count == 7 && !rows2.contains { $0.file == "failed.jpg" } && rows2.allSatisfy { $0.setIndex == 1 && $0.setSize == 8 },
              "every scored member of set 2: \(rows2.map(\.file))")
        check(rows2.allSatisfy { $0.how == ($0.file == "IMG_1 copy.jpg" ? "hand" : "keep_all") }, "a photo's own how, else all kept gives keep_all")
        let sid = scanID(folder: folder, reviewModified: Date(timeIntervalSince1970: 1_700_000_000.1234))
        check(sid == folder.path + "@1700000000123", "scan_id is the path @ Unix ms: \(sid)")

        // the recorder: rows saved with their photo_id and embedding
        let storeURL = root.appendingPathComponent("store/decisions.sqlite")
        var msgs: [String?] = []
        let rec = Recorder(storeURL: storeURL, busyMillis: 200) { msgs.append($0) }
        let save = SimilarSave(folder: folder, scanID: sid, scorer: "sc", ratio: 0.9, median: 0.5, rows: rows)
        rec.startReview(ReviewRow(scanID: sid, folder: folder.path, scorer: "sc", ratioUsed: 0.9, startedTS: 1))
        rec.saveSimilar(save); idle(rec)
        check(msgs == [nil, nil], "each success reports nil: \(msgs)")
        let store = try! DecisionStore(url: storeURL)
        check(store.scalar("SELECT count(*) FROM reviews WHERE scan_id='\(sid.replacingOccurrences(of: "'", with: "''"))'") == "1", "review row")
        check(store.scalar("SELECT count(*) FROM decisions WHERE step='similar'") == "3", "3 rows written")
        check(store.scalar("SELECT photo_id FROM decisions WHERE file='s1-top.jpg'") == sha256Hex(of: topBytes), "photo_id is SHA-256 of the bytes")
        check(store.scalar("SELECT hex(vec) FROM embeddings WHERE photo_id='\(topID)'") == embRowHex(2), "embedding equals its embeddings.f32 row")
        let cols = "SELECT decision, how, scorer, ratio_used, score, median, x, set_index, set_size, set_top FROM decisions WHERE file='s1-weak.jpg'"
        check(store.rows(cols) == [["dropped", "keep_top", "sc", "0.9", "0.4", "0.5", "0.8", "0", "3", "0"]], "columns: \(store.rows(cols))")
        let ts = Int(store.scalar("SELECT ts FROM decisions WHERE file='s1-weak.jpg'") ?? "") ?? 0
        check(abs(ts - Int(Date().timeIntervalSince1970)) < 10, "ts is now in Unix seconds: \(ts)")
        let before = rec.hashCount; rec.saveSimilar(save); rec.waitUntilIdle()
        check(before == 3 && rec.hashCount == before, "re-save hits the hash cache (\(before) then \(rec.hashCount))")

        // set 2: identical bytes, odd names, a missing file, a short or missing embedding
        rec.saveSimilar(SimilarSave(folder: folder, scanID: sid, scorer: "sc", ratio: 0.9, median: 0.5, rows: rows2)); idle(rec)
        // Review Focus 2: identical bytes in one set
        check(store.scalar("SELECT count(*) FROM decisions WHERE photo_id='\(dupID)'") == "1", "duplicate bytes: one row, no constraint error")
        // Review Focus 3: odd names
        // URL.path gives the folder's é decomposed (e + U+0301), so the pattern is too; Swift's == ignores that, so bytes are compared
        let cafe = "café".decomposedStringWithCanonicalMapping
        check(store.scalar("SELECT count(*) FROM decisions WHERE folder LIKE '%\(cafe)%' AND file='it''s \"x\" 🎉.jpg'") == "1", "odd names round-trip")
        check(store.scalar("SELECT folder FROM decisions WHERE file='it''s \"x\" 🎉.jpg'").map { Array($0.utf8) } == Array(folder.path.utf8)
              && store.scalar("SELECT file FROM decisions WHERE photo_id='\(sha256Hex(of: bytes(odd)))'").map { Array($0.utf8) } == Array(odd.utf8),
              "odd folder and file names byte-exact")
        check(store.scalar("SELECT hex(vec) FROM embeddings WHERE photo_id='\(sha256Hex(of: bytes(odd)))'") == embRowHex(5), "odd name's embedding")
        // Review Focus 5 and the spec: a missing file skips its row; a short embeddings.f32 skips only the embedding
        check(store.scalar("SELECT count(*) FROM decisions WHERE file='gone.jpg'") == "0", "unreadable file skipped, rest saved")
        check(store.scalar("SELECT count(*) FROM decisions WHERE set_index=1") == "5", "set 2's other rows saved")
        check(store.scalar("SELECT count(*) FROM decisions WHERE file='late.jpg'") == "1" && store.scalar("SELECT count(*) FROM embeddings WHERE photo_id='\(lateID)'") == "0", "short embeddings.f32: decision kept, embedding skipped")
        check(store.scalar("SELECT count(*) FROM decisions WHERE file IN ('past.jpg', 'noemb.jpg')") == "2" && store.scalar("SELECT count(*) FROM embeddings") == "5",
              "an emb past the end or none: decision kept, no embedding: \(store.rows("SELECT photo_id, length(vec) FROM embeddings"))")
        check(msgs.last == .some(nil), "set 2 saved without an error: \(msgs)")
        // Review Focus 2, Keep top score on identical bytes: the tied score makes one copy the top (kept) and the other
        // dropped; the one stored row is the kept one, whichever comes last in the batch
        let pair = ["IMG_1.jpg", "IMG_1 copy.jpg"], pairReview = Review(median: 0.5, flagBelow: 0.45, flagged: [], groups: [pair])
        let pairTop = SimilarRows.build(review: pairReview, photos: ph, left: [], decided: [pair], how: [:]).first { $0.setTop }!.file
        let keepTop = SimilarRows.build(review: pairReview, photos: ph, left: Set(pair).subtracting([pairTop]), decided: [pair], how: [:])
        for order in [keepTop, Array(keepTop.reversed())] {
            rec.saveSimilar(SimilarSave(folder: folder, scanID: sid, scorer: "sc", ratio: 0.9, median: 0.5, rows: order)); idle(rec)
            let got = store.rows("SELECT decision, set_top, file FROM decisions WHERE photo_id='\(dupID)'")
            check(got == [["kept", "1", pairTop]], "identical bytes, Keep top score, \(order.map(\.decision)): one row, the kept copy: \(got)")
        }

        // a full save that can't read a file (an ejected card, a sleeping drive) spares that file's earlier row
        let away = folder.appendingPathComponent("s1-b.jpg.away")
        var full = save
        full.scanID = sid + "-full"; full.replace = true
        rec.saveSimilar(full); idle(rec)
        try! fm.moveItem(at: folder.appendingPathComponent("s1-b.jpg"), to: away)
        rec.saveSimilar(full); idle(rec)
        try! fm.moveItem(at: away, to: folder.appendingPathComponent("s1-b.jpg"))
        check(store.scalar("SELECT count(*) FROM decisions WHERE file='s1-b.jpg' AND step='similar'") == "1"
              && store.scalar("SELECT count(*) FROM decisions WHERE file LIKE 's1-%' AND step='similar'") == "3",
              "a full save with an unreadable file deleted its row: \(store.rows("SELECT file FROM decisions WHERE file LIKE 's1-%'"))")
        // a file gone for good (deleted in Finder) doesn't stop the replace: a set cleared since is gone, and only the gone
        // file's row is spared, a quote, a comma and an é in its name
        let quoted = "it's, \"é\".jpg"
        for f in [quoted, "cleared.jpg"] { try! Data("photo new \(f)".utf8).write(to: folder.appendingPathComponent(f)) }
        func one(_ f: String, _ set: Int) -> PendingRow {
            PendingRow(file: f, decision: "kept", how: "keep_all", setIndex: set, setSize: 1, setTop: true, score: 0.5, emb: nil)
        }
        var keepSave = SimilarSave(folder: folder, scanID: sid + "-keep", scorer: "sc", ratio: 0.9, median: 0.5,
                                   rows: [one(quoted, 0), one("cleared.jpg", 1)], replace: true)
        rec.saveSimilar(keepSave); idle(rec)
        try! fm.removeItem(at: folder.appendingPathComponent(quoted))
        keepSave.rows = [one(quoted, 0)]
        rec.saveSimilar(keepSave); idle(rec)
        let keptRows = store.rows("SELECT file FROM decisions WHERE scan_id LIKE '%-keep'")
        check(keptRows.map { $0.map { Array($0.utf8) } } == [[Array(quoted.utf8)]],
              "a full save with a file gone: the cleared set's row gone, the gone file's spared: \(keptRows)")

        // a write that fails reports the error copy; the next success clears it. Meanwhile a new recorder's init returns
        // at once though its store open waits for the lock (it opens on the queue).
        msgs = []
        _ = store.scalar("BEGIN IMMEDIATE")
        let t0 = Date()
        let waiting = Recorder(storeURL: storeURL, busyMillis: 2000) { _ in }
        check(Date().timeIntervalSince(t0) < 0.05, "init blocked the caller on the store open (\(Date().timeIntervalSince(t0)) s)")
        rec.saveSimilar(save); idle(rec)
        _ = store.scalar("COMMIT")
        waiting.waitUntilIdle()
        check(msgs.count == 1 && msgs[0]?.hasPrefix("Couldn't save your decisions: the decisions file is busy") == true, "busy write reported: \(msgs)")
        rec.saveSimilar(save); idle(rec)
        check(msgs.count == 2 && msgs[1] == nil, "the next success clears the line: \(msgs)")

        // a store that can't open (its folder is a file) reports the error copy at init and again at each job, and saves nothing
        let blocker = root.appendingPathComponent("blocker")
        try! Data("a file".utf8).write(to: blocker)
        var openMsgs: [String?] = []
        let broken = Recorder(storeURL: blocker.appendingPathComponent("decisions.sqlite")) { openMsgs.append($0) }
        broken.saveSimilar(save); idle(broken)
        check(openMsgs.count == 2 && openMsgs.allSatisfy { $0?.hasPrefix("Couldn't save your decisions:") == true }, "open failure reported: \(openMsgs)")

        // a damaged store: renamed aside, and its notice reported once, by the first job that succeeds
        let junk = root.appendingPathComponent("junk/decisions.sqlite")
        try! fm.createDirectory(at: junk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data("not a database".utf8).write(to: junk)
        var junkMsgs: [String?] = []
        let damaged = Recorder(storeURL: junk) { junkMsgs.append($0) }
        damaged.startReview(ReviewRow(scanID: sid, folder: folder.path, scorer: "sc", ratioUsed: 0.9, startedTS: 1))
        damaged.saveSimilar(save); idle(damaged)
        check(junkMsgs == [DecisionStore.corruptCopy, nil], "corrupt notice once: \(junkMsgs)")

        // part B: AppState with a recorder on a temp store: how, removedOn, the leave-forward save, the review row, the error line
        do {
            func load(_ a: AppState) { do { try a.load() } catch { check(false, "load: \(error)") } }
            func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }   // onError's calls on main
            func makeFolder(_ name: String) -> URL {
                let dir = root.appendingPathComponent(name), s = StoryFiles.dir(dir)
                try! fm.createDirectory(at: s, withIntermediateDirectories: true)
                let pl = [("blur.jpg", 0.2), ("s1-b.jpg", 0.62), ("s1-top.jpg", 0.81), ("s1-weak.jpg", 0.31), ("s2-a.jpg", 0.7),
                          ("s2-b.jpg", 0.66), ("solo.jpg", 0.75)]
                try! (pl.map { "{\"file\": \"\($0.0)\", \"type\": \"JPEG\", \"score\": \($0.1)}" }.joined(separator: "\n") + "\n")
                    .write(to: s.appendingPathComponent("photos.jsonl"), atomically: true, encoding: .utf8)
                for (f, _) in pl { try! Data("photo \(f)".utf8).write(to: dir.appendingPathComponent(f)) }
                try! #"{"median": 0.62, "flag_below": 0.4, "flagged": ["blur.jpg", "s1-weak.jpg"], "groups": [["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], ["s2-a.jpg", "s2-b.jpg"]]}"#
                    .write(to: StoryFiles.review(dir), atomically: true, encoding: .utf8)
                return dir
            }
            let dir = makeFolder("review"), reviewJSON = StoryFiles.review(dir)
            func touchReviewJSON() {
                try! fm.setAttributes([.modificationDate: StoryFiles.modified(reviewJSON)!.addingTimeInterval(1)], ofItemAtPath: reviewJSON.path)
            }
            let set1 = ["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"]
            let storeB = root.appendingPathComponent("storeB/decisions.sqlite")
            let st = AppState()
            st.autosave = true
            st.folder = dir
            let rec = Recorder(storeURL: storeB) { [weak st] in st?.storeError = $0 }
            st.recorder = rec
            load(st); rec.waitUntilIdle()
            let db = try! DecisionStore(url: storeB)
            func q(_ sql: String) -> String? { db.scalar(sql) }
            let sid0 = scanID(folder: dir, reviewModified: StoryFiles.modified(reviewJSON)!)
            check(db.rows("SELECT scan_id, folder, scorer, ratio_used FROM reviews") == [[sid0, dir.path, "clipiqa+-rn50/768", "0.9"]],
                  "review row from review.json's mtime: \(db.rows("SELECT scan_id, folder, scorer, ratio_used FROM reviews"))")

            st.keepOnlyTop(set1); st.step = .flagged; rec.waitUntilIdle()
            check(q("SELECT count(*) FROM decisions WHERE step='similar'") == "3", "leave-forward saves decided set 1")
            check(q("SELECT count(*) FROM decisions WHERE file LIKE 's2-%'") == "0", "undecided set 2 not saved")
            check(q("SELECT how FROM decisions WHERE file='s1-b.jpg'") == "keep_top", "how keep_top")
            check(q("SELECT count(DISTINCT scan_id) FROM decisions") == "1" && q("SELECT scan_id FROM decisions LIMIT 1") == sid0,
                  "decisions carry the load's scan_id")
            spin(); check(st.storeError == nil, "no store error: \(st.storeError ?? "")")
            let um = UndoManager()
            um.groupsByEvent = false
            st.step = .groups
            st.undo = um; um.beginUndoGrouping(); st.toggle("s1-b.jpg"); um.endUndoGrouping()
            st.step = .flagged; rec.waitUntilIdle()
            check(q("SELECT decision||'/'||how FROM decisions WHERE file='s1-b.jpg'") == "kept/hand", "go back, change, leave again: row replaced with hand")
            check(q("SELECT how FROM decisions WHERE file='s1-weak.jpg'") == "keep_top", "untoggled members keep the button's how")
            st.undo?.undo(); check(st.how["s1-b.jpg"] == "keep_top", "undo restores how")
            check(st.removedOn["s1-b.jpg"] == "similar" && st.left.contains("s1-b.jpg"), "undo restores removedOn: \(st.removedOn)")
            um.redo(); check(st.how["s1-b.jpg"] == "hand" && st.removedOn["s1-b.jpg"] == nil, "redo: \(st.how), \(st.removedOn)")
            um.undo(); st.undo = nil
            check(q("SELECT decision||'/'||how FROM decisions WHERE file='s1-b.jpg'") == "kept/hand", "undo and redo save nothing to the store")
            st.toggle("blur.jpg")                   // Leave out, on the Flagged step
            check(st.removedOn["blur.jpg"] == "flagged", "left out on Flagged records flagged: \(st.removedOn)")
            let saved = (try? Data(contentsOf: StoryFiles.choices(dir))).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
            check(saved?.removedOn == st.removedOn && saved?.how == st.how && saved?.how?["blur.jpg"] == "hand",
                  "choices.json has removedOn and how: \(String(describing: saved?.removedOn)), \(String(describing: saved?.how))")
            check(q("SELECT count(*) FROM reviews") == "1", "review row on load")
            touchReviewJSON(); load(st); rec.waitUntilIdle(); check(q("SELECT count(*) FROM reviews") == "2", "rescan: new scan_id")
            check(st.removedOn["s1-weak.jpg"] == "similar", "left out on Similar records similar")
            // Review Focus 4: forward, back, forward within ms
            st.step = .groups; st.keepAll(set1); st.step = .flagged; st.step = .groups; st.keepOnlyTop(set1); st.step = .flagged; rec.waitUntilIdle()
            check(q("SELECT how FROM decisions WHERE file='s1-b.jpg'") == "keep_top", "rapid re-leave: final state wins")
            // a set's photo left out on the Flagged page reads back as flagged (an old file would say similar)
            st.step = .groups; st.keepAll(set1); st.step = .flagged; st.toggle("s1-weak.jpg")
            let again = AppState(); again.folder = dir; load(again)
            check(again.removedOn["s1-weak.jpg"] == "flagged" && again.how["s1-weak.jpg"] == "hand" && again.how["s1-top.jpg"] == "keep_all",
                  "removedOn and how read back from choices.json: \(again.removedOn), \(again.how)")
            // Leaving part-way through Similar images saves its decided sets; elsewhere it saves nothing
            again.recorder = rec; again.keepOnlyTop(set1); again.flushMidStep(); rec.waitUntilIdle()
            check(q("SELECT decision||'/'||how FROM decisions WHERE file='s1-weak.jpg'") == "dropped/keep_top", "flushMidStep on Similar images saves")
            again.step = .summary; again.keepAll(set1); again.flushMidStep(); rec.waitUntilIdle()
            check(q("SELECT how FROM decisions WHERE file='s1-weak.jpg'") == "keep_top", "flushMidStep off Similar images saves nothing")
            // a mid-step save sends only what changed since the last save (or the load), not every decided set again
            let reload = AppState()
            reload.autosave = false
            reload.folder = dir
            let recD = Recorder(storeURL: root.appendingPathComponent("storeD/decisions.sqlite")) { _ in }
            reload.recorder = recD
            load(reload); recD.waitUntilIdle()
            let dbD = try! DecisionStore(url: root.appendingPathComponent("storeD/decisions.sqlite"))
            func dRows() -> [[String]] { dbD.rows("SELECT file, decision, how FROM decisions ORDER BY file") }
            reload.flushMidStep(); recD.waitUntilIdle()
            check(!reload.decided.isEmpty && dRows().isEmpty && recD.hashCount == 0,
                  "flush right after load: \(reload.decided.count) decided sets, saved \(dRows()), hashed \(recD.hashCount)")
            reload.toggle("s1-weak.jpg"); reload.flushMidStep(); recD.waitUntilIdle()
            check(dRows() == [["s1-weak.jpg", "dropped", "hand"]], "one toggle, then a flush, saves that photo's row only: \(dRows())")
            // a failed scan (embeddings.f32 half-written) or a running one: a flush saves nothing
            reload.toggle("s1-b.jpg")
            for p in [AppState.Phase.failed("x"), .running] {
                reload.phase = p; reload.flushMidStep(); recD.waitUntilIdle()
                check(dRows().count == 1, "a flush in \(p) saved: \(dRows())")
            }
            reload.phase = .review; reload.flushMidStep(); recD.waitUntilIdle()
            check(dRows().count == 2, "back in review the change flushes: \(dRows())")
            // a save queued before a load doesn't touch the new load's unsynced: s1-top.jpg unreadable at that save, a flush
            // right after the load sends nothing
            let topD = reload.url("s1-top.jpg"), topDAway = reload.url("s1-top.jpg.away")
            reload.toggle("s1-top.jpg"); try! fm.moveItem(at: topD, to: topDAway)
            reload.flushMidStep(); recD.waitUntilIdle()
            try! fm.moveItem(at: topDAway, to: topD)
            load(reload); recD.waitUntilIdle(); spin()
            _ = dbD.scalar("DELETE FROM decisions")
            reload.flushMidStep(); recD.waitUntilIdle()
            check(dRows().isEmpty, "a save queued before a load changed the load's unsynced: the flush after it saved \(dRows())")

            // a mid-step save that fails (a store that can't open, a write that throws) or skips a file it can't read: the
            // next flush sends those files again, and once written they're synced (the flush after sends nothing)
            let blockerE = root.appendingPathComponent("blockerE"), storeE = blockerE.appendingPathComponent("decisions.sqlite")
            try! Data("a file".utf8).write(to: blockerE)
            let retry = AppState()
            retry.autosave = false
            retry.folder = makeFolder("review3")
            let recE = Recorder(storeURL: storeE, busyMillis: 200) { _ in }
            retry.recorder = recE
            load(retry); recE.waitUntilIdle()
            retry.toggle("s1-weak.jpg"); retry.flushMidStep(); recE.waitUntilIdle(); spin()
            try! fm.removeItem(at: blockerE)
            retry.flushMidStep(); recE.waitUntilIdle(); spin()
            let dbE = try! DecisionStore(url: storeE)
            func eRows() -> [[String]] { dbE.rows("SELECT file, decision, how FROM decisions ORDER BY file") }
            check(eRows() == [["s1-weak.jpg", "dropped", "hand"]], "a flush after one whose store didn't open sends its rows again: \(eRows())")
            _ = dbE.scalar("BEGIN IMMEDIATE")        // the store busy past the recorder's 200 ms: its write throws
            retry.toggle("s1-top.jpg"); retry.flushMidStep(); recE.waitUntilIdle(); spin()
            _ = dbE.scalar("COMMIT")
            retry.flushMidStep(); recE.waitUntilIdle(); spin()
            check(dbE.scalar("SELECT decision||'/'||how FROM decisions WHERE file='s1-top.jpg'") == "dropped/hand",
                  "a flush after a failed write sends its rows again: \(eRows())")
            let s2a = retry.url("s2-a.jpg"), s2aAway = retry.url("s2-a.jpg.away")
            retry.toggle("s2-a.jpg")
            try! fm.moveItem(at: s2a, to: s2aAway)
            retry.flushMidStep(); recE.waitUntilIdle(); spin()
            try! fm.moveItem(at: s2aAway, to: s2a)
            retry.flushMidStep(); recE.waitUntilIdle(); spin()
            check(dbE.scalar("SELECT how FROM decisions WHERE file='s2-a.jpg'") == "hand", "a file unreadable at one flush is saved by the next: \(eRows())")
            _ = dbE.scalar("DELETE FROM decisions")
            retry.flushMidStep(); recE.waitUntilIdle()
            check(eRows().isEmpty, "once written, files are synced: the next flush sent \(eRows())")

            // a full save with a file gone (s2-a.jpg), a toggle it saved undone, then a quit flush: the store has the photo's
            // load value again, not the toggle's
            let dirF = makeFolder("review4"), storeF = root.appendingPathComponent("storeF/decisions.sqlite")
            let writer = AppState()
            writer.folder = dirF
            load(writer); writer.keepAll(set1); writer.keepAll(["s2-a.jpg", "s2-b.jpg"])   // choices.json: both sets Keep all
            let und = AppState()
            und.autosave = false
            und.folder = dirF
            let recF = Recorder(storeURL: storeF) { _ in }
            und.recorder = recF
            load(und); recF.waitUntilIdle()
            let umF = UndoManager()
            umF.groupsByEvent = false
            und.undo = umF
            try! fm.removeItem(at: und.url("s2-a.jpg"))
            umF.beginUndoGrouping(); und.toggle("s1-b.jpg"); umF.endUndoGrouping()
            und.step = .flagged; recF.waitUntilIdle(); spin()
            und.step = .groups; umF.undo(); und.flushMidStep(); recF.waitUntilIdle()
            let dbF = try! DecisionStore(url: storeF)
            check(dbF.scalar("SELECT decision||'/'||how FROM decisions WHERE file='s1-b.jpg'") == "kept/keep_all",
                  "an undo after a partly skipped full save is saved by the flush: \(dbF.rows("SELECT file, decision, how FROM decisions ORDER BY file"))")

            // two saves in flight, an undo between them: the store ends as choices.json says. The second save stays queued
            // behind a lock held by another connection until both are queued.
            let dirG = makeFolder("review5"), storeG = root.appendingPathComponent("storeG/decisions.sqlite")
            let fly = AppState()
            fly.autosave = true
            fly.folder = dirG
            let recG = Recorder(storeURL: storeG) { _ in }
            fly.recorder = recG
            load(fly); recG.waitUntilIdle()
            let umG = UndoManager()
            umG.groupsByEvent = false
            fly.undo = umG
            let dbG = try! DecisionStore(url: storeG)
            umG.beginUndoGrouping(); fly.toggle("s1-b.jpg"); umG.endUndoGrouping()   // dropped/hand
            fly.flushMidStep(); recG.waitUntilIdle(); spin()                       // written, its completion run
            _ = dbG.scalar("BEGIN IMMEDIATE")
            umG.beginUndoGrouping(); fly.toggle("s1-b.jpg"); umG.endUndoGrouping()   // kept/hand
            fly.flushMidStep(); spin()                                             // queued, held by the lock
            umG.undo()                                                             // back to dropped/hand
            fly.flushMidStep()
            _ = dbG.scalar("COMMIT"); recG.waitUntilIdle()
            let flyChoices = (try? Data(contentsOf: StoryFiles.choices(dirG))).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
            let want = flyChoices.map { ($0.removed.contains("s1-b.jpg") ? "dropped" : "kept") + "/" + ($0.how?["s1-b.jpg"] ?? "none") }
            let got = dbG.scalar("SELECT decision||'/'||how FROM decisions WHERE file='s1-b.jpg'")
            check(want == "dropped/hand" && got == want, "two saves in flight and an undo: store \(got ?? "nil"), choices.json \(want ?? "nil")")

            // how per photo (spec): a toggle that decides a set labels the rest untouched; a mid-step save skips untouched
            // rows and never deletes; a full leave-forward replaces this scan's similar rows (an undecided set saves nothing)
            let set2 = ["s2-a.jpg", "s2-b.jpg"]
            let fresh = AppState()
            fresh.autosave = false
            fresh.folder = makeFolder("review2")
            let storeC = root.appendingPathComponent("storeC/decisions.sqlite")
            let recC = Recorder(storeURL: storeC) { _ in }
            fresh.recorder = recC
            load(fresh); recC.waitUntilIdle()
            let dbC = try! DecisionStore(url: storeC)
            func simRows() -> [[String]] { dbC.rows("SELECT file, decision, how FROM decisions WHERE step='similar' ORDER BY file") }
            fresh.toggle("s1-weak.jpg"); fresh.flushMidStep(); recC.waitUntilIdle()
            check(simRows() == [["s1-weak.jpg", "dropped", "hand"]], "mid-step flush of a toggle-decided set saves only the hand row: \(simRows())")
            fresh.step = .flagged; recC.waitUntilIdle()
            check(simRows() == [["s1-b.jpg", "kept", "untouched"], ["s1-top.jpg", "kept", "untouched"], ["s1-weak.jpg", "dropped", "hand"]],
                  "a toggle decides its set: hand, the rest untouched: \(simRows())")
            fresh.step = .groups; fresh.keepOnlyTop(set1); fresh.toggle("s1-b.jpg"); fresh.step = .flagged; recC.waitUntilIdle()
            check(simRows() == [["s1-b.jpg", "kept", "hand"], ["s1-top.jpg", "kept", "keep_top"], ["s1-weak.jpg", "dropped", "keep_top"]],
                  "Keep top score, then a toggle: hand, the rest keep_top: \(simRows())")
            fresh.step = .groups; fresh.keepAll(set2); fresh.step = .flagged; recC.waitUntilIdle()
            check(simRows().count == 5, "both sets saved: \(simRows())")
            fresh.step = .groups; fresh.undecide(set1); fresh.flushMidStep(); recC.waitUntilIdle()
            check(simRows().count == 5, "a mid-step save never deletes: \(simRows())")
            fresh.step = .flagged; recC.waitUntilIdle()
            check(simRows() == [["s2-a.jpg", "kept", "keep_all"], ["s2-b.jpg", "kept", "keep_all"]],
                  "leave-forward after undecide: the set's rows gone, the other set's intact: \(simRows())")
            fresh.step = .groups; fresh.keepAll(set1); fresh.step = .flagged; recC.waitUntilIdle()
            try! fm.removeItem(at: fresh.url("s2-a.jpg"))   // deleted in Finder: its row is spared, the replace still runs
            fresh.step = .groups; fresh.undecide(set1); fresh.step = .flagged; recC.waitUntilIdle()
            check(simRows() == [["s2-a.jpg", "kept", "keep_all"], ["s2-b.jpg", "kept", "keep_all"]],
                  "leave-forward after undecide, a file of the other set gone: the set's rows gone, the other set's intact: \(simRows())")

            // Review Focus spec 5: the main thread stays free with 1,000 decided photos
            let bigDir = root.appendingPathComponent("big")
            try! fm.createDirectory(at: StoryFiles.dir(bigDir), withIntermediateDirectories: true)
            let names = (0..<1000).map { String(format: "p%04d.jpg", $0) }
            for n in names { try! (Data("photo \(n)".utf8) + Data(count: 64 << 10)).write(to: bigDir.appendingPathComponent(n)) }
            try! Data(count: 1000 * DecisionStore.embeddingBytes).write(to: StoryFiles.dir(bigDir).appendingPathComponent("embeddings.f32"))
            try! names.enumerated().map { "{\"file\": \"\($1)\", \"type\": \"JPEG\", \"score\": 0.\(500 + $0), \"emb\": \($0)}" }
                .joined(separator: "\n").write(to: StoryFiles.photos(bigDir), atomically: true, encoding: .utf8)
            let bigSets = stride(from: 0, to: 1000, by: 4).map { Array(names[$0..<$0 + 4]) }
            try! JSONSerialization.data(withJSONObject: ["median": 0.9, "flag_below": 0.1, "flagged": [String](), "groups": bigSets])
                .write(to: StoryFiles.review(bigDir))
            let big = AppState()
            big.autosave = false
            big.folder = bigDir
            let bigStore = root.appendingPathComponent("storeBig/decisions.sqlite")
            let bigRec = Recorder(storeURL: bigStore) { [weak big] in big?.storeError = $0 }
            big.recorder = bigRec
            load(big); bigRec.waitUntilIdle()
            for g in bigSets { big.keepAll(g) }
            let t = Date(); big.step = .flagged; let took = Date().timeIntervalSince(t)
            check(took < 0.05, "leave-forward returns in under 50 ms with 1,000 photos (\(took) s)")
            bigRec.waitUntilIdle()
            check((try! DecisionStore(url: bigStore)).scalar("SELECT count(*) FROM decisions") == "1000", "all 1,000 saved")

            // a store error shows the quiet line, and the review carries on
            let blocker = root.appendingPathComponent("blockerB")
            try! Data("a file".utf8).write(to: blocker)
            let brokenState = AppState()
            brokenState.autosave = true
            brokenState.folder = dir
            brokenState.recorder = Recorder(storeURL: blocker.appendingPathComponent("decisions.sqlite")) { [weak brokenState] in brokenState?.storeError = $0 }
            load(brokenState)
            let choicesBefore = try? Data(contentsOf: StoryFiles.choices(dir))
            brokenState.keepOnlyTop(set1); brokenState.step = .flagged   // a real change (set 1 is Keep all here), so save() runs
            brokenState.recorder?.waitUntilIdle(); spin()
            check(brokenState.storeError?.hasPrefix("Couldn't save your decisions:") == true && brokenState.step == .flagged, "store error is quiet")
            let choicesAfter = try? Data(contentsOf: StoryFiles.choices(dir))
            let rewritten = choicesAfter.flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
            check(brokenState.saveError == nil && choicesAfter != choicesBefore && rewritten?.groups[0].removed == ["s1-b.jpg", "s1-weak.jpg"],
                  "choices.json still saves: rewritten \(choicesAfter != choicesBefore), set 1 removed \(rewritten?.groups[0].removed ?? []), \(brokenState.saveError ?? "")")
            // the store opens at the next step: the review row lost at load is sent again, and the line clears
            try! fm.removeItem(at: blocker)
            brokenState.step = .groups; brokenState.step = .flagged
            brokenState.recorder?.waitUntilIdle(); spin()
            let healed = try! DecisionStore(url: blocker.appendingPathComponent("decisions.sqlite"))
            check(healed.scalar("SELECT count(*) FROM reviews") == "1" && healed.scalar("SELECT count(*) FROM decisions") == "3"
                  && brokenState.storeError == nil, "next step retries: review row re-sent, set saved, line cleared: \(brokenState.storeError ?? "")")

            // old choices.json without removedOn
            try! #"{"flagged": [{"file": "blur.jpg", "removed": true}, {"file": "s1-weak.jpg", "removed": true}], "groups": [{"files": ["s1-b.jpg", "s1-top.jpg", "s1-weak.jpg"], "removed": ["s1-weak.jpg"], "decided": true}, {"files": ["s2-a.jpg", "s2-b.jpg"], "removed": []}], "removed": ["blur.jpg", "s1-weak.jpg"]}"#
                .write(to: StoryFiles.choices(dir), atomically: true, encoding: .utf8)
            let oldState = AppState(); oldState.folder = dir; load(oldState)
            check(oldState.removedOn == ["s1-weak.jpg": "similar", "blur.jpg": "flagged"], "old file: in a set gives similar, else flagged")
            check(oldState.how.isEmpty, "old file: how stays empty: \(oldState.how)")
        }

        try? fm.removeItem(at: root)
        print(bad == 0 ? "check-decisions ok" : "check-decisions: \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }
}

fileprivate extension Data {
    var hexUpper: String { map { String(format: "%02X", $0) }.joined() }
}
