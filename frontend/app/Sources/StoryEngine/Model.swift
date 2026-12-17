import Foundation

// The engine's files in <folder>/.story/. Formats are documented in
// backend/src/setup/setup.h (photos.jsonl) and backend/src/judge/review/review.h (review.json).

/// review.json: {"median", "flag_below", "flagged": [name], "groups": [[name]]}
struct Review: Decodable {
    let median: Double
    let flagBelow: Double
    var flagRatio = 0.9     // the cut as a share of the median; old files and test fixtures: 0.9
    var scorer = "clipiqa+-rn50/768"   // which model scored; old files and test fixtures: this one
    let flagged: [String]   // lowest score first
    let groups: [[String]]  // near-copies; photos with no near-copy aren't listed

    enum CodingKeys: String, CodingKey {
        case median, flagBelow = "flag_below", flagRatio = "flag_ratio", scorer, flagged, groups
    }
}

extension Review {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(median: try c.decode(Double.self, forKey: .median), flagBelow: try c.decode(Double.self, forKey: .flagBelow),
                  flagRatio: try c.decodeIfPresent(Double.self, forKey: .flagRatio) ?? 0.9,
                  scorer: try c.decodeIfPresent(String.self, forKey: .scorer) ?? "clipiqa+-rn50/768",
                  flagged: try c.decode([String].self, forKey: .flagged), groups: try c.decode([[String]].self, forKey: .groups))
    }
}

extension Review {
    /// Close calls: unflagged photos scoring at least the cut and below cut + 0.08 x median, the 3 nearest above the cut
    /// (fewer if fewer qualify). Ties go by name, so the pick never depends on the order of `scores`.
    /// This review with its close calls flagged too, after the photos under the cut (the owner, 2026-12-15: the ones just
    /// above the cut are flagged and shown like the rest). Apply once: on its result closeCalls would find the next ones.
    func flaggingCloseCalls(_ scores: [String: Double]) -> Review {
        Review(median: median, flagBelow: flagBelow, flagRatio: flagRatio, scorer: scorer, flagged: flagged + closeCalls(scores), groups: groups)
    }

    func closeCalls(_ scores: [String: Double]) -> [String] {
        let weak = Set(flagged), top = flagBelow + 0.08 * median
        return scores.filter { !weak.contains($0.key) && $0.value >= flagBelow && $0.value < top }
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }.prefix(3).map(\.key)
    }
}

/// One line of photos.jsonl. SKIP lines have only file and type; a photo the model failed on has no score.
struct PhotoInfo: Decodable, Equatable {
    let file: String
    let type: String
    let score: Double?
    let w: Int?
    let h: Int?
    var emb: Int? = nil   // row in the embeddings file
}

/// What the person decided, written to .story/choices.json. Nothing is deleted from disk.
struct Choices: Codable, Equatable {
    struct Flag: Codable, Equatable { let file: String; let removed: Bool }
    struct Group: Codable, Equatable {
        let files: [String]
        let removed: [String]
        /// The person chose for this set: Keep all, Keep top score, or Leave out / Put back on one of its photos (the owner,
        /// 2026-12-16: a set starts undecided). Files from before have no such field: false.
        var decided = false
    }
    var flagged: [Flag]
    var groups: [Group]
    var removed: [String]   // every photo removed, sorted
    var removedOn: [String: String]? = nil   // removed file -> "similar" / "flagged"
    var how: [String: String]? = nil         // file of a decided set or toggled -> "hand" / "keep_all" / "keep_top" / "untouched"
}

extension Choices.Group {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(files: try c.decode([String].self, forKey: .files), removed: try c.decode([String].self, forKey: .removed),
                  decided: try c.decodeIfPresent(Bool.self, forKey: .decided) ?? false)
    }
}

enum StoryFiles {
    static func dir(_ folder: URL) -> URL { folder.appendingPathComponent(".story", isDirectory: true) }
    static func review(_ folder: URL) -> URL { dir(folder).appendingPathComponent("review.json") }
    /// A finished run: review.json is there and newer than photos.jsonl (the engine writes it last). A run stopped part way,
    /// say a Rescan when the app quit, leaves photos.jsonl newer than the old review.json: the folder is scanned again.
    static func finished(_ folder: URL) -> Bool {
        guard let r = modified(review(folder)), let p = modified(photos(folder)) else { return false }
        return r >= p
    }
    /// A file's modification time; nil if it can't be read.
    static func modified(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    static func photos(_ folder: URL) -> URL { dir(folder).appendingPathComponent("photos.jsonl") }
    static func choices(_ folder: URL) -> URL { dir(folder).appendingPathComponent("choices.json") }

    static func loadReview(_ folder: URL) throws -> Review {
        try JSONDecoder().decode(Review.self, from: Data(contentsOf: review(folder)))
    }

    /// photos.jsonl by file name. Lines that don't parse are skipped.
    static func loadPhotos(_ folder: URL) throws -> [String: PhotoInfo] {
        let text = try String(contentsOf: photos(folder), encoding: .utf8)
        let decoder = JSONDecoder()
        var out: [String: PhotoInfo] = [:]
        for line in text.split(separator: "\n") {
            if let p = try? decoder.decode(PhotoInfo.self, from: Data(line.utf8)) { out[p.file] = p }
        }
        return out
    }

    /// nil: no choices.json yet. .some(nil): there is one, but it doesn't read
    /// (e.g. an older format). .some(c): the saved choices.
    static func loadChoices(_ folder: URL) -> Choices?? {
        guard let data = try? Data(contentsOf: choices(folder)) else { return nil }
        return .some(try? JSONDecoder().decode(Choices.self, from: data))
    }

    /// Moves an unreadable choices.json aside so saving doesn't overwrite it.
    static func setAsideUnreadableChoices(_ folder: URL) {
        let aside = dir(folder).appendingPathComponent("choices.unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: choices(folder), to: aside)
    }

    static func save(_ choices: Choices, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(choices).write(to: StoryFiles.choices(folder), options: .atomic)
    }

    /// Photos the engine will look at: JPEG, HEIC and PNG files, not hidden.
    static func imageCount(_ folder: URL) -> Int {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.filter { isPhoto($0.lastPathComponent) }.count
    }
    /// A file imageCount counts (the scan screen shows only these of photos.jsonl's lines: not .DS_Store, not a .mov).
    static func isPhoto(_ name: String) -> Bool {
        !name.hasPrefix(".") && ["jpg", "jpeg", "heic", "heif", "png"].contains((name as NSString).pathExtension.lowercased())
    }
}
