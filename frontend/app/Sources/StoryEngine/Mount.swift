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
                .stroke(Theme.paper, style: StrokeStyle(lineWidth: max(4, min(geo.size.width, geo.size.height) * 0.04),
                                                         lineCap: .round, lineJoin: .round))
        }
        .onAppear {
            guard drawn < 1 else { return }
            if reduceMotion { drawn = 1 } else { withAnimation(.easeOut(duration: 0.28)) { drawn = 1 } }
        }
        .allowsHitTesting(false)
    }
}

/// A small tag on a mount: "Top score" (solid Electric, Paper text) or "Flagged" (Signal, outlined).
struct Tag: View {
    let text: String
    var solid = true
    var body: some View {
        Text(text)
            .font(Theme.edge).tracking(Theme.monoTracking)
            .foregroundStyle(solid ? Theme.paper : Theme.signal)
            .padding(.horizontal, 6).padding(.top, 3).padding(.bottom, 2)
            .background(Rectangle().fill(solid ? Theme.electric : Color.clear))
            .overlay(Rectangle().strokeBorder(solid ? Color.clear : Theme.signal))
            .fixedSize()
    }
}

/// One photo in a hairline frame, with a fixed photo window. Clicking the photo
/// opens the loupe; the button underneath leaves it out (or puts it back).
struct Mount: View {
    @Environment(AppState.self) private var state
    let file: String
    var photoHeight: CGFloat = 220
    var tags: [Tag] = []
    var animateMarks = true

    private var leftOut: Bool { state.isLeftOut(file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { state.loupe = file } label: {
                Thumb(url: state.url(file), px: 720)
                    .frame(maxWidth: .infinity)
                    .frame(height: photoHeight)
                    .background(Theme.hair)
                    .saturation(leftOut ? 0 : 1)
                    .opacity(leftOut ? 0.45 : 1)
                    .overlay { if leftOut { MarkerOverlay(animated: animateMarks).padding(14) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Look closer")
            .accessibilityLabel("Look closer at \(file)")

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(file).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper).lineLimit(1).truncationMode(.middle)
                if let s = state.score(file) {
                    Text(String(format: "%.2f", s)).font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.bone)
                        .help("Quality score, 0 to 1")
                }
            }
            HStack(spacing: 6) {
                ForEach(Array(tags.enumerated()), id: \.offset) { $0.element }
                if leftOut && tags.isEmpty {   // the cross and border already say it; with a tag beside it "Put back" wrapped
                    Text("Left out").font(Theme.edge).tracking(Theme.monoTracking).foregroundStyle(Theme.paper)
                }
                Spacer(minLength: 4)
                Button(leftOut ? "Put back" : "Leave out") { state.toggle(file) }
                    .buttonStyle(.borderless)
                    .font(Theme.sans(13, 500))
                    .foregroundStyle(Theme.paper)
                    .accessibilityLabel(leftOut ? "Put back \(file)" : "Leave out \(file)")
            }
            .lineLimit(1)
            .frame(minHeight: 18)
        }
        .padding(10)
        .background(Theme.night)
        .overlay(Rectangle().strokeBorder(leftOut ? Theme.paper.opacity(0.55) : Theme.rule, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityValue(leftOut ? "Left out" : "Kept")
    }
}
