import Foundation

/// Runs the C++ engine (`story <folder>`) and reports progress while it works.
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

    /// Runs the engine on `folder`. `progress` gets the number of photos read so far.
    static func run(folder: URL, progress: @escaping @MainActor (Int) -> Void) async throws {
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
        let started = Date()
        try proc.run()

        while proc.isRunning {
            if Task.isCancelled {
                proc.terminate()
                proc.waitUntilExit()   // so a new run never overlaps this one in .story/
                throw CancellationError()
            }
            try? await Task.sleep(for: .milliseconds(250))
            await progress(photosWritten(folder, since: started))
        }
        guard proc.terminationStatus == 0 else {
            let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            let last = err.split(separator: "\n").last.map(String.init) ?? "exit code \(proc.terminationStatus)"
            throw Failure(message: last)
        }
    }

    /// Lines in photos.jsonl, counted only once this run has rewritten the file
    /// (an older file from a previous run would show a stale count).
    private static func photosWritten(_ folder: URL, since start: Date) -> Int {
        let url = StoryFiles.photos(folder)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attrs[.modificationDate] as? Date, modified >= start.addingTimeInterval(-1),
              let data = try? Data(contentsOf: url) else { return 0 }
        return data.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
    }
}
