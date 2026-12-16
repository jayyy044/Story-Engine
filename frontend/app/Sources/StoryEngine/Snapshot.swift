import AppKit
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
