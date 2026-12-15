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
                    try await Engine.run(folder: folder) { n in print("read \(n)") }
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
        // `StoryEngine --check-drop <path>...` prints the folder a window drop of those paths would open (or "none").
        if let i = args.firstIndex(of: "--check-drop") {
            print(WindowDrop.folder(for: args[(i + 1)...].map { URL(fileURLWithPath: $0) })?.path ?? "none")
            return
        }
        StoryEngineApp.main()
    }
}

struct StoryEngineApp: App {
    @State private var state = AppState()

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
            }
        }
    }
}
