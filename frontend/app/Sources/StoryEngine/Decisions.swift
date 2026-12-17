import CryptoKit
import Foundation

/// A photo's decision before its photo_id and embedding are known (they are read on the Recorder's queue).
struct PendingRow {
    var file: String; var decision: String; var how: String
    var setIndex: Int; var setSize: Int; var setTop: Bool; var score: Double; var emb: Int?
}

/// One save of Similar images: the decided sets' rows and what they share. `replace`: a full leave-forward save, which
/// replaces this scan's similar rows (so a set undecided since is gone), sparing those of a file it can't read; a mid-step
/// save only upserts.
struct SimilarSave {
    var folder: URL; var scanID: String; var scorer: String; var ratio: Double; var median: Double; var rows: [PendingRow]
    var replace = false
}

/// A scan's id: the folder's absolute path and review.json's modification time in Unix milliseconds.
func scanID(folder: URL, reviewModified: Date) -> String {
    "\(folder.path)@\(Int64((reviewModified.timeIntervalSince1970 * 1000).rounded(.down)))"
}

enum SimilarRows {
    /// A set's highest-scoring photo, the one Keep top score keeps (a tie goes to the first listed). AppState and the saved
    /// rows both use this, so the page and set_top can't disagree.
    static func top(in set: [String], photos: [String: PhotoInfo]) -> String? {
        set.max { (photos[$0]?.score ?? 0) < (photos[$1]?.score ?? 0) }
    }

    /// Only `top` kept: the state Keep top score leaves.
    static func onlyTopKept(_ set: [String], top: String?, left: Set<String>) -> Bool {
        guard let top else { return false }
        return !left.contains(top) && set.allSatisfy { $0 == top || left.contains($0) }
    }

    /// Every scored member of every decided set, `setIndex` its place in review.json's groups. `how` is the photo's own if
    /// it has one, else (an old choices.json without how) the set's state: all kept is keep_all, only the top kept
    /// keep_top, anything else hand.
    static func build(review: Review, photos: [String: PhotoInfo], left: Set<String>, decided: Set<[String]>,
                      how: [String: String]) -> [PendingRow] {
        var out: [PendingRow] = []
        for (i, g) in review.groups.enumerated() where decided.contains(g) {
            guard let top = top(in: g, photos: photos) else { continue }
            let setHow = left.isDisjoint(with: g) ? "keep_all" : onlyTopKept(g, top: top, left: left) ? "keep_top" : "hand"
            for f in g {
                guard let p = photos[f], let score = p.score else { continue }
                out.append(PendingRow(file: f, decision: left.contains(f) ? "dropped" : "kept", how: how[f] ?? setHow,
                                      setIndex: i, setSize: g.count, setTop: f == top, score: score, emb: p.emb))
            }
        }
        return out
    }
}

/// Writes decisions to the store from its own serial queue, in the order asked: hashing, embedding reads and SQLite never
/// run on the caller's thread. Each job reports to `onError` on main: the error copy, or nil on success (a damaged store's
/// notice instead, the first time). A store that didn't open is tried again by the next job; a failed write isn't retried.
final class Recorder: @unchecked Sendable {
    /// Checks only: files actually hashed (the cache works if it doesn't grow).
    private(set) var hashCount = 0

    private let queue = DispatchQueue(label: "afterimg.recorder")
    private let storeURL: URL, busyMillis: Int32
    private let onError: @MainActor (String?) -> Void
    // only on the queue
    private var store: DecisionStore?
    private var notice: String?   // a damaged store's notice, until a job succeeds and reports it
    private struct FileKey: Hashable { let path: String; let size: Int; let modified: Date }
    private var hashes: [FileKey: String] = [:]

    /// Returns at once: the store opens on the queue (its quick_check reads the whole file).
    init(storeURL: URL, busyMillis: Int32 = 5000, onError: @escaping @MainActor (String?) -> Void) {
        self.storeURL = storeURL; self.busyMillis = busyMillis; self.onError = onError
        queue.async { _ = self.openStore() }
    }

    func startReview(_ r: ReviewRow) { run { try $0.startReview(r) } }

    /// Hashes each row's file (one that can't be read is skipped) and copies its embeddings.f32 row (one short or missing
    /// is left out, the decision still saved), then writes it all in one transaction. A replace spares a skipped file's rows.
    /// `done` gets, on main, the files it didn't write: every one if the store didn't open or the write failed, else those
    /// skipped.
    func saveSimilar(_ s: SimilarSave, done: (@MainActor (_ missed: [String]) -> Void)? = nil) {
        func tell(_ missed: [String]) { if let done { DispatchQueue.main.async { MainActor.assumeIsolated { done(missed) } } } }
        run(failed: { tell(s.rows.map(\.file)) }) { store in
            let n = DecisionStore.embeddingBytes
            let embFile = try? FileHandle(forReadingFrom: StoryFiles.dir(s.folder).appendingPathComponent("embeddings.f32"))
            defer { try? embFile?.close() }
            let ts = Int64(Date().timeIntervalSince1970)
            var decisions: [DecisionRow] = [], at: [String: Int] = [:], vecs: [(photoID: String, scorer: String, vec: Data)] = []
            var skipped: [String] = []
            for r in s.rows {
                guard let id = self.photoID(s.folder.appendingPathComponent(r.file)) else { skipped.append(r.file); continue }
                let row = DecisionRow(
                    photoID: id, step: "similar", decision: r.decision, how: r.how, folder: s.folder.path, file: r.file,
                    scanID: s.scanID, scorer: s.scorer, ratioUsed: s.ratio, score: r.score, median: s.median,
                    x: s.median > 0 ? r.score / s.median : 0, setIndex: r.setIndex, setSize: r.setSize, setTop: r.setTop, ts: ts)
                // identical bytes are one photo: one row, a kept copy winning over a dropped one (else the later row), so
                // the tie Keep top score breaks doesn't store kept content as dropped
                if let i = at[id] {
                    if row.decision == "kept" || decisions[i].decision == "dropped" { decisions[i] = row }
                } else {
                    at[id] = decisions.count
                    decisions.append(row)
                }
                // write refuses the whole batch for a vec that isn't n bytes, so only a whole row goes in
                if let i = r.emb, i >= 0, i < Int.max / n, let embFile, (try? embFile.seek(toOffset: UInt64(i * n))) != nil,
                   let v = try? embFile.read(upToCount: n), v.count == n {
                    vecs.append((id, s.scorer, v))
                }
            }
            // a file it couldn't read (an ejected card, a sleeping drive, deleted): the replace spares its earlier row
            try store.write(decisions: decisions, embeddings: vecs,
                            replacing: s.replace ? (step: "similar", scanID: s.scanID, keepFiles: skipped) : nil)
            tell(skipped)
        }
    }

    /// Blocks the caller until every job queued so far is done.
    func waitUntilIdle() { queue.sync {} }

    /// `failed` runs on the queue if the store didn't open or the job threw.
    private func run(failed: (() -> Void)? = nil, _ job: @escaping (DecisionStore) throws -> Void) {
        queue.async {
            guard let store = self.openStore() else { failed?(); return }
            do {
                try job(store)
                self.report(self.notice)
                self.notice = nil
            } catch {
                self.report(error.localizedDescription)   // StoreError's text is the error copy
                failed?()
            }
        }
    }

    /// On the queue: the store, opened if it isn't yet; nil (reported) if it can't be.
    private func openStore() -> DecisionStore? {
        if store == nil {
            do {
                store = try DecisionStore(url: storeURL, busyMillis: busyMillis)
                notice = store?.corruptNotice
            } catch { report(error.localizedDescription) }
        }
        return store
    }

    private func report(_ message: String?) { DispatchQueue.main.async { MainActor.assumeIsolated { self.onError(message) } } }

    /// On the queue: the lowercase hex SHA-256 of the file's bytes, read 1 MiB at a time, cached by path, size and
    /// modification time; nil if it can't be read.
    private func photoID(_ url: URL) -> String? {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, let modified = v.contentModificationDate else { return nil }
        let key = FileKey(path: url.path, size: size, modified: modified)
        if let id = hashes[key] { return id }
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        do {
            while let chunk = try autoreleasepool(invoking: { try h.read(upToCount: 1 << 20) }), !chunk.isEmpty { sha.update(data: chunk) }
        } catch { return nil }
        let id = sha.finalize().map { String(format: "%02x", $0) }.joined()
        hashCount += 1
        hashes[key] = id
        return id
    }
}
