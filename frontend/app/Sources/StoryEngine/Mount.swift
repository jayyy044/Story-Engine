import SwiftUI

/// A marker cross, drawn as two slightly curved strokes.
struct MarkerCross: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.10, y: r.minY + r.height * 0.14))
        p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.90, y: r.minY + r.height * 0.84),
                       control: CGPoint(x: r.minX + r.width * 0.56, y: r.minY + r.height * 0.42))
        p.move(to: CGPoint(x: r.minX + r.width * 0.87, y: r.minY + r.height * 0.12))
        p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.13, y: r.minY + r.height * 0.88),
                       control: CGPoint(x: r.minX + r.width * 0.46, y: r.minY + r.height * 0.54))
        return p
    }
}

/// The cross over a photo that's left out. Draws itself in, unless Reduce Motion is on.
struct MarkerOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat
    init(animated: Bool) { _drawn = State(initialValue: animated ? 0 : 1) }

    var body: some View {
        GeometryReader { geo in
            MarkerCross()
                .trim(from: 0, to: drawn)
                .stroke(Theme.paper, style: StrokeStyle(lineWidth: max(1.5, min(geo.size.width, geo.size.height) * 0.04),   // thin on a pile
                                                         lineCap: .round, lineJoin: .round))
        }
        .onAppear {
            guard drawn < 1 else { return }
            if reduceMotion { drawn = 1 } else { withAnimation(.easeOut(duration: 0.28)) { drawn = 1 } }
        }
        .allowsHitTesting(false)
    }
}

/// A small tag on a mount, a filled box either way (the owner, 2026-12-16: one family): "Top score" in Electric with
/// Paper text, "Flagged" in Signal with Night text (Paper on Signal is 1.13:1, unreadable; Night is 16.9:1).
struct Tag: View {
    let text: String
    var signal = false
    var body: some View {
        Text(text)
            .font(Theme.edge).tracking(Theme.monoTracking)
            .foregroundStyle(signal ? Theme.night : Theme.paper)
            .padding(.horizontal, 6).padding(.top, 3).padding(.bottom, 2)
            .background(Rectangle().fill(signal ? Theme.signal : Theme.electric))
            .fixedSize()
    }
}

/// One photo at its own shape, no frame or letterbox, and under it its name, then its score, tag and Leave out / Put back
/// (the owner, 2026-12-16, after mock B: "without the box"). As wide as PhotoRows proposes; the photo's height follows from
/// its aspect. Clicking the photo opens the loupe. A photo left out keeps its cross and dims. `tilt`: folded into its set's
/// pile (GroupRow): the photo only, at that tilt, taking no clicks. `onToggle`: before Leave out / Put back.
struct Mount: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false
    let file: String
    var tags: [Tag] = []
    var animateMarks = true
    var tilt: Double? = nil
    var onToggle: (() -> Void)? = nil

    private var leftOut: Bool { state.isLeftOut(file) }

    var body: some View {
        let piled = tilt != nil
        VStack(alignment: .leading, spacing: 10) {
            Button { state.loupe = file } label: {
                Color.clear.aspectRatio(state.aspect(file), contentMode: .fit)
                    .overlay {
                        Thumb(url: state.url(file), px: 720)
                            .saturation(leftOut ? 0 : 1)
                            .opacity(leftOut ? 0.45 : 1)
                    }
                    .overlay { if leftOut { MarkerOverlay(animated: animateMarks).padding(piled ? 4 : 14) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Look closer")
            .accessibilityLabel("Look closer at \(file)")
            .shadow(color: .black.opacity(piled ? 0.6 : 0), radius: 3, y: 1.5)   // on the pile, as the scan's pile (ScanPile)
            // the pointer over it lifts the photo off the page (the owner, 2026-12-16); with Reduce Motion, the shadow only
            .shadow(color: .black.opacity(hover && !piled ? 0.9 : 0), radius: hover ? 16 : 0, y: hover ? 9 : 0)
            .scaleEffect(hover && !piled && !reduceMotion ? 1.02 : 1)
            .offset(y: hover && !piled && !reduceMotion ? -3 : 0)
            .zIndex(hover ? 1 : 0)
            .onHover { h in withAnimation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.28)) { hover = h } }

            // two lines on every card, so a row's Leave outs line up: the name and its score, then the tag and Leave out
            // (the owner, 2026-12-16: on one line with the tag, Leave out wrapped under it on a portrait)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(file).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper).truncationMode(.middle)
                    Spacer(minLength: 0)
                    score
                }
                ViewThatFits(in: .horizontal) {   // a portrait too narrow for both: Leave out under the tag
                    HStack(spacing: 8) { marks; Spacer(minLength: 8); toggle }
                    VStack(alignment: .leading, spacing: 6) { marks; toggle }
                }
                .frame(minHeight: 20)
            }
            .lineLimit(1)
            .opacity(piled ? 0 : 1)
        }
        .rotationEffect(.degrees(tilt ?? 0), anchor: .topLeading)
        .allowsHitTesting(!piled)
        .accessibilityHidden(piled)
        .accessibilityElement(children: .contain)
        .accessibilityValue(leftOut ? "Left out" : "Kept")
    }

    @ViewBuilder private var score: some View {
        if let s = state.score(file) {
            Text(String(format: "%.2f", s)).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.bone)
                .fixedSize().help("Quality score, 0 to 1")
        }
    }

    private var marks: some View {
        HStack(spacing: 6) {
            ForEach(Array(tags.enumerated()), id: \.offset) { $0.element }
            if leftOut && tags.isEmpty {   // the cross already says it; a tag, when there is one, says more
                Text("Left out").font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper)
            }
        }
    }

    private var toggle: some View {
        Button(leftOut ? "Put back" : "Leave out") { onToggle?(); state.toggle(file) }
            .buttonStyle(MonoButton(font: Theme.sans(13, 500), tracking: 0))
            .fixedSize()
            .accessibilityLabel(leftOut ? "Put back \(file)" : "Leave out \(file)")
    }
}

/// Even rows (the owner, 2026-12-16, chosen over masonry; Apple Photos' rows): every photo in a row the same height, widths
/// by each photo's aspect, each row filling the width but the last, which keeps `height`. Nothing is cropped. Each subview
/// is a Mount tagged with its photo's aspect (`Aspect`): proposed its photo's width, it says how tall it is with its
/// caption, and a row is as tall as its tallest. `folded`: mock B's pile (GroupRow), each photo moved into the slot
/// `Slot` (0 on top; 3 and on sit under 2), `fan` spreading it on hover.
/// ponytail: not lazy, every photo of the page is laid out and loads its thumbnail; a LazyVStack of rows if a page ever
/// holds thousands.
struct PhotoRows: Layout {
    struct Aspect: LayoutValueKey { static let defaultValue: CGFloat = 1.5 }
    struct Slot: LayoutValueKey { static let defaultValue = 0 }
    var height: CGFloat
    var gap: CGFloat = 20
    var rowGap: CGFloat = 26
    var folded = false
    var fan = false

    /// Mock B (docs/design/flow/similar-images-options.html, `pile`): the photo height in the pile, the row it takes, each
    /// slot's offset and tilt (close to the scan's pile, ScanPlayer.angles), and the fan's spread and extra tilt.
    static let pileHeight: CGFloat = 40, pileRow: CGFloat = 48
    static let ox: [CGFloat] = [0, 9, 17], oy: [CGFloat] = [3, 0, 6], angles = [-1.5, 2, -2.5]
    static func angle(_ slot: Int, fan: Bool) -> Double { angles[min(slot, 2)] * (fan ? 1.6 : 1) }

    /// The rows for photos of these aspects in `width`: each a run of photos and their height. A row takes photos while,
    /// filling the width, it would still be taller than `height`, then ends where its height comes closer to `height`. The
    /// last row, if it couldn't fill the width, keeps `height`.
    static func rows(_ aspects: [CGFloat], width: CGFloat, height: CGFloat, gap: CGFloat) -> [(range: Range<Int>, height: CGFloat)] {
        func fill(_ r: Range<Int>) -> CGFloat { (width - gap * CGFloat(r.count - 1)) / aspects[r].reduce(0, +) }
        var out: [(range: Range<Int>, height: CGFloat)] = []
        var start = 0
        while start < aspects.count {
            var end = start + 1
            while end < aspects.count, fill(start..<end) > height { end += 1 }
            if width <= 0 || fill(start..<end) > height { out.append((start..<aspects.count, height)); break }   // the last row
            if end - 1 > start, fill(start..<end - 1) - height < height - fill(start..<end) { end -= 1 }
            out.append((start..<end, fill(start..<end)))
            start = end
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 1000
        if folded { return CGSize(width: width, height: Self.pileRow) }
        let rows = Self.rows(subviews.map { $0[Aspect.self] }, width: width, height: height, gap: gap)
        return CGSize(width: width, height: rows.reduce(0) { $0 + tallest($1, subviews) } + rowGap * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if folded {
            let p = Self.pileHeight, spread: CGFloat = fan ? 2.4 : 1
            let front = (subviews.first { $0[Slot.self] == 0 }?[Aspect.self] ?? 1.5) * p
            for s in subviews {
                let k = min(s[Slot.self], 2), w = s[Aspect.self] * p
                // the photos behind line up on the front one's right edge and stick out past it, so a narrow one never hides
                let x = (k > 0 ? max(0, front - w) : 0) + Self.ox[k] * spread
                s.place(at: CGPoint(x: b.minX + x, y: b.minY + Self.oy[k]), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: nil))
            }
            return
        }
        var y = b.minY
        for row in Self.rows(subviews.map { $0[Aspect.self] }, width: b.width, height: height, gap: gap) {
            var x = b.minX
            for i in row.range {
                let w = subviews[i][Aspect.self] * row.height
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: nil))
                x += w + gap
            }
            y += tallest(row, subviews) + rowGap
        }
    }

    private func tallest(_ row: (range: Range<Int>, height: CGFloat), _ subviews: Subviews) -> CGFloat {
        row.range.map { subviews[$0].sizeThatFits(ProposedViewSize(width: subviews[$0][Aspect.self] * row.height, height: nil)).height }.max() ?? 0
    }
}
