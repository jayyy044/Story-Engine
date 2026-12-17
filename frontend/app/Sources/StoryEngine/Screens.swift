import SwiftUI
import UniformTypeIdentifiers

/// The title bar on top, then the screen for the current phase. The whole window takes a drop on the start screen and in
/// review (where it does what Other folder does: choices are saved after every change, so nothing is lost); never while a scan
/// runs or after one failed. Of the dragged items, the first folder opens, or the folder of the first image; anything else
/// (a PDF, a text clip) neither lights the window nor scans anything.
struct RootView: View {
    @Environment(AppState.self) private var state
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drop = DropState()

    var body: some View {
        // the scan's Continue slides the scan screen out and the first step in (an animated change only: ScanScreen)
        let slide: AnyTransition = reduceMotion ? .opacity : .push(from: .trailing)
        VStack(spacing: 0) {
            TitleBar()
            switch state.phase {
            case .start: IntroGate { StartScreen() }   // the launch intro, once (Intro.swift)
            case .running: ScanScreen().transition(slide)
            case .failed(let message): FailedScreen(message: message)
            case .review:
                switch state.step {
                case .groups: GroupsStep().transition(slide)
                case .flagged: FlaggedStep()
                case .summary: SummaryStep()
                }
            }
        }
        .frame(minWidth: StartScreen.minWindow.width, minHeight: StartScreen.minWindow.height)
        // the page under the loupe takes no clicks, no keys (its Return buttons) and no VoiceOver
        .disabled(state.loupe != nil)
        .accessibilityHidden(state.loupe != nil)
        .background(Theme.night)
        .overlay {
            ZStack { if let f = state.loupe { Loupe(file: f).transition(.opacity) } }
                .animation(.easeOut(duration: 0.15), value: state.loupe == nil)   // a fade, not a slide: fine under Reduce Motion
        }
        .scrollIndicators(.never)   // no scroll bars in the window (the owner, 2026-12-16); trackpad and wheel still scroll
        .ignoresSafeArea(.container, edges: .top)
        // no .contentShape(Rectangle()) here: on the whole window it took every click in the title bar's row (Rescan, Other
        // folder, the steps), as a drag of the window (2026-12-15). Night's background takes the drops on empty areas.
        .onDrop(of: [.fileURL], delegate: WindowDrop(accepts: (state.phase == .start && !drop.dropped) || state.phase == .review,
                                                      drop: drop) { folder in Task { await opened(folder) } })
        .environment(drop)
        .onAppear {
            state.undo = undoManager
            if let l = AppState.launch {          // --scan / --demo-scan
                AppState.launch = nil
                state.replay = l.replay
                state.autosave = !l.replay        // a replay writes nothing into the folder
                if l.replay { state.recorder = nil }   // nor into the decisions store: demo clicks aren't training data
                state.folder = l.folder
                state.scan()
            }
        }
        .onChange(of: undoManager) { state.undo = undoManager }
    }

    /// On the start screen the blue first recedes into the box (400 ms), then the scan starts.
    private func opened(_ folder: URL) async {
        if state.phase == .start {
            drop.dropped = true
            drop.over = false
            try? await Task.sleep(for: .milliseconds(400))
            drop.dropped = false
        }
        drop.over = false
        state.open(folder)
    }
}

/// The window's drop target. The dragged files are read from the drag pasteboard while the drag is still over the window, so
/// a drag of anything but a folder or an image is refused before it lights anything.
struct WindowDrop: DropDelegate {
    let accepts: Bool
    let drop: DropState
    let open: (URL) -> Void

    /// The folder a drop of `urls` opens: the first folder (not a package such as an app), or the folder of the first image.
    static func folder(for urls: [URL]) -> URL? {
        for url in urls {
            guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey]) else { continue }
            if v.isDirectory == true { if v.isPackage != true { return url } }
            else if v.contentType?.conforms(to: .image) == true { return url.deletingLastPathComponent() }
        }
        return nil
    }
    private var folder: URL? {
        guard accepts else { return nil }
        let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return Self.folder(for: urls ?? [])
    }

    func validateDrop(info: DropInfo) -> Bool { folder != nil }
    func dropEntered(info: DropInfo) { drop.over = folder != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: folder != nil ? .copy : .forbidden) }
    func dropExited(info: DropInfo) { drop.over = false }
    func performDrop(info: DropInfo) -> Bool {
        guard let f = folder else { drop.over = false; return false }
        open(f)
        return true
    }
}

/// A drag over the window: `over` while it is over the window, `dropped` while the start screen answers a drop.
@MainActor @Observable
final class DropState {
    var over = false
    var dropped = false
}

/// Start, running and failed share one column, placed a little above centre.
private struct Column<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 22, content: content).frame(width: Theme.column, alignment: .leading)
            Spacer()
            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: start

/// The idle frame: headline, CTA and hint, then the box with the conveyor, as one group centred in the window. The group
/// scales with the window (StartScreen.scale), down to 0.8 at the smallest window: type by its real font size, so it stays
/// sharp; the gap scales with it. A drag over the window lights the CTA ("Drop to open") and fills the box with Electric.
struct StartScreen: View {
    @Environment(AppState.self) private var state
    @Environment(DropState.self) private var drop
    @Environment(\.displayScale) private var displayScale
    var pinned: BoxWindow.Pinned?     // snapshots: one fixed moment

    /// The group's scale for a start screen of `size` (the window less its title bar): 1 at the 1240 x 820 window it was
    /// drawn for, down to 0.8 and up to 1.6 (a 1920 x 1080 window reaches 1.3, by its height).
    static func scale(_ size: CGSize) -> CGFloat {
        min(1.6, max(minScale, min(size.width / 1240, (size.height + TitleBar.height) / 820)))
    }
    static let minScale: CGFloat = 0.8
    /// The smallest window: where the scale reaches 0.8 (992 x 656). There the group is 908 x 374 pt (two 442 pt columns,
    /// a 24 pt gap; the box 363 pt tall, 11 below it), with 42 pt either side as at every width, and 121 above and below.
    static let minWindow = CGSize(width: 1240 * minScale, height: 820 * minScale)

    /// The group's layout in an area of `size` on a screen of `D` device pixels a point: its scale, the gap between the hero's
    /// column and the box, and the group's left and top (the box's top). The scan screen (ScanScreen) uses it too, so its
    /// window lands where the box was.
    static func placement(_ size: CGSize, D: CGFloat) -> (s: CGFloat, gap: CGFloat, left: CGFloat, top: CGFloat) {
        let s = scale(size)
        // the hero's 552 pt column holds the headline's longer line (525 pt) and 27 pt of the gap to the box; the rest is
        // 48 pt (75 pt in all) where the height sets the scale, else what the width leaves with 42.5 pt either side
        // (51 pt at scale 1, 24 at 0.8)
        let gap = min(48 * s, max(24, size.width - 1104 * s - 85)).rounded()
        // centred (7 pt above, as the hero), on whole device pixels: on a half point (1x) the box's centred title rounds to
        // a pixel beside the launch intro's copy of it, which is laid out from a whole pixel (IntroLayout, the same sums)
        let pb = (14 * s).rounded()
        let left = ((size.width - (2 * (552 * s).rounded() + gap)) / 2 * D).rounded() / D
        let top = ((size.height - ((454 * s).rounded() + pb)) / 2 * D).rounded() / D
        return (s, gap, left, top)
    }

    var body: some View {
        let lit = pinned.map { $0.p > 0.12 } ?? (drop.over || drop.dropped)   // the prototype lights the CTA at 12% spread
        // The window never gets small enough to drop the box (minWindow).
        GeometryReader { geo in
            let (s, gap, left, top) = Self.placement(geo.size, D: displayScale > 1.5 ? 2 : 1)
            let pb = (14 * s).rounded()
            HStack(spacing: gap) {
                hero(lit, s).frame(width: (552 * s).rounded(), alignment: .leading).padding(.bottom, pb)   // the prototype sits the hero 7 pt above centre
                BoxWindow(pinned: pinned, layout: s)
            }
            .padding(.leading, left).padding(.top, top)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
    private func hero(_ lit: Bool, _ s: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {   // two set lines on an 80 pt line height, like the prototype
                ForEach(["Pick the photos", "for your Story"], id: \.self) { line in
                    Text(line).font(Theme.sans(76 * s, 380)).tracking(-3.42 * s).foregroundStyle(Theme.paper)
                        .fixedSize().frame(height: (80 * s).rounded(), alignment: .leading)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: (20 * s).rounded()) {
                Button { state.chooseFolder() } label: {
                    // the lit face (Paper, Electric text) wipes in from the box's side over the plain one (Electric, Paper text);
                    // at rest its mask is empty, so no sliver of it shows
                    cta(lit, ink: false, s)
                        .overlay {
                            cta(lit, ink: true, s)
                                .mask { DitherWipe(progress: lit ? 1 : 0) }
                                .animation(DitherWipe.animation, value: lit)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Choose a folder")
                Text("or drop it anywhere on this window").font(Theme.sans(15 * s)).foregroundStyle(Theme.bone)
                    .opacity(lit ? 0 : 1)
                    .blur(radius: lit ? 1 : 0)
                    .animation(.timingCurve(0.5, 0, 0.75, 0, duration: 0.15), value: lit)
                    .fixedSize()
            }
            .padding(.top, (44 * s).rounded())
        }
    }

    /// The CTA's parts at scale `s`, on whole points (so its edges sit on whole pixels): the label cell ("Choose a folder" is
    /// 113.8 pt at 15 pt), the gap, the keycap, the paddings.
    private static func ctaParts(_ s: CGFloat) -> (cell: CGFloat, gap: CGFloat, lead: CGFloat, trail: CGFloat, height: CGFloat) {
        ((114 * s).rounded(.up), (22 * s).rounded(), (20 * s).rounded(), (14 * s).rounded(), (48 * s).rounded())
    }
    static func ctaWidth(_ s: CGFloat) -> CGFloat {
        let p = ctaParts(s)
        return p.lead + p.cell + p.gap + Keycap.size(s).width + p.trail
    }

    /// One face of the CTA. Both labels share one cell so the button never changes width; the old one leaves, the new one arrives.
    private func cta(_ lit: Bool, ink: Bool, _ s: CGFloat) -> some View {
        let fg = ink ? Theme.electric : Theme.paper, p = Self.ctaParts(s)
        return HStack(spacing: p.gap) {
            ZStack(alignment: .leading) {
                Text("Choose a folder").opacity(lit ? 0 : 1)
                Text("Drop to open").opacity(lit ? 1 : 0)
            }
            .font(Theme.sans(15 * s, 500)).tracking(-0.075 * s)
            .frame(width: p.cell, alignment: .leading)
            .animation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.24), value: lit)
            Keycap(color: fg, layout: s)
                .overlay(Rectangle().strokeBorder(ink ? Theme.electric.opacity(0.5) : Theme.paper.opacity(0.5)))
        }
        .foregroundStyle(fg)   // lit: Electric on Paper, 10.8:1
        .padding(.leading, p.lead).padding(.trailing, p.trail)
        .frame(height: p.height)
        .background(Rectangle().fill(ink ? Theme.paper : Theme.electric))
    }
}

/// "⌘O" in Departure Mono, its own glyphs, drawn with font smoothing off: smoothing dilates strokes, which puts a grey halo
/// round every pixel of a pixel font. The font is drawn on an 11 pt grid and is crisp only at multiples of 11: 22 pt (every
/// font pixel a whole 2 x 2 at 1x) below layout scale 1.5, also below 1 (the cap never shrinks), then 33 pt, the cap scaled
/// to match (46 x 34 pt, then 69 x 51).
/// 2 pt extra between ⌘ and O, scaled the same; the ink is centred on whole points.
struct Keycap: View {
    let color: Color
    var layout: CGFloat = 1
    var keys = "\u{2318}O"   // two glyphs Departure Mono has (⌘↵ for Continue: it has ↵, not ↩)
    static func step(_ s: CGFloat) -> CGFloat { s >= 1.5 ? 1.5 : 1 }
    static func size(_ s: CGFloat) -> CGSize { CGSize(width: 46 * step(s), height: 34 * step(s)) }
    var body: some View {
        let k = Self.step(layout)
        Canvas { ctx, size in
            let fill = color.resolve(in: ctx.environment).cgColor
            ctx.withCGContext { cg in
                cg.setShouldSmoothFonts(false)
                let font = CTFontCreateWithName("DepartureMono-Regular" as CFString, 22 * k, nil)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: keys, attributes: [
                    .font: font, .kern: 2 * k, NSAttributedString.Key(kCTForegroundColorAttributeName as String): fill]))
                let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)   // y up, from the baseline origin
                cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)               // the context is flipped (y down)
                cg.textPosition = CGPoint(x: ((size.width - ink.width) / 2 - ink.minX).rounded(),
                                          y: ((size.height + ink.height) / 2 + ink.minY).rounded())
                CTLineDraw(line, cg)
            }
        }
        .frame(width: Self.size(layout).width, height: Self.size(layout).height)
        .accessibilityHidden(true)
    }
}

/// The box window: a Bone frame with a title row, and the conveyor (Conveyor.swift) in its body, all at the start screen's
/// layout scale (lines stay 1 pt; the title and the label 11 pt, 22 from scale 1.5: Departure Mono is crisp only on its 11 pt
/// grid). On a drag, Electric spreads through the box in ordered dither, its lines and title turn Paper and the belt stops;
/// on a drop the blue recedes to the centre. The art is drawn off the main thread for the layout and the screen's scale once
/// the size has held for a moment, so the frame shows at once and the conveyor fades in. The belt itself is Core Animation's
/// (ConveyorLayers); the app sets only the label while a name decodes, and redraws the frame while the blue moves.
struct BoxWindow: View {
    struct Pinned { var u: Double; var dragK: Double; var p: Double; var over: Bool }
    var pinned: Pinned?
    var layout: CGFloat = 1
    @Environment(DropState.self) private var drop
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.introBelt) private var introBelt
    @State private var intro: IntroBelt?   // introBelt as it is now (a task's copy of this view keeps the one it was made with)
    @State private var art: ConveyorArt?
    @State private var belt = BeltProgram(BoxMotion(), moving: false)   // held until the art is in
    @State private var visible = true
    @State private var chromeUntil: Date? // the blue is spreading or receding: the frame view ticks until then

    private var scale: CGFloat { displayScale > 1.5 ? 2 : 1 }
    private var live: Bool { pinned == nil && !reduceMotion }
    /// The box on whole points: 552 x 454 at scale 1, its title row 26 pt; the body (550 x 426 at 1) fills the rest inside the lines.
    private var size: CGSize { CGSize(width: (552 * layout).rounded(), height: (454 * layout).rounded()) }
    private var titleRow: CGFloat { (26 * layout).rounded() }
    /// The title's and the label's size at layout scale `s`: 11 pt, then 22 from 1.5, where the keycap steps up too.
    static func mono(_ s: CGFloat) -> CGFloat { s >= 1.5 ? 22 : 11 }
    /// The label's top in the body at layout scale `s`: its row (14 pt at 11 pt) centred where the 14 pt row at 36 pt is at scale 1.
    static func labelTop(_ s: CGFloat) -> CGFloat { 43 * s - 7 * mono(s) / 11 }
    private struct ArtKey: Equatable { let layout: CGFloat; let screen: CGFloat }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // the frame, title and dither tick only while the blue moves
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live || !visible || chromeUntil == nil)) { tl in
                chrome(at: tl.date)
            }
            conveyor.padding(.top, titleRow + 1).padding(.leading, 1)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(drop.over ? "Ready" : "Waiting for a folder")
        .task(id: ArtKey(layout: layout, screen: scale)) {
            guard pinned == nil else { return }
            // draw only once the size holds: a new window is laid out at the default size and scale before its own (both
            // within a millisecond), and a live resize changes the layout every frame (the art already in shows stretched)
            try? await Task.sleep(for: .milliseconds(art == nil ? 100 : 250))
            if Task.isCancelled { return }          // the size changed again meanwhile
            let l = layout, s = scale
            let a = await Task.detached(priority: .userInitiated) { ConveyorArt.load(layout: l, screen: s) }.value
            guard !Task.isCancelled, let a else { return }   // the size or screen changed meanwhile: that load wins
            art = a
            replan()
        }
        .task(id: chromeUntil) {
            guard let t = chromeUntil else { return }
            try? await Task.sleep(for: .seconds(max(0, t.timeIntervalSinceNow)))
            if !Task.isCancelled { chromeUntil = nil }
        }
        .onChange(of: drop.over) { if !drop.dropped { replan { $0.setDrag(drop.over) } } }
        .onChange(of: drop.dropped) { if drop.dropped { replan { $0.drop() } } }
        .onChange(of: reduceMotion) { replan() }
        .onAppear { intro = introBelt }
        .onChange(of: introBelt) { intro = introBelt; replan() }   // the launch intro ended, however (IntroGate.finish): the belt goes on
    }

    /// --check-belt watches the box's belt programs here (Snapshot.checkBelt).
    @MainActor static var planned: ((BeltProgram) -> Void)?

    /// A new belt program from this moment: after a drag, a drop, the art arriving or the window showing or hiding.
    private func replan(_ change: ((inout BoxMotion) -> Void)? = nil) {
        defer { Self.planned?(belt) }
        let now = Date()
        if change == nil, let c = intro {   // under the launch intro: its belt, on its clock (Intro.swift)
            belt = BeltProgram(c.motion, at: c.date, moving: live && visible && art != nil)
            return
        }
        var m = belt.motion(at: now)
        m.afterIntro()                          // not under the intro (a drag or a drop ends it)
        if let change {
            change(&m)
            chromeUntil = now.addingTimeInterval(0.5)   // the blue spreads or recedes in 400 ms at most
        }
        belt = BeltProgram(m, at: now, moving: live && visible && art != nil)
    }

    /// The moment to draw: belt time, drag spring, blue progress, the card whose name a drag showed whole.
    private func moment(_ date: Date) -> (u: Double, dragK: Double, p: Double, over: Bool, held: Int) {
        let over = pinned?.over ?? (drop.over || drop.dropped)
        if let pinned { return (pinned.u, pinned.dragK, pinned.p, over, -1) }
        if reduceMotion { return (BoxMotion.still, over ? 1 : 0, over ? 1 : 0, over, -1) }
        let m = belt.motion(at: date)
        return (m.u, m.dragK, m.p, over, m.held)
    }

    private func chrome(at date: Date) -> some View {
        let m = moment(date)
        let still = reduceMotion && pinned == nil
        let line = m.p > 0.3 || (still && m.over) ? Theme.paper : Theme.bone   // the prototype lights lines and title at 30% spread
        let mark = (7 * layout).rounded()
        return ZStack(alignment: .topLeading) {
            BoxDither(p: still ? 1 : m.p).equatable()
                .opacity(still ? (m.over ? 1 : 0) : 1)
                .animation(still ? .linear(duration: 0.32) : nil, value: m.over)
            VStack(spacing: 0) {
                ZStack {
                    Text(m.over ? "Ready" : "Waiting for a folder").font(Theme.mono(Self.mono(layout)))
                        .tracking(Theme.monoTracking * Self.mono(layout) / 11).foregroundStyle(line)
                    Rectangle().fill(Theme.paper).frame(width: mark, height: mark)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, (10 * layout).rounded())
                }
                .frame(height: titleRow)
                Rectangle().fill(line).frame(height: 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 1)
            Rectangle().strokeBorder(line)
        }
        .frame(width: size.width, height: size.height)
        .animation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.18), value: line == Theme.paper)
    }

    /// Live: the Core Animation belt (with its label). Snapshots and Reduce Motion: one moment, drawn.
    @ViewBuilder private var conveyor: some View {
        let art = pinned != nil ? ConveyorArt.load(layout: layout, screen: scale) : self.art
        ZStack(alignment: .top) {
            if let art {
                if live {
                    ConveyorLayers(art: art, program: belt, layout: layout) { v in
                        guard v != visible else { return }
                        visible = v
                        replan()
                    }
                } else {
                    let m = moment(Date())
                    ConveyorCanvas(items: ConveyorCanvas.items(art, u: m.u, dragK: m.dragK), scale: art.scale, layout: layout).equatable()
                    label(ConveyorCanvas.label(art, u: m.u, dragK: m.dragK, held: m.held))
                }
            }
        }
        .frame(width: size.width - 2, height: size.height - titleRow - 2)
        .clipped()
        .opacity(art == nil ? 0 : 1)
        .animation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.26), value: art == nil)
    }

    private func label(_ s: String) -> some View {
        Text(s).font(Theme.mono(Self.mono(layout))).tracking(Self.mono(layout) / 11)
            .foregroundStyle(Theme.paper).padding(.top, Self.labelTop(layout))   // above the gantry, centred on the card (x = 275)
    }
}

// MARK: failed

struct FailedScreen: View {
    @Environment(AppState.self) private var state
    let message: String

    var body: some View {
        Column {
            Text("The photos couldn't be read").font(Theme.heading).tracking(-0.96).foregroundStyle(Theme.paper)
            ErrorBox(text: message)
            HStack(spacing: 10) {
                Button("Try again") { state.scan() }
                    .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Button("Choose another folder") { state.startOver() }.buttonStyle(QuietButton())
            }
        }
    }
}

// MARK: loupe

/// One photo, big, to judge it, in a panel over the page it was opened from (the owner, 2026-12-16: not a sheet, so a click
/// outside it closes it). Left and right, by key or by the arrows at its sides, go through that page's photos
/// (AppState.loupeOrder) and stop at the ends; the header and Leave out follow. Esc closes it; its buttons have no keys.
/// The photo is never covered here: whether it's left out shows in the header.
struct Loupe: View {
    @Environment(AppState.self) private var state
    @State private var keys: Any?     // the key monitor while the loupe is open
    let file: String

    var body: some View {
        let leftOut = state.isLeftOut(file)
        ZStack {
            // the dimmed page: a click on it closes the loupe, one on the panel (above it, opaque) doesn't. A Button: a tap
            // gesture here took no click (--check-loupe). Not for VoiceOver or Tab: Done and Esc close it.
            Button { state.loupe = nil } label: { Theme.night.opacity(0.8) }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(file).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper)
                        .lineLimit(1).truncationMode(.middle)
                    if let s = state.score(file) {
                        Text(String(format: "%.2f", s)).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.bone)
                    }
                    if leftOut {
                        Text("Left out").font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper)
                    }
                    Spacer(minLength: 12)
                    // one size for both (the owner, 2026-12-16), so "Put back" never moves Done
                    Button(leftOut ? "Put back" : "Leave out") { state.toggle(file) }
                        .buttonStyle(QuietButton(width: 112, height: 40))
                    Button("Done") { state.loupe = nil }
                        .buttonStyle(PrimaryButton(width: 112))
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hair).frame(height: 1) }
                LoupePhoto(file: file, url: state.url(file)).id(file)   // a new photo: its own images, at fit
            }
            .background(Theme.night)
            .overlay(Rectangle().strokeBorder(Theme.rule))
            .padding(.top, TitleBar.height + 12).padding([.horizontal, .bottom], 28)
        }
        // the keys, by a local monitor: it sees every key the app gets, whatever has the focus. SwiftUI focus set on appear
        // was sometimes not taken on a reopen, and ← → Esc went nowhere (audit, reproduced in an active window)
        .onAppear {
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                // plain keys only: an arrow carries .function and .numericPad, which aren't modifiers here
                let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad, .capsLock])
                guard mods.isEmpty else { return e }
                let code = e.keyCode
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard state.loupe != nil else { return false }
                    switch code {
                    case 123: state.loupeGo(-1)
                    case 124: state.loupeGo(1)
                    case 53: state.loupe = nil
                    default: return false
                    }
                    return true
                }
                return handled ? nil : e
            }
        }
        .onDisappear { if let k = keys { NSEvent.removeMonitor(k) }; keys = nil }
    }
}

/// The loupe's photo, the arrows either side of it and its zoom. Pinch, + and − zoom from fit to twice actual pixels; + and −
/// stop at actual pixels on the way (1:1 on this screen, what the old "Actual pixels" switch showed). Drag pans. The photo
/// shows at 1800 px, and whole once the zoom wants more pixels than that copy has.
private struct LoupePhoto: View {
    @Environment(AppState.self) private var state
    @Environment(\.displayScale) private var displayScale
    let file: String
    let url: URL
    @State private var shown: NSImage?      // 1800 px; the page's 720 px copy until that's in, so an arrow never shows a blank
    @State private var full: NSImage?
    @State private var pinchFrom: CGFloat?  // the zoom when a pinch began
    @State private var dragFrom: CGSize?    // the pan when a drag began
    static let gutter: CGFloat = 64, bar: CGFloat = 52, inset: CGFloat = 16

    init(file: String, url: URL) {
        self.file = file
        self.url = url
        _shown = State(initialValue: ThumbCache.shared.cached(url, 1800) ?? ThumbCache.shared.cached(url, 720))
    }

    /// The photo in an area: its size at fit, its zoom over fit, the most zoom, the zoom of actual pixels, its long side in pixels.
    private struct Zoom { var base: CGSize; var scale: CGFloat; var most: CGFloat; var one: CGFloat; var px: CGFloat
        var size: CGSize { CGSize(width: base.width * scale, height: base.height * scale) }
    }

    private func zoom(_ area: CGSize) -> Zoom? {
        guard let img = full ?? shown, img.size.width > 0, img.size.height > 0,
              area.width > 2 * Self.inset, area.height > 2 * Self.inset else { return nil }
        let fit = min((area.width - 2 * Self.inset) / img.size.width, (area.height - 2 * Self.inset) / img.size.height)
        let base = CGSize(width: img.size.width * fit, height: img.size.height * fit)
        // the photo's long side: the engine's record of it (the copy shown may be cut down), else the copy's
        let px = max(state.photos[file].map { CGFloat(max($0.w ?? 0, $0.h ?? 0)) } ?? 0, img.size.width, img.size.height)
        let one = px / displayScale / max(base.width, base.height)
        let most = max(2, 2 * one)
        return Zoom(base: base, scale: min(max(state.loupeScale, 1), most), most: most, one: one, px: px)
    }

    /// `p` kept so the photo never leaves a gap at the area's edge.
    private func clamp(_ p: CGSize, _ z: Zoom, _ area: CGSize) -> CGSize {
        let x = max(0, (z.size.width - area.width) / 2), y = max(0, (z.size.height - area.height) / 2)
        return CGSize(width: min(x, max(-x, p.width)), height: min(y, max(-y, p.height)))
    }

    /// Zoom to `s`, about the area's centre.
    private func set(_ s: CGFloat, _ z: Zoom, _ area: CGSize) {
        let new = min(max(s, 1), z.most), pan = clamp(state.loupePan, z, area)
        state.loupePan = new == 1 ? .zero : CGSize(width: pan.width * new / z.scale, height: pan.height * new / z.scale)
        state.loupeScale = new
    }

    /// + and −: double or halve, stopping at actual pixels on the way.
    private func step(_ up: Bool, _ z: Zoom) -> CGFloat {
        let next = up ? z.scale * 2 : z.scale / 2
        if up, z.scale < z.one - 0.001, next > z.one { return z.one }
        if !up, z.scale > z.one + 0.001, next < z.one { return z.one }
        return next
    }

    var body: some View {
        GeometryReader { geo in
            let area = CGSize(width: max(0, geo.size.width - 2 * Self.gutter), height: max(0, geo.size.height - Self.bar))
            let z = zoom(area)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    arrow(-1)
                    photo(z, area).frame(width: area.width, height: area.height).clipped()
                    arrow(1)
                }
                controls(z, area).frame(height: Self.bar)
            }
        }
        .task {   // the 1800 px copy; the cache answers at once for a photo seen before
            let u = url
            if let img = await Task.detached(priority: .userInitiated, operation: { ThumbCache.shared.load(u, 1800) }).value { shown = img }
        }
    }

    @ViewBuilder private func photo(_ z: Zoom?, _ area: CGSize) -> some View {
        if let z, let img = full ?? shown {
            let pan = clamp(state.loupePan, z, area)
            // more pixels on screen than the copy has, and the photo has more: load it whole (not cached: it's big)
            // (against the 1800 px copy even while the page's 720 px one stands in: at fit it never needs the whole photo; audit)
            let copy = max(1800, max(img.size.width, img.size.height))
            let wantFull = full == nil && max(z.size.width, z.size.height) * displayScale > copy + 1 && z.px > copy
            Image(nsImage: img).resizable().interpolation(.high)
                .frame(width: z.size.width, height: z.size.height)
                .offset(pan)
                .frame(width: area.width, height: area.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let from = dragFrom ?? pan
                        dragFrom = from
                        state.loupePan = clamp(CGSize(width: from.width + v.translation.width, height: from.height + v.translation.height), z, area)
                    }
                    .onEnded { _ in dragFrom = nil })
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { v in
                        let from = pinchFrom ?? z.scale
                        pinchFrom = from
                        set(from * v.magnification, z, area)
                    }
                    .onEnded { _ in pinchFrom = nil })
                .task(id: wantFull) {
                    guard wantFull else { return }
                    let u = url
                    full = await Task.detached(priority: .userInitiated, operation: { ThumbCache.shared.loadFullSize(u) }).value
                }
        } else {
            Rectangle().fill(Theme.hair).padding(Self.inset)
        }
    }

    /// Hidden at the page's first and last photo: the loupe stops there. A bare glyph (the owner, 2026-12-16: "they don't
    /// need a box around them"); the whole gutter beside the photo takes the click.
    private func arrow(_ by: Int) -> some View {
        let to = state.loupeNeighbour(by), name = by < 0 ? "Previous photo" : "Next photo"
        return Button { state.loupeGo(by) } label: {
            Text(by < 0 ? "\u{2190}" : "\u{2192}").font(Theme.mono(22)).frame(width: Self.gutter).frame(maxHeight: .infinity)
        }
        .buttonStyle(MonoButton())
        .opacity(to == nil ? 0 : 1)
        .disabled(to == nil)
        .accessibilityHidden(to == nil)
        .accessibilityLabel(to.map { "\(name), \($0)" } ?? name)
        .help(name)
        .frame(width: Self.gutter)
    }

    private func controls(_ z: Zoom?, _ area: CGSize) -> some View {
        let s = z?.scale ?? 1
        let percent = z.map { Int(($0.scale / $0.one * 100).rounded()) }
        return HStack(spacing: 8) {
            // bare, as the arrows (the owner, 2026-12-16), each in a hit area the size the boxed ones had
            Button { if let z { set(step(false, z), z, area) } } label: { Text("\u{2212}").font(Theme.mono(22)).frame(width: 36, height: 32) }
                .buttonStyle(MonoButton()).disabled(s <= 1)
                .accessibilityLabel("Zoom out")
            Text(percent.map { "\($0)%" } ?? "")
                .font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.bone)
                .frame(width: 52)
                .help("Of actual pixels")
                .accessibilityLabel(percent.map { "Zoom \($0) percent of actual pixels" } ?? "")
            Button { if let z { set(step(true, z), z, area) } } label: { Text("+").font(Theme.mono(22)).frame(width: 36, height: 32) }
                .buttonStyle(MonoButton()).disabled(z == nil || s >= (z?.most ?? 1))
                .accessibilityLabel("Zoom in")
            Button { if let z { set(1, z, area) } } label: { Text("Fit").padding(.horizontal, 14).frame(height: 32) }
                .buttonStyle(MonoButton()).disabled(s <= 1)
                .accessibilityLabel("Zoom to fit")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hair).frame(height: 1) }
    }
}
