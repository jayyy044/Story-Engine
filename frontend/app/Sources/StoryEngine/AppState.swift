import AppKit
import Observation

/// Everything the window shows. One folder at a time. Choices are saved to
/// .story/choices.json after every change, so nothing is lost by closing or switching.
@MainActor @Observable
final class AppState {
    enum Phase: Equatable { case start, running, review, failed(String) }
    /// Similar images first, then flagged photos (the owner, 2026-12-15: a photo both a near-copy and flagged was reviewed
    /// twice; left out in its set, it is off the Flagged page). The title bar numbers the steps by this order.
    enum Step: Int, CaseIterable, Identifiable {
        case groups, flagged, summary
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .flagged: "Flagged photos"
            case .groups: "Similar images"
            case .summary: "Summary"
            }
        }
    }

    var phase: Phase = .start
    var step: Step = .groups {
        // made on arriving from Similar images, or the first time in a review; not from `left` as it changes (Leave out / Put
        // back on the page never adds or drops a card), and not again on coming back from Summary or clicking its own tab: a
        // set's photo left out on this page stays here, where it can be put back (it vanished as "left out in its set": audit)
        didSet {
            if oldValue == .groups && step.rawValue > oldValue.rawValue { saveSimilarNow() }   // leaving Similar images forward
            if step == .flagged, oldValue == .groups || !flaggedMade { flaggedShown = flaggedToReview(); flaggedMade = true }
            if step == .summary, oldValue != .summary { summaryShown = left.sorted() }
        }
    }
    /// The Flagged step's photos, fixed while it is open (set by `step`).
    private(set) var flaggedShown: [String] = []
    /// The Summary step's photos: those left out when it opened, fixed for the visit, so putting one back doesn't slide a
    /// different photo under the pointer (set by `step`; here, not in the step, so the loupe can go through them).
    private(set) var summaryShown: [String] = []
    private var flaggedMade = false     // flaggedShown is this review's (load resets it)
    var folder: URL?
    var total = 0           // photos the engine will read
    var player: ScanPlayer? // the scan screen's playback, while a scan runs and until its ending has slid away
    var replay = false      // --demo-scan: scans play the folder's recorded run instead of running the engine
    /// --scan / --demo-scan: the folder RootView scans at launch.
    static var launch: (folder: URL, replay: Bool)?
    var review: Review?
    var photos: [String: PhotoInfo] = [:]
    var left: Set<String> = []   // photos left out of the Story (never deleted)
    /// Sets of similar images the person has decided (the owner, 2026-12-16: "Keep all shouldn't be standard, it should be
    /// something the user clicks"). Nothing is left out of an undecided set, but neither of its buttons shows as chosen.
    var decided: Set<[String]> = [] {
        didSet { folded.formIntersection(decided) }   // an undecided set (Undo, its chosen button clicked again) never stays folded
    }
    /// Sets shown folded into a pile on Similar images (the owner, 2026-12-16, mock B "Piles"): a set folds after Keep all or
    /// Keep top score (GroupRow) and opens on a click. Not saved: a load folds every decided set, and only those.
    var folded: Set<[String]> = []
    var loupe: String? {         // photo open in the loupe
        didSet { if loupe != oldValue { loupeScale = 1; loupePan = .zero } }   // every photo opens at fit (the owner, 2026-12-16)
    }
    /// The loupe's zoom: magnification over fit (1) and pan in points. Here rather than in the view so --check-loupe can see
    /// it reset when the photo changes.
    var loupeScale: CGFloat = 1
    var loupePan: CGSize = .zero
    var saveError: String?
    /// The decisions store's quiet line ("Couldn't save your decisions …"); the recorder's onError sets it, nil on success.
    var storeError: String?
    /// Saves decisions to the store off the main thread. Set by App at startup, or by checks; nil saves nothing.
    var recorder: Recorder?
    /// How each photo of a decided set was last decided (spec): "hand" if it was toggled after its set's last button, else
    /// that button, "keep_all" or "keep_top", else "untouched" (its set decided by a toggle of another photo).
    private(set) var how: [String: String] = [:]
    /// The step each left-out photo was left out on: "similar" or "flagged".
    private(set) var removedOn: [String: String] = [:]
    /// This scan's row in the store, made at load; nil if review.json had no modification time (no store for this load).
    private var reviewRow: ReviewRow?
    /// `left` and `how` as of the load or the last save queued (the queue writes in order, so the last queued is what the
    /// store ends with): a mid-step save sends only photos that differ from it, or are `unsynced`. A save baseline, not
    /// undo state.
    private var saved: (left: Set<String>, how: [String: String]) = ([], [:])
    /// Files a save didn't write (it failed, or couldn't read them), until a later save writes them.
    private var unsynced: Set<String> = []
    private var loads = 0   // counts loads: a save queued before a load doesn't touch the new load's unsynced
    var autosave = true          // off for snapshots, which must not write into the folder
    weak var undo: UndoManager?
    private var runTask: Task<Void, Never>?
    private var runID = 0        // bumped by every scan/open/startOver; a finished run only applies if it still matches

    // MARK: opening a folder

    func chooseFolder() {
        guard phase != .running else { return }     // a scan can't be stopped (open refuses too)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder of photos from one event."
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// Shows the last review if the folder has one, else scans it.
    func open(_ url: URL) {
        guard phase != .running else { return }     // every way in (menu, drop): a scan can't be stopped
        flushMidStep()
        loupe = nil                  // a drop or Open Folder while the loupe is open: its photo is not in the new folder
        runTask?.cancel()
        runTask = nil
        player?.stop()
        player = nil
        runID += 1
        folder = url
        review = nil
        photos = [:]
        left = []
        decided = []
        undo?.removeAllActions()
        if StoryFiles.finished(url), (try? load()) != nil { return }
        scan()
    }

    /// Runs the engine on the folder, then shows its review.
    func scan() {
        flushMidStep()
        recorder?.waitUntilIdle()      // the engine rewrites embeddings.f32; a queued save still reads rows from it
        guard let folder else { return }
        Warm.cancel()                  // the scan loads the model and ONNX Runtime itself
        runTask?.cancel()
        runID += 1
        let id = runID
        total = StoryFiles.imageCount(folder)
        guard total > 0 else {
            phase = .failed("This folder has no JPEG, HEIC or PNG photos.")
            return
        }
        player?.stop()
        let p = ScanPlayer(total: total, folder: folder)
        player = p
        phase = .running
        ScanLog.t0 = Date()
        ScanLog.note("scan \(folder.path), \(total) photos\(replay ? ", replay" : "")")
        p.start()
        let replay = replay
        runTask = Task {
            do {
                let deliver: @MainActor ([PhotoInfo]) -> Void = { lines in if self.runID == id { p.arrive(lines) } }
                if replay { try await Engine.replay(folder: folder, photos: deliver) } else { try await Engine.run(folder: folder, photos: deliver) }
                guard runID == id else { return }
                try load(enter: false)         // the scan screen shows its ending; Continue goes on (continueToReview)
                p.finish(review!, scores: photos.compactMapValues(\.score))
            } catch {
                p.stop()
                guard runID == id else { return }
                if player === p { player = nil }
                switch error {
                case let e as Engine.Failure: phase = .failed(e.message)
                default: phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// The scan's Continue: into the first step. The player goes once the screen has slid away.
    func continueToReview() {
        step = .groups
        phase = .review
        let p = player
        Task {
            try? await Task.sleep(for: .seconds(1))
            if let p, player === p, phase == .review { p.stop(); player = nil }
        }
    }

    /// Reads review.json + photos.jsonl, and earlier choices if there are any. `enter`: show the review now.
    func load(enter: Bool = true) throws {
        guard let folder else { return }
        // Read everything first, then assign, so a failed read changes nothing.
        let p = try StoryFiles.loadPhotos(folder)
        var r = try StoryFiles.loadReview(folder).flaggingCloseCalls(p.compactMapValues(\.score))
        var removed: Set<String> = []
        var decidedSets: Set<Set<String>> = []   // by members, so a set listed in another order is still the same set
        var savedOn: [String: String] = [:], savedHow: [String: String] = [:]
        switch StoryFiles.loadChoices(folder) {
        case .some(.some(let c)):
            removed = Set(c.removed)
            decidedSets = Set(c.groups.filter(\.decided).map { Set($0.files) })
            savedOn = c.removedOn ?? [:]
            savedHow = c.how ?? [:]
        case .some(.none): if autosave { StoryFiles.setAsideUnreadableChoices(folder) }
        case .none: break
        }
        // A photo left out earlier that this review no longer lists (a rescan moved it out of the close calls, or above
        // the cut) stays flagged, so the choice stays visible and can be undone, not erased by the next save (audit).
        let listed = Set(r.flagged + r.groups.joined())
        let kept = removed.subtracting(listed).filter { p[$0] != nil }
            .sorted { (p[$0]?.score ?? 0, $0) < (p[$1]?.score ?? 0, $1) }
        if !kept.isEmpty { r = Review(median: r.median, flagBelow: r.flagBelow, flagRatio: r.flagRatio, scorer: r.scorer, flagged: r.flagged + kept, groups: r.groups) }
        let l = removed.intersection(Set(r.flagged + r.groups.joined()))
        // the scan's id is review.json's modification time: with none, this load skips the store (a made-up time would
        // be a new scan every load)
        let row = StoryFiles.modified(StoryFiles.review(folder)).map {
            ReviewRow(scanID: scanID(folder: folder, reviewModified: $0), folder: folder.path, scorer: r.scorer,
                      ratioUsed: r.flagRatio, startedTS: Int64(Date().timeIntervalSince1970))
        }
        review = r
        photos = p
        left = l
        // a set a rescan changed starts undecided again, unless one of its photos is left out: that was a choice (an old
        // choices.json has no `decided`; audit)
        decided = Set(r.groups.filter { decidedSets.contains(Set($0)) || !l.isDisjoint(with: $0) })
        // an old choices.json has no removedOn: a photo left out in a set was left out on Similar images, any other on
        // Flagged (as the Flagged list reads them). No how: SimilarRows derives it. An undecided set's photos have none.
        let inSets = Set(r.groups.joined()), undecidedMembers = Set(r.groups.filter { !decided.contains($0) }.joined())
        removedOn = Dictionary(uniqueKeysWithValues: l.map { ($0, savedOn[$0] ?? (inSets.contains($0) ? "similar" : "flagged")) })
        how = savedHow.filter { !undecidedMembers.contains($0.key) }
        saved = (l, how)
        unsynced = []
        loads += 1
        reviewRow = row
        if let row { recorder?.startReview(row) }
        folded = decided
        flaggedMade = false
        step = .groups
        if enter { phase = .review }
        saveError = nil
    }

    func startOver() {
        flushMidStep()
        runTask?.cancel()
        runTask = nil
        player?.stop()
        player = nil
        runID += 1
        phase = .start
        folder = nil
        review = nil
        photos = [:]
        left = []
        decided = []
        saveError = nil
        undo?.removeAllActions()
    }

    // MARK: decisions (each one undoable, each one saved)

    /// A photo of the folder. Without one (Other folder has just cleared it, and a review view still on screen draws once
    /// more before it goes: it crashed here, 2026-12-15) a path that loads nothing.
    func url(_ file: String) -> URL { (folder ?? URL(fileURLWithPath: "/nonexistent")).appendingPathComponent(file) }
    func score(_ file: String) -> Double? { photos[file]?.score }
    func isLeftOut(_ file: String) -> Bool { left.contains(file) }
    func isWeak(_ file: String) -> Bool { review?.flagged.contains(file) ?? false }

    /// Flagged photos not already left out in a set of similar images. Only set members are skipped: a flagged photo with no
    /// set left out on the Flagged page stays there on coming back, with its mark, so it can be put back where it was decided.
    func flaggedToReview() -> [String] {
        let inSets = Set((review?.groups ?? []).joined())
        return (review?.flagged ?? []).filter { !(inSets.contains($0) && left.contains($0)) }
    }

    /// Leave out or put back one photo. A photo of a set of similar images decides its set (the owner, 2026-12-16).
    func toggle(_ file: String) {
        change(left.contains(file) ? "Put Back" : "Leave Out") {
            if left.contains(file) { left.remove(file) } else { left.insert(file) }
            for g in review?.groups ?? [] where g.contains(file) {
                if decided.insert(g).inserted { for f in g { how[f] = "untouched" } }   // a set this decides: the rest untouched
            }
            how[file] = "hand"
        }
    }

    func isDecided(_ group: [String]) -> Bool { decided.contains(group) }

    /// A photo's width over its height, upright: photos.jsonl's w and h are the size after the EXIF rotation (backend
    /// setup.h; decode applies it as ThumbCache does), so a HEIC shot sideways is as tall as its thumbnail. 3:2 if unknown.
    func aspect(_ file: String) -> CGFloat {
        guard let p = photos[file], let w = p.w, let h = p.h, w > 0, h > 0 else { return 1.5 }
        return CGFloat(w) / CGFloat(h)
    }

    // MARK: the loupe

    /// The photos of the page the loupe was opened from, in the page's order: its arrows and the arrow keys go through them
    /// (the owner, 2026-12-16). The page can't change under the loupe, and each list holds while photos change on it. On
    /// Similar images only the open photo's set, top score first as GroupRow shows it ("it should just stay in the same
    /// set": the owner, 2026-12-16).
    var loupeOrder: [String] {
        switch step {
        case .groups: loupe.flatMap { f in review?.groups.first { $0.contains(f) } }.map(ordered) ?? []
        case .flagged: flaggedShown
        case .summary: summaryShown
        }
    }

    /// The photo `by` places from the loupe's, in loupeOrder; nil past either end (it stops there, no wrap).
    func loupeNeighbour(_ by: Int) -> String? {
        let order = loupeOrder
        guard let f = loupe, let i = order.firstIndex(of: f), order.indices.contains(i + by) else { return nil }
        return order[i + by]
    }

    func loupeGo(_ by: Int) { if let f = loupeNeighbour(by) { loupe = f } }

    /// The highest-scoring photo of a set.
    func top(in group: [String]) -> String? { SimilarRows.top(in: group, photos: photos) }

    /// A set's photos, top score first.
    func ordered(_ group: [String]) -> [String] {
        group.sorted { (score($0) ?? 0) > (score($1) ?? 0) }
    }

    func keepOnlyTop(_ group: [String]) {
        guard let top = top(in: group) else { return }
        change("Keep Top Score") {
            for f in group where f != top { left.insert(f) }
            left.remove(top)
            decided.insert(group)
            for f in group { how[f] = "keep_top" }
        }
    }

    /// The chosen button clicked again (the owner, 2026-12-16): the set back to undecided, every photo of it kept. Keep all
    /// left nothing out, so nothing else changes; Keep top score's photos come back. One undoable step, as any choice.
    func undecide(_ group: [String]) {
        change("Clear Choice") {
            left.subtract(group)
            decided.remove(group)
            for f in group { how[f] = nil }
        }
    }

    func keepAll(_ group: [String]) {
        change("Keep All") {   // on an undecided set it changes no photo, only the decision: saved and undoable all the same
            left.subtract(group)
            decided.insert(group)
            for f in group { how[f] = "keep_all" }
        }
    }

    func isOnlyTopKept(_ group: [String]) -> Bool { SimilarRows.onlyTopKept(group, top: top(in: group), left: left) }

    /// Photos that got a score: the ones that can go in a Story.
    var scoredCount: Int { photos.values.filter { $0.score != nil }.count }

    var currentChoices: Choices {
        Choices(
            flagged: (review?.flagged ?? []).map { .init(file: $0, removed: left.contains($0)) },
            groups: (review?.groups ?? []).map { g in .init(files: g, removed: g.filter { left.contains($0) }, decided: decided.contains(g)) },
            removed: left.sorted(), removedOn: removedOn, how: how)
    }

    /// Similar images' decided sets, built here and handed to the recorder, which hashes and saves them off the main thread
    /// (the scan's row first, in case it was lost to a store that didn't open). Nothing without a review, a recorder or
    /// the scan's row. A full save (leaving forward) replaces this scan's similar rows, so a set undecided since is gone;
    /// a mid-step one only upserts the clicked photos (how isn't untouched) changed since the load or the last save, or an
    /// earlier save didn't write, and sends nothing if none did (a quit right after opening a folder doesn't re-hash every
    /// decided set).
    func saveSimilarNow(midStep: Bool = false) {
        guard let recorder, let folder, let review, let reviewRow else { return }
        var rows = SimilarRows.build(review: review, photos: photos, left: left, decided: decided, how: how)
        if midStep {
            rows.removeAll { r in
                r.how == "untouched" || (!unsynced.contains(r.file)
                    && left.contains(r.file) == saved.left.contains(r.file) && how[r.file] == saved.how[r.file])
            }
            if rows.isEmpty { return }
        }
        saved = (left, how)
        let sent = Set(rows.map(\.file)), load = loads
        recorder.startReview(reviewRow)
        recorder.saveSimilar(SimilarSave(folder: folder, scanID: reviewRow.scanID, scorer: review.scorer, ratio: review.flagRatio,
                                         median: review.median, rows: rows, replace: !midStep)) { missed in
            // what it wrote is synced; what it didn't, the next mid-step save sends again
            if self.loads == load { self.unsynced.subtract(sent); self.unsynced.formUnion(missed) }
        }
    }

    /// Leaving part-way (quit, Other folder, Rescan, closing the window): Similar images' clicked photos save now. Only in
    /// review: during a scan or after a failed one, embeddings.f32 may be half-written. Phase 2 adds Flagged.
    func flushMidStep() { if phase == .review && step == .groups { saveSimilarNow(midStep: true) } }

    private typealias Choice = (Set<String>, Set<[String]>, [String: String], [String: String])   // left, decided, how, removedOn

    /// A choice: what's left out, which sets are decided, how and on which step, undone together.
    private func change(_ name: String, _ body: () -> Void) {
        let before: Choice = (left, decided, how, removedOn)
        body()
        let on = step == .groups ? "similar" : "flagged"
        for f in left.subtracting(before.0) { removedOn[f] = on }
        removedOn = removedOn.filter { left.contains($0.key) }
        guard before != (left, decided, how, removedOn) else { return }
        registerUndo(restoring: before, name)
        save()
    }

    private func registerUndo(restoring set: Choice, _ name: String) {
        guard let undo else { return }
        let now: Choice = (left, decided, how, removedOn)
        undo.registerUndo(withTarget: self) { state in
            MainActor.assumeIsolated {
                (state.left, state.decided, state.how, state.removedOn) = set
                state.registerUndo(restoring: now, name)   // makes Redo work
                state.save()
            }
        }
        undo.setActionName(name)
    }

    func save() {
        guard autosave, let folder, review != nil else { return }
        do {
            try StoryFiles.save(currentChoices, in: folder)
            saveError = nil
        } catch {
            saveError = "Couldn't save your choices to \(StoryFiles.choices(folder).path): \(error.localizedDescription)"
        }
    }

    func showChoicesInFinder() {
        guard let folder else { return }
        if !FileManager.default.fileExists(atPath: StoryFiles.choices(folder).path) { save() }
        NSWorkspace.shared.activateFileViewerSelecting([StoryFiles.choices(folder)])
    }
}
