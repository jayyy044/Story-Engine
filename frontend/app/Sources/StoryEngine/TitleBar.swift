import SwiftUI

/// The title bar (hidden system title bar), in the mono style. Start screen: nothing but the window's buttons. While a scan
/// runs and after: the folder's name in the centre. In review, the steps on the left and Rescan and Other folder on the
/// right. No motion control: motion follows the system's Reduce Motion setting. The logo lives in the Dock, the app icon
/// and About, not here.
struct TitleBar: View {
    @Environment(AppState.self) private var state
    /// Room for the window's close/minimise/zoom buttons.
    static let windowButtons: CGFloat = 78
    static let height: CGFloat = 40
    /// The row the content sits on, centred on the window's close/minimise/zoom buttons (a 28 pt system title bar).
    static let row: CGFloat = 28
    /// Room under the row before the bar's hairline.
    static let under: CGFloat = 4

    var body: some View {
        Row {
            HStack(spacing: 18) {
                if state.phase == .review {
                    ForEach(AppState.Step.allCases) { s in
                        if s.rawValue > 0 { Self.divider }
                        step(s)
                    }
                }
            }
            .padding(.leading, Self.windowButtons)
            HStack(spacing: 0) {   // a view even when empty (a Group's children would be the layout's own)
                if state.phase != .start, let folder = state.folder {
                    // "Folder: <name>" (the owner's ask, 2026-12-15) where it fits; else the name, whole, then truncated in
                    // the middle given 80 pt or more; else nothing (a fixed "Folder: " ran into the steps at the minimum
                    // width, and a name cut to "f…r" says nothing: audit)
                    ViewThatFits(in: .horizontal) {
                        Text("Folder: \(folder.lastPathComponent)").lineLimit(1)
                        Text(folder.lastPathComponent).lineLimit(1)
                        Text(folder.lastPathComponent).lineLimit(1).truncationMode(.middle).frame(idealWidth: 80)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .help(folder.path)
                }
            }
            .font(Theme.edge).tracking(Theme.monoTracking)
            .foregroundStyle(Theme.bone)
            .accessibilityElement(children: .combine)
            HStack(spacing: 16) {
                if state.phase == .review {
                    Button("Rescan") { state.scan() }
                        .buttonStyle(MonoButton())
                        .help("Score the photos again, for example after adding photos")
                    Self.divider
                    Button("Other folder") { state.startOver() }
                        .buttonStyle(MonoButton())
                        .help("Review a different folder; your choices here stay saved")
                }
            }
            .padding(.trailing, 56)
        }
        .frame(height: Self.row)
        // the hairline closes the bar a little under the row (`under`), the row's items level with the window's buttons
        // (the owner, 2026-12-15: centred, then "a bit more padding" below); the band below it, to `height`, stays Night
        // (the layout under the bar is unchanged)
        .padding(.bottom, Self.under)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hair).frame(height: 1) }
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .top)
    }

    /// Left, centre, right: the sides at their own widths, the centre centred on the window in what the wider side leaves
    /// on both, so a long folder name truncates in the middle and never reaches the steps or the buttons.
    private struct Row: Layout {
        static let gap: CGFloat = 24
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }
        func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let l = subviews[0].sizeThatFits(.unspecified), r = subviews[2].sizeThatFits(.unspecified)
            subviews[0].place(at: CGPoint(x: b.minX, y: b.midY), anchor: .leading, proposal: ProposedViewSize(l))
            subviews[2].place(at: CGPoint(x: b.maxX, y: b.midY), anchor: .trailing, proposal: ProposedViewSize(r))
            let room = max(0, b.width - 2 * (max(l.width, r.width) + Self.gap))
            subviews[1].place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: ProposedViewSize(width: room, height: b.height))
        }
    }

    /// Between the steps, and between Rescan and Other folder.
    static var divider: some View { Rectangle().fill(Theme.rule).frame(width: 1, height: 12) }

    private func step(_ step: AppState.Step) -> some View {
        let current = state.step == step
        return Button { state.step = step } label: {
            Text("\(step.rawValue + 1) \(step.title)")
                .font(Theme.edge).tracking(Theme.monoTracking)
                .foregroundStyle(current ? Theme.paper : Theme.bone)
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) { if current { Rectangle().fill(Theme.paper).frame(height: 1) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(step.rawValue + 1), \(step.title)")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
