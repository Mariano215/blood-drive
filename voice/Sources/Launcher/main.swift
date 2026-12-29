import AppKit
import Packaged

// "Blood Drive.app" of the download. It has no window. It runs the background app as a part of itself, so that one
// permission for "Blood Drive.app" can cover it, and it opens the voice app. With `serve` it leaves the voice app out.

let words = Array(CommandLine.arguments.dropFirst())
if words.first == "watch", words.count == 2 { watchUpdate(words[1]); exit(0) }
guard let one = OneApp.current else {
    FileHandle.standardError.write(Data("This copy of Blood Drive is not complete.\n".utf8))
    exit(1)
}

@MainActor
final class Launcher: NSObject, NSApplicationDelegate {
    private let one: OneApp
    private let background = Process()
    private var opening = 0
    private var ended: Int32?
    private var stop: DispatchSourceSignal?

    init(_ one: OneApp) { self.one = one }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Trial.resume(one)
        signal(SIGTERM, SIG_IGN)
        stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        stop?.setEventHandler { [background] in background.terminate() }
        stop?.resume()
        if CommandLine.arguments.dropFirst().first != "serve" { openVoice() }
        background.executableURL = one.background
        background.arguments = ["serve"]
        // Also when another Blood Drive serves already. This one then has nothing more to do.
        background.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self.ended = status; self.endIfDone() } }
        }
        do { try background.run() } catch { ended = 1; endIfDone() }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openVoice()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { if background.isRunning { background.terminate() } }

    private func openVoice() {
        opening += 1
        NSWorkspace.shared.openApplication(at: one.voice, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.opening -= 1; self.endIfDone() } }
        }
    }

    private func endIfDone() { if let ended, opening == 0 { exit(ended) } }
}

MainActor.assumeIsolated {
    let launcher = Launcher(one)
    NSApplication.shared.delegate = launcher
    NSApplication.shared.setActivationPolicy(.accessory)
    withExtendedLifetime(launcher) { NSApplication.shared.run() }
}
