import Foundation

/// The first scan after a boot or a new build waits for what the engine loads: ONNX Runtime and its Homebrew libraries (dyld,
/// and the system's first-load checks of each file) and the CLIP model (153 MB, into the OS file cache). Once per launch, at
/// background priority, when the launch intro is over (IntroGate.finish; at once without an intro), this reads the model once
/// (1 MB at a time into one buffer, then dropped) and runs the engine with no folder (dyld loads ONNX Runtime and its
/// libraries, the engine prints "Please provide a path" and exits 1). Nothing stays in the app: its footprint moved under
/// 0.1 MB (measured). About 0.1 s once cached. After the intro, not at its first frame: there it sometimes held the intro's
/// start back (measured). A scan cancels it (the scan loads the same things itself); if the model, the engine or ONNX Runtime
/// is missing, the step that needs it does nothing.
@MainActor enum Warm {
    private static var task: Task<Void, Never>?
    private static var done = ProcessInfo.processInfo.environment["AFTERIMG_WARM"] == "off"   // started or cancelled; off: measuring

    static func start() {
        guard !done else { return }
        done = true
        task = Task.detached(priority: .background) {
            readModel()
            if !Task.isCancelled { runEngine() }
        }
    }

    /// A scan is starting: stop (or never start) the warm-up.
    static func cancel() { done = true; task?.cancel(); task = nil }

    /// The model the engine loads: its path is compiled into the engine, <repo>/backend/models/ (as Engine.binary's dev path).
    nonisolated static var model: String {
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repo.deleteLastPathComponent() }
        return repo.appendingPathComponent("backend/models/clipiqa_img.onnx").path
    }
    /// The engine's ONNX Runtime (its load command). Without it dyld kills the engine, and each launch would leave a crash report.
    nonisolated static let ort = "/opt/homebrew/opt/onnxruntime/lib/libonnxruntime.1.dylib"

    nonisolated private static func readModel() {
        let fd = open(model, O_RDONLY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let n = 1 << 20     // mapped, not malloc'd: malloc keeps a freed 1 MB block, and the app's footprint with it (measured)
        guard let buf = mmap(nil, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), buf != MAP_FAILED else { return }
        defer { munmap(buf, n) }
        while !Task.isCancelled, read(fd, buf, n) > 0 {}
    }

    nonisolated private static func runEngine() {
        guard let bin = Engine.binary(), FileManager.default.fileExists(atPath: ort) else { return }
        let p = Process()
        p.executableURL = bin
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.qualityOfService = .background
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }
}
