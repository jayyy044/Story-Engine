import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        // `StoryEngine --snapshot <out dir> <photo folder>` renders every screen to PNGs
        // (for checking the design without clicking through), then exits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
            MainActor.assumeIsolated {
                Snapshot.run(out: URL(fileURLWithPath: args[i + 1]), folder: URL(fileURLWithPath: args[i + 2]))
            }
            return
        }
        if let i = args.firstIndex(of: "--snapshot-intro"), args.count > i + 2 {
            MainActor.assumeIsolated {
                Snapshot.runIntro(out: URL(fileURLWithPath: args[i + 1]), scale: CGFloat(Double(args[i + 2]) ?? 2))
            }
            return
        }
        if let i = args.firstIndex(of: "--snapshot-box"), args.count > i + 2 {
            MainActor.assumeIsolated {
                Snapshot.runBox(out: URL(fileURLWithPath: args[i + 1]), scale: CGFloat(Double(args[i + 2]) ?? 2))
            }
            return
        }
        // `StoryEngine --check-engine <photo folder>` runs the engine the way the window
        // does and prints progress, to test the engine hookup without clicking.
        if let i = args.firstIndex(of: "--check-engine"), args.count > i + 1 {
            let folder = URL(fileURLWithPath: args[i + 1])
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                do {
                    let t0 = Date()
                    try await Engine.run(folder: folder) { lines in
                        for l in lines { print(String(format: "%6.3f s  read %@ %@", Date().timeIntervalSince(t0), l.file, l.score.map { String(format: "%.4f", $0) } ?? "-")) }
                    }
                    let r = try StoryFiles.loadReview(folder)
                    print("engine ok: \(r.flagged.count) weak, \(r.groups.count) near-copy sets")
                } catch {
                    print("engine failed: \(error)")
                }
                done.signal()
            }
            while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return
        }
        if args.contains("--check-belt") { MainActor.assumeIsolated { Snapshot.checkBelt() } }
        if args.contains("--check-stream") { Snapshot.checkStream() }
        if args.contains("--check-closecalls") { Snapshot.checkCloseCalls() }
        if args.contains("--check-choices") { MainActor.assumeIsolated { Snapshot.checkChoices() } }
        if args.contains("--check-quit") { MainActor.assumeIsolated { Snapshot.checkQuit() } }
        if args.contains("--check-store") { Snapshot.checkStore() }
        if args.contains("--check-decisions") { MainActor.assumeIsolated { Snapshot.checkDecisions() } }
        if let i = args.firstIndex(of: "--store-crash-child"), args.count > i + 1 { Snapshot.storeCrashChild(URL(fileURLWithPath: args[i + 1])) }
        if args.contains("--check-loupe") { MainActor.assumeIsolated { Snapshot.checkLoupe() } }
        if args.contains("--check-rows") { MainActor.assumeIsolated { Snapshot.checkRows() } }
        if args.contains("--check-prep") { MainActor.assumeIsolated { Snapshot.checkPrep() } }
        // `StoryEngine --snapshot-scan <out dir> <scale>`: the scan screen at fixed moments (the repo's sample photos).
        if let i = args.firstIndex(of: "--snapshot-scan"), args.count > i + 2 {
            MainActor.assumeIsolated {
                Snapshot.runScan(out: URL(fileURLWithPath: args[i + 1]), scale: CGFloat(Double(args[i + 2]) ?? 2))
            }
            return
        }
        // `--scan <folder>` opens the window and scans the folder with the engine; `--demo-scan <folder>` plays the folder's
        // recorded .story/photos.jsonl and review.json at the engine's measured pace instead, writing nothing. With
        // AFTERIMG_SCAN_LOG=1 the scan's timings go to stderr (ScanLog).
        for flag in ["--scan", "--demo-scan"] {
            if let i = args.firstIndex(of: flag), args.count > i + 1 {
                AppState.launch = (URL(fileURLWithPath: args[i + 1]), flag == "--demo-scan")
            }
        }
        // `StoryEngine --check-open <folder>` prints what opening it does: "review" (a finished run) or "scan".
        if let i = args.firstIndex(of: "--check-open"), args.count > i + 1 {
            print(StoryFiles.finished(URL(fileURLWithPath: args[i + 1])) ? "review" : "scan")
            return
        }
        // `StoryEngine --check-drop <path>...` prints the folder a window drop of those paths would open (or "none").
        if let i = args.firstIndex(of: "--check-drop") {
            print(WindowDrop.folder(for: args[(i + 1)...].map { URL(fileURLWithPath: $0) })?.path ?? "none")
            return
        }
        // SIGTERM (`kill`, `killall`) quits as Quit does, so a running engine is stopped (Engine.run); by default it would
        // end the app at once and leave the engine running.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        withExtendedLifetime(term) { StoryEngineApp.main() }
    }
}

enum AppPaths {
    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("afterimg") }
    static var decisionsStore: URL { support.appendingPathComponent("decisions.sqlite") }
}

/// Quit and any window closing save the Similar-images clicks, then wait for the store's queue to finish. A flush outside
/// Similar does nothing, and inside it sends only what changed since the last save plus any file an earlier save didn't
/// write (one it couldn't read is tried again at each flush, so each close waits on that read), so any window closing is
/// fine. A panel closing (Open Folder…'s) is skipped: waiting there on a queued save would beachball.
@MainActor enum Lifecycle {
    static func install(state: AppState, recorder: Recorder) {
        for name in [NSApplication.willTerminateNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                MainActor.assumeIsolated {
                    if note.object is NSPanel { return }
                    state.flushMidStep(); recorder.waitUntilIdle()
                }
            }
        }
    }
}

struct StoryEngineApp: App {
    @State private var state: AppState

    init() {
        let s = AppState()
        try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
        let r = Recorder(storeURL: AppPaths.decisionsStore) { [weak s] in s?.storeError = $0 }
        s.recorder = r
        Lifecycle.install(state: s, recorder: r)
        _state = State(initialValue: s)
    }

    var body: some Scene {
        Window("afterimg", id: "main") {
            RootView()
                .environment(state)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)   // TitleBar draws its own
        .defaultSize(width: 1240, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { state.chooseFolder() }.keyboardShortcut("o")
                    .disabled(state.phase == .running)     // a scan can't be stopped, so nor left for another folder
            }
        }
    }
}
