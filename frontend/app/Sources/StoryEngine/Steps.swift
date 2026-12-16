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

struct GroupsStep: View {
    @Environment(AppState.self) private var state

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
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        StepHeader(title: groups.count == 1 ? "1 set of similar images" : "\(groups.count) sets of similar images")
                        ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
                            GroupRow(index: i, group: group)
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
    let index: Int
    let group: [String]

    /// A set starts undecided: nothing left out, neither button chosen, both clickable (the owner, 2026-12-16). Once decided
    /// (either button, or Leave out / Put back on one of its photos), the button that matches what's kept shows as chosen;
    /// a mix that matches neither chooses neither.
    var body: some View {
        let top = state.top(in: group)
        let kept = group.filter { !state.isLeftOut($0) }.count
        let decided = state.isDecided(group)
        let all = decided && kept == group.count, onlyTop = decided && state.isOnlyTopKept(group)
        let shots = group.count == 1 ? "1 shot" : "\(group.count) shots"
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Set \(index + 1)").font(Theme.sans(17, 500))
                    .foregroundStyle(Theme.paper)
                Text(!decided ? "\(shots), not decided yet" : kept == group.count ? "\(shots), keeping all" : "\(shots), keeping \(kept)")
                    .font(Theme.small).foregroundStyle(Theme.bone)
                Spacer()
                Button("Keep all") { state.keepAll(group) }
                    .buttonStyle(QuietButton(chosen: all))
                    .accessibilityLabel("Keep all in set \(index + 1)")
                    .accessibilityAddTraits(all ? .isSelected : [])
                Button("Keep top score") { state.keepOnlyTop(group) }
                    .buttonStyle(QuietButton(chosen: onlyTop))
                    .accessibilityLabel("Keep only the top score in set \(index + 1)")
                    .accessibilityAddTraits(onlyTop ? .isSelected : [])
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 250), spacing: 14)],
                      alignment: .leading, spacing: 14) {
                ForEach(state.ordered(group), id: \.self) { f in
                    // one tag, so the row never wraps (two pushed Leave out onto a second line: audit); a flagged top score
                    // shows Flagged: the set is ordered top score first, so the top one is still the first
                    var tags: [Tag] = []
                    if state.isWeak(f) { tags.append(Tag(text: "Flagged", solid: false)) } else if f == top { tags.append(Tag(text: "Top score")) }
                    return Mount(file: f, photoHeight: 160, tags: tags)
                }
            }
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 18)],
                                  alignment: .leading, spacing: 18) {
                            ForEach(flagged, id: \.self) { f in Mount(file: f) }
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 14)],
                                  alignment: .leading, spacing: 14) {
                            ForEach(shown, id: \.self) { f in Mount(file: f, photoHeight: 120, animateMarks: false) }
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
