import SwiftUI

/// Heading + one or two lines of plain explanation at the top of a step (Similar images has none: the owner, 2026-12-16).
struct StepHeader: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.heading).tracking(-0.96).foregroundStyle(Theme.paper)
            if let detail {
                Text(detail).font(Theme.body).foregroundStyle(Theme.bone)
                    .lineSpacing(3).frame(maxWidth: 660, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A step with nothing in it: an empty frame and a line of explanation.
struct EmptyStep: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 18) {
            Rectangle()
                .strokeBorder(Theme.bone.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: 180, height: 120)
            Text(title).font(Theme.heading).tracking(-0.96).foregroundStyle(Theme.paper)
            Text(detail).font(Theme.body).foregroundStyle(Theme.bone).multilineTextAlignment(.center)
                .frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The bar under every step: what's decided so far, and where to go next.
struct StepFooter<Primary: View>: View {
    @Environment(AppState.self) private var state
    let status: String
    var back: (() -> Void)? = nil
    @ViewBuilder let primary: () -> Primary

    var body: some View {
        HStack(spacing: 12) {
            Text(status).font(Theme.small).foregroundStyle(Theme.bone)
            if let err = state.saveError {
                Text(err).font(Theme.small).foregroundStyle(Theme.paper).lineLimit(2)
            }
            if let err = state.storeError {
                Text(err).font(Theme.small).foregroundStyle(Theme.paper).lineLimit(2)
            }
            Spacer()
            if let back { Button("Back", action: back).buttonStyle(QuietButton()) }
            primary()
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(Theme.night)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

private func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
/// Rounded up, so "below 0.58" stays true for a photo scoring 0.5732.
private func fmtUp(_ x: Double) -> String { String(format: "%.2f", (x * 100 - 1e-9).rounded(.up) / 100) }
/// Rounded down, so "no photo scores below 0.57" stays true.
private func fmtDown(_ x: Double) -> String { String(format: "%.2f", (x * 100 + 1e-9).rounded(.down) / 100) }

private func leftOutStatus(_ here: Int, of count: Int, total: Int) -> String {
    "Leaving out \(here) of \(count) here, \(total) in all"
}

// MARK: step 1

/// Where each set is in the page's view, kept as the page scrolls. A plain class, not observed: writing it on every scroll
/// redraws nothing.
@MainActor final class SetSpots {
    var tops: [[String]: CGFloat] = [:]   // each set's top, from the top of the view (negative: above it)
    var ends: [[String]: CGFloat] = [:]   // its end marker, likewise
    var view: CGFloat = 0                 // the view's height
    func above(_ g: [String]) -> Bool { (tops[g] ?? 0) < 0 }
}

struct GroupsStep: View {
    @Environment(AppState.self) private var state
    @State private var spots = SetSpots()
    static let page = "groups-page"

    // review is nil while this step slides out after Other folder (startOver clears it; the slide keeps the step on
    // screen): draw nothing then, rather than crash (it did, 2026-12-15).
    var body: some View {
        if let review = state.review { page(review) }
    }

    @ViewBuilder private func page(_ review: Review) -> some View {
        let groups = review.groups
        let inSets = groups.reduce(0) { $0 + $1.count }
        VStack(spacing: 0) {
            if groups.isEmpty {
                EmptyStep(title: "No similar images",
                          detail: "No two photos in this folder are close enough to be the same shot.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 30) {
                            StepHeader(title: groups.count == 1 ? "1 set of similar images" : "\(groups.count) sets of similar images")
                            ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
                                GroupRow(index: i, group: group, spots: spots)
                            }
                        }
                        .padding(.horizontal, 28).padding(.vertical, 26)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .coordinateSpace(.named(Self.page))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { spots.view = $0 }
                    // a set folding or opening above the view (its fold was pending as the page scrolled, or an Undo): its end
                    // stays where it was in the view, so what's on screen doesn't jump (the owner, 2026-12-16). GroupRow
                    // makes that change without animation. Asked again on the next turn, in case the first ask was
                    // measured before the new layout; if it wasn't, the second finds the page already there.
                    .onChange(of: state.folded) { old, new in
                        for g in old.symmetricDifference(new) where spots.above(g) && spots.view > 0 {
                            guard let end = spots.ends[g] else { continue }
                            let at = UnitPoint(x: 0, y: end / spots.view)
                            proxy.scrollTo(g, anchor: at)
                            DispatchQueue.main.async { proxy.scrollTo(g, anchor: at) }
                        }
                    }
                }
            }
            StepFooter(status: groups.isEmpty ? "Nothing to review here"
                       : leftOutStatus(groups.joined().filter(state.isLeftOut).count, of: inSets, total: state.left.count)) {
                Button("Next: flagged photos") { state.step = .flagged }
                    .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct GroupRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let group: [String]
    let spots: SetSpots
    @State private var pending: Task<Void, Never>?   // the fold after Keep all / Keep top score
    @State private var fan = false                   // the pointer is on the pile
    private static let move = Animation.timingCurve(0.19, 1, 0.22, 1, duration: 0.48)

    /// A set starts undecided: nothing left out, neither button chosen, both clickable (the owner, 2026-12-16). Once decided
    /// (either button, or Leave out / Put back on one of its photos), the button that matches what's kept shows as chosen;
    /// a mix that matches neither chooses neither. The chosen one clicked again makes the set undecided again (the owner,
    /// 2026-12-16). Keep all and Keep top score fold the set into a pile once the choice shows (mock B); the pile or the
    /// set's name opens it, and the name of an open, decided set folds it.
    var body: some View {
        let top = state.top(in: group)
        let kept = group.filter { !state.isLeftOut($0) }.count
        let decided = state.isDecided(group)
        let all = decided && kept == group.count, onlyTop = decided && state.isOnlyTopKept(group)
        let folded = state.folded.contains(group)
        let shots = group.count == 1 ? "1 shot" : "\(group.count) shots"
        let order = state.ordered(group)
        // the pile's order (mock B): the kept photos first, so what's kept is on top
        let piled = order.filter { !state.isLeftOut($0) } + order.filter(state.isLeftOut)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button { if decided { fold(!folded) } } label: {
                    Text("Set \(index + 1)").font(Theme.sans(17, 500)).foregroundStyle(Theme.paper)
                }
                .buttonStyle(.plain)
                .help(!decided ? "" : folded ? "Show the photos" : "Fold the set")
                .accessibilityValue(!decided ? "" : folded ? "Folded" : "Open")
                Text(!decided ? "\(shots), not decided yet" : kept == group.count ? "\(shots), keeping all" : "\(shots), keeping \(kept)")
                    .font(Theme.small).foregroundStyle(Theme.bone)
                Spacer()
                Button("Keep all") { choose(all ? state.undecide : state.keepAll) }
                    .buttonStyle(QuietButton(chosen: all))
                    .accessibilityLabel(all ? "Undo keep all in set \(index + 1)" : "Keep all in set \(index + 1)")
                    .accessibilityAddTraits(all ? .isSelected : [])
                Button("Keep top score") { choose(onlyTop ? state.undecide : state.keepOnlyTop) }
                    .buttonStyle(QuietButton(chosen: onlyTop))
                    .accessibilityLabel(onlyTop ? "Undo keep top score in set \(index + 1)" : "Keep only the top score in set \(index + 1)")
                    .accessibilityAddTraits(onlyTop ? .isSelected : [])
            }
            PhotoRows(height: 230, folded: folded, fan: fan) {
                ForEach(order, id: \.self) { f in
                    let slot = piled.firstIndex(of: f) ?? 0
                    Mount(file: f, tags: tags(f, top: top), tilt: folded ? PhotoRows.angle(slot, fan: fan) : nil) {
                        pending?.cancel()   // Leave out / Put back decides the set but doesn't fold it
                    }
                    .opacity(folded && slot > 2 ? 0 : 1)   // a pile of 3
                    .zIndex(folded ? Double(10 - slot) : 0)
                    .layoutValue(key: PhotoRows.Aspect.self, value: state.aspect(f))
                    .layoutValue(key: PhotoRows.Slot.self, value: slot)
                }
            }
            .overlay(alignment: .topLeading) {
                if folded {   // the pile's click area (mock B's, a little past the photos)
                    Button { fold(false) } label: { Color.clear.frame(width: 150, height: 60).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .offset(x: -6, y: -6)
                        .onHover { on in if !reduceMotion { withAnimation(.timingCurve(0.19, 1, 0.22, 1, duration: 0.28)) { fan = on } } }
                        .help("Show the photos")
                        .accessibilityLabel("Show the photos in set \(index + 1)")
                }
            }
            Color.clear.frame(height: 0).id(group)   // the set's end: GroupsStep keeps it in place when the set folds above the view
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(GroupsStep.page)).minY } action: { spots.ends[group] = $0 }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(GroupsStep.page)).minY } action: { spots.tops[group] = $0 }
    }

    /// A flagged top score shows both: each says something the other doesn't (the owner, 2026-12-16). The caption's
    /// second line puts Leave out under them when a narrow photo can't fit all three.
    private func tags(_ f: String, top: String?) -> [Tag] {
        (f == top ? [Tag(text: "Top score")] : []) + (state.isWeak(f) ? [Tag(text: "Flagged", signal: true)] : [])
    }

    /// Folds or opens the set on the app's curve; at once with Reduce Motion, or when the set's top is above the view (the
    /// page keeps its place then: GroupsStep).
    private func fold(_ on: Bool) {
        pending?.cancel()
        pending = nil
        withAnimation(reduceMotion || spots.above(group) ? nil : Self.move) {
            if on { state.folded.insert(group) } else { state.folded.remove(group) }
        }
    }

    /// Keep all, Keep top score, or the chosen one again. On a pile the photos re-sort under the pointer (what's kept on
    /// top); an undecided set opens (AppState.decided). Otherwise the set folds once the choice shows (the mock's 450 ms).
    private func choose(_ action: ([String]) -> Void) {
        pending?.cancel()
        pending = nil
        let wasFolded = state.folded.contains(group)
        withAnimation(wasFolded && !reduceMotion ? Self.move : nil) { action(group) }
        guard state.isDecided(group), !state.folded.contains(group) else { return }
        pending = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, state.isDecided(group) else { return }
            fold(true)
        }
    }
}

// MARK: step 2

struct FlaggedStep: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let review = state.review { page(review) }     // nil during a change of folder (as GroupsStep)
    }

    /// The flagged photos not already left out in their set (AppState.flaggedShown, fixed while the step is open); the
    /// header still counts every flagged photo and says how many it skips.
    @ViewBuilder private func page(_ review: Review) -> some View {
        let all = review.flagged.count
        let flagged = state.flaggedShown
        let skipped = all - flagged.count
        VStack(spacing: 0) {
            if all == 0 {
                EmptyStep(title: "No flagged photos",
                          detail: "No photo scores below \(fmtDown(review.flagBelow)) or just above it. A typical photo in this folder scores \(fmt(review.median)).")
            } else if flagged.isEmpty {
                EmptyStep(title: "No flagged photos left to review",
                          detail: (all == 1 ? "The flagged photo was already left out in its set"
                                   : all == 2 ? "Both flagged photos were already left out in their sets"
                                   : "All \(all) flagged photos were already left out in their sets")
                          + " of similar images. Nothing is deleted from your folder.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        StepHeader(
                            title: all == 1 ? "1 photo was flagged" : "\(all) photos were flagged",
                            detail: (all == 1 ? "It scores" : "They score") + " below \(fmtUp(review.flagBelow)), or just above it; a typical photo here scores \(fmt(review.median)). The score reads blur, noise and exposure, not taste. "
                                + (skipped == 0 ? "" : skipped == 1 ? "1 was already left out in its set of similar images, so it isn't shown here. "
                                   : "\(skipped) were already left out in their sets of similar images, so they aren't shown here. ")
                                + "Leave out the ones you don't want. Nothing is deleted from your folder.")
                        PhotoRows(height: 230) {   // even rows, as Similar images (the owner, 2026-12-16: "one theme everywhere")
                            ForEach(flagged, id: \.self) { f in Mount(file: f).layoutValue(key: PhotoRows.Aspect.self, value: state.aspect(f)) }
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            StepFooter(status: flagged.isEmpty ? "Nothing to review here"
                       : leftOutStatus(flagged.filter(state.isLeftOut).count, of: flagged.count, total: state.left.count),
                       back: { state.step = .groups }) {
                Button("Next: summary") { state.step = .summary }
                    .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: step 3

struct SummaryStep: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let shown = state.summaryShown   // fixed for the visit (AppState.step)
        let total = state.scoredCount
        let leftOut = state.left.count
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    StepHeader(
                        title: "Using \(total - leftOut) of \(total) photos",
                        detail: leftOut == 0
                            ? "You haven't left anything out. Your choices are saved as you go, and nothing is deleted from your folder."
                            : "\(leftOut) left out. Your choices are saved as you go, and nothing is deleted from your folder. Changed your mind? Put a photo back.")
                    if !shown.isEmpty {
                        PhotoRows(height: 160) {   // even rows, smaller: a list of what's left out
                            ForEach(shown, id: \.self) { f in
                                Mount(file: f, animateMarks: false).layoutValue(key: PhotoRows.Aspect.self, value: state.aspect(f))
                            }
                        }
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            StepFooter(status: state.saveError == nil ? "Saved" : "Not saved", back: { state.step = .flagged }) {
                Button("Show in Finder") { state.showChoicesInFinder() }
                    .buttonStyle(QuietButton())
                    .help("The choices file, .story/choices.json, in your photo folder")
                Button("Review another folder") { state.startOver() }
                    .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
        }
    }
}
