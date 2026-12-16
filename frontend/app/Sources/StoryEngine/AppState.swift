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
            if step == .flagged, oldValue == .groups || !flaggedMade { flaggedShown = flaggedToReview(); flaggedMade = true }
        }
    }
    /// The Flagged step's photos, fixed while it is open (set by `step`).
    private(set) var flaggedShown: [String] = []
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
    var loupe: String?           // photo open in the loupe
    var saveError: String?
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
        undo?.removeAllActions()
        if StoryFiles.finished(url), (try? load()) != nil { return }
        scan()
    }

    /// Runs the engine on the folder, then shows its review.
    func scan() {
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
        switch StoryFiles.loadChoices(folder) {
        case .some(.some(let c)): removed = Set(c.removed)
        case .some(.none): if autosave { StoryFiles.setAsideUnreadableChoices(folder) }
        case .none: break
        }
        // A photo left out earlier that this review no longer lists (a rescan moved it out of the close calls, or above
        // the cut) stays flagged, so the choice stays visible and can be undone, not erased by the next save (audit).
        let listed = Set(r.flagged + r.groups.joined())
        let kept = removed.subtracting(listed).filter { p[$0] != nil }
            .sorted { (p[$0]?.score ?? 0, $0) < (p[$1]?.score ?? 0, $1) }
        if !kept.isEmpty { r = Review(median: r.median, flagBelow: r.flagBelow, flagged: r.flagged + kept, groups: r.groups) }
        let l = removed.intersection(Set(r.flagged + r.groups.joined()))
        review = r
        photos = p
        left = l
        flaggedMade = false
        step = .groups
        if enter { phase = .review }
        saveError = nil
    }

    func startOver() {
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

    func toggle(_ file: String) {
        change(left.contains(file) ? "Put Back" : "Leave Out") {
            if left.contains(file) { left.remove(file) } else { left.insert(file) }
        }
    }

    /// The highest-scoring photo of a set.
    func top(in group: [String]) -> String? { group.max { (score($0) ?? 0) < (score($1) ?? 0) } }

    /// A set's photos, top score first.
    func ordered(_ group: [String]) -> [String] {
        group.sorted { (score($0) ?? 0) > (score($1) ?? 0) }
    }

    func keepOnlyTop(_ group: [String]) {
        guard let top = top(in: group) else { return }
        change("Keep Top Score") {
            for f in group where f != top { left.insert(f) }
            left.remove(top)
        }
    }

    func keepAll(_ group: [String]) {
        change("Keep All") { left.subtract(group) }
    }

    func isOnlyTopKept(_ group: [String]) -> Bool {
        guard let top = top(in: group) else { return false }
        return !left.contains(top) && group.allSatisfy { $0 == top || left.contains($0) }
    }

    /// Photos that got a score: the ones that can go in a Story.
    var scoredCount: Int { photos.values.filter { $0.score != nil }.count }

    var currentChoices: Choices {
        Choices(
            flagged: (review?.flagged ?? []).map { .init(file: $0, removed: left.contains($0)) },
            groups: (review?.groups ?? []).map { g in .init(files: g, removed: g.filter { left.contains($0) }) },
            removed: left.sorted())
    }

    private func change(_ name: String, _ body: () -> Void) {
        let before = left
        body()
        guard before != left else { return }
        registerUndo(restoring: before, name)
        save()
    }

    private func registerUndo(restoring set: Set<String>, _ name: String) {
        guard let undo else { return }
        let now = left
        undo.registerUndo(withTarget: self) { state in
            MainActor.assumeIsolated {
                state.left = set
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
