import Foundation

// The engine's files in <folder>/.story/. Formats are documented in
// backend/src/setup/setup.h (photos.jsonl) and backend/src/judge/review/review.h (review.json).

/// review.json: {"median", "flag_below", "flagged": [name], "groups": [[name]]}
struct Review: Decodable {
    let median: Double
    let flagBelow: Double
    let flagged: [String]   // lowest score first
    let groups: [[String]]  // near-copies; photos with no near-copy aren't listed

    enum CodingKeys: String, CodingKey {
        case median, flagBelow = "flag_below", flagged, groups
    }
}

/// One line of photos.jsonl. SKIP lines have only file and type.
struct PhotoInfo: Decodable {
    let file: String
    let type: String
    let score: Double?
    let w: Int?
    let h: Int?
}

/// What the person decided, written to .story/choices.json. Nothing is deleted from disk.
struct Choices: Codable, Equatable {
    struct Flag: Codable, Equatable { let file: String; let removed: Bool }
    struct Group: Codable, Equatable { let files: [String]; let removed: [String] }
    var flagged: [Flag]
    var groups: [Group]
    var removed: [String]   // every photo removed, sorted
}

enum StoryFiles {
    static func dir(_ folder: URL) -> URL { folder.appendingPathComponent(".story", isDirectory: true) }
    static func review(_ folder: URL) -> URL { dir(folder).appendingPathComponent("review.json") }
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
        let exts: Set<String> = ["jpg", "jpeg", "heic", "heif", "png"]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.filter { exts.contains($0.pathExtension.lowercased()) }.count
    }
}
