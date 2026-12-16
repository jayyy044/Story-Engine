import AppKit

/// Runs the C++ engine (`story <folder>`) and hands its photos.jsonl lines to the app as they are written.
enum Engine {
    struct Failure: Error { let message: String }

    /// The engine binary: $STORY_BIN, else the copy inside the app bundle, else the
    /// backend's release build when running from source (`swift run`).
    static func binary() -> URL? {
        if let path = ProcessInfo.processInfo.environment["STORY_BIN"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "story") { return bundled }
        // This file is <repo>/frontend/app/Sources/StoryEngine/Engine.swift.
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repo.deleteLastPathComponent() }
        let dev = repo.appendingPathComponent("backend/build/release/story")
        return FileManager.default.isExecutableFile(atPath: dev.path) ? dev : nil
    }

    /// Runs the engine on `folder`. `photos` gets each batch of new photos.jsonl lines, in the file's order.
    static func run(folder: URL, photos: @escaping @MainActor ([PhotoInfo]) -> Void) async throws {
        guard let bin = binary() else {
            throw Failure(message: "The engine isn't built yet. Run `cmake --build --preset release` in backend/.")
        }
        // stderr goes to a file, not a pipe: a full pipe would stall the engine.
        let errURL = FileManager.default.temporaryDirectory.appendingPathComponent("story-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errURL) }

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = [folder.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = try FileHandle(forWritingTo: errURL)
        var stream = PhotoStream(StoryFiles.photos(folder), since: Date())
        try proc.run()
        // Quitting the app (or closing its window, which quits it) stops the engine: it would run on, orphaned, writing .story/.
        let quit = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            proc.terminate()
            proc.waitUntilExit()
        }
        defer { NotificationCenter.default.removeObserver(quit) }

        while proc.isRunning {
            if Task.isCancelled {
                proc.terminate()
                proc.waitUntilExit()   // so a new run never overlaps this one in .story/
                throw CancellationError()
            }
            try? await Task.sleep(for: .milliseconds(ScanTiming.poll))
            let new: [PhotoInfo]
            do { new = try stream.poll() } catch { proc.terminate(); proc.waitUntilExit(); throw error }
            if !new.isEmpty { await photos(new) }
        }
        let last = try stream.poll()          // lines written between the last poll and the exit
        if !last.isEmpty { await photos(last) }
        guard proc.terminationStatus == 0 else {
            let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            let line = err.split(separator: "\n").last.map(String.init) ?? "exit code \(proc.terminationStatus)"
            throw Failure(message: line)
        }
    }

    /// `--demo-scan`: plays the folder's recorded .story/photos.jsonl at the real engine's measured pace (ScanTiming.replay),
    /// without running it. review.json is the recorded one, loaded as after a real run.
    static func replay(folder: URL, photos: @escaping @MainActor ([PhotoInfo]) -> Void) async throws {
        let text = try String(contentsOf: StoryFiles.photos(folder), encoding: .utf8)
        let lines = text.split(separator: "\n").compactMap { try? JSONDecoder().decode(PhotoInfo.self, from: Data($0.utf8)) }
        let R = ScanTiming.replay, start = ContinuousClock.now
        var t = R.load, n = 0
        for line in lines {
            if line.type == "SKIP" { t += R.skip } else { t += n == 0 ? R.first : R.per[(n * 7) % R.per.count]; n += 1 }
            try await Task.sleep(until: start + .milliseconds(t), clock: .continuous)
            await photos([line])
        }
        try await Task.sleep(until: start + .milliseconds(t + R.end + R.exit), clock: .continuous)
    }
}

/// photos.jsonl as the engine writes it. Each poll reads only the bytes added since the last one and returns the complete lines
/// among them; a partial last line waits for its newline. A file this run hasn't written yet (one from an earlier run) is not read.
struct PhotoStream {
    let url: URL
    private let since: Date, before: Date?   // the run's start; the file's modification date then, if it was there
    private(set) var offset: UInt64 = 0
    private var file: ino_t?                 // the file being read, once reading began

    /// photos.jsonl changed under the reader: truncated or removed, or a second engine writing into it (its lines past the
    /// end of this one's leave a hole of zero bytes). Not by inode: exFAT/FAT32 give an empty file a made-up one that changes
    /// at its first write (audit, reproduced), which stopped healthy scans on SD cards. (ponytail: so a file replaced before
    /// its first full line, or by a longer one between two polls, isn't caught; shorter is.) What it holds from here on may be another run's, so the scan
    /// stops with this rather than show it. (ponytail: the same file truncated and rewritten past `offset` between two polls,
    /// 100 ms, isn't caught; an engine takes longer than that to load its model.)
    static let replaced = Engine.Failure(message: "The scan's photos.jsonl was replaced while it ran: is another scan of this folder running? Scan again.")

    init(_ url: URL, since: Date) {
        self.url = url
        self.since = since
        var st = stat()
        before = lstat(url.path, &st) == 0 ? Self.modified(st) : nil
    }
    private static func modified(_ st: stat) -> Date {
        Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1e9)
    }

    mutating func poll() throws -> [PhotoInfo] {
        guard let h = try? FileHandle(forReadingFrom: url) else {
            if file != nil { throw Self.replaced }
            return []
        }
        defer { try? h.close() }
        var st = stat()
        guard fstat(h.fileDescriptor, &st) == 0 else { return [] }
        if file != nil, UInt64(st.st_size) < offset { throw Self.replaced }
        let m = Self.modified(st)
        guard m >= since.addingTimeInterval(-1), before.map({ m > $0 }) ?? true else { return [] }
        file = st.st_ino
        guard (try? h.seek(toOffset: offset)) != nil, let data = try? h.readToEnd(),
              let end = data.lastIndex(of: 0x0A) else { return [] }
        if data[data.startIndex..<end].contains(0) { throw Self.replaced }
        offset += UInt64(end - data.startIndex + 1)
        let decoder = JSONDecoder()
        return data[data.startIndex..<end].split(separator: 0x0A).compactMap { try? decoder.decode(PhotoInfo.self, from: Data($0)) }
    }
}
