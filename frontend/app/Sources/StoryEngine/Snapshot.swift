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
        render(state, "2-running") { state.phase = .running; state.total = 53; state.read = 23 }
        render(state, "3-weak") {
            state.phase = .review; state.step = .flagged
            for f in review.flagged.prefix(2) { state.left.insert(f) }
        }
        render(state, "4-near-copies") {
            state.step = .groups
            if let biggest = review.groups.max(by: { $0.count < $1.count }) { state.keepOnlyTop(biggest) }
        }
        render(state, "5-summary") { state.step = .summary }
        // the scan and the review steps at the smallest window
        for (name, setup) in [("2-running", { state.phase = .running }), ("3-weak", { state.phase = .review; state.step = .flagged }),
                              ("4-near-copies", { state.step = .groups }), ("5-summary", { state.step = .summary })] {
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
        if let first = review.flagged.first {
            state.phase = .review
            renderView(Loupe(file: first).environment(state).preferredColorScheme(.dark),
                       size: CGSize(width: 1000, height: 720), to: out.appendingPathComponent("8-loupe.png"))
        }
        // Empty states: a folder with nothing weak and no near-copies.
        state.review = Review(median: review.median, flagBelow: review.flagBelow, flagged: [], groups: [])
        render(state, "9-empty-weak") { state.step = .flagged }
        render(state, "10-empty-near-copies") { state.step = .groups }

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

    static func renderView<V: View>(_ view: V, size: CGSize, scale: CGFloat? = nil, to url: URL) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .environment(\.displayScale, scale ?? NSScreen.main?.backingScaleFactor ?? 2))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // let SwiftUI finish (and animations end)
        host.layoutSubtreeIfNeeded()
        let s = scale ?? window.backingScaleFactor
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * s), pixelsHigh: Int(size.height * s),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size   // points: the rep's pixel size sets the scale
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
