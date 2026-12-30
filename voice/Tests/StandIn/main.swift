import AppKit
import Packaged
import Sparkle
import Updating

// The voice app of update_test.py: no window, no sound. It writes what happens to log.txt in the test folder, and takes the
// file "click" there for the click of the person, and "quit" for Quit Blood Drive. The file "move" is the click that replaces an install of install.sh, in "old" and "home".
let one: OneApp = {
    // Without a test folder it would use the real one.
    guard ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"] != nil, let one = OneApp.current else { exit(1) }
    return one
}()

func note(_ text: String) {
    let line = Data("\(one.version ?? "?") \(text)\n".utf8), file = Background.folder.appendingPathComponent("log.txt").path
    let fd = open(file, O_WRONLY | O_APPEND | O_CREAT, 0o600)
    _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    close(fd)
}

final class Silent: NSObject, SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) { note("permission?") }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { note("checking") }
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) { note("question"); reply(.dismiss) }
    func showUpdateReleaseNotes(with data: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) { note("none: \(all(error))"); acknowledgement() }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) { note("error: \(all(error))"); acknowledgement() }
    func showDownloadInitiated(cancellation: @escaping () -> Void) { note("download") }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() { note("extract") }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {}
    func showInstallingUpdate(withApplicationTerminated ended: Bool, retryTerminatingApplication retry: @escaping () -> Void) { note("installing") }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() { note("dismissed") }

    /// With the reasons under it.
    private func all(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.code) \(e.localizedDescription)".replacingOccurrences(of: "\n", with: " ") + ((e.userInfo[NSUnderlyingErrorKey] as? Error).map { " < " + all($0) } ?? "")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
note("start")
Access.listen { note($0 ? "allowed" : "not allowed") }
Access.ask()
Trial.started(one)
if let text = Trial.takeNote() { note("note: \(text)") }
let update = MainActor.assumeIsolated { OneClick(one, shown: Silent()) { note("tell: \($0)") } }
let click = Background.folder.appendingPathComponent("click").path, move = Background.folder.appendingPathComponent("move").path
let quit = Background.folder.appendingPathComponent("quit").path
let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    MainActor.assumeIsolated { if unlink(click) == 0 { update.install() } }
    if unlink(quit) == 0 {
        do { if try Background.quit(one, anyway: { false }) { exit(0) } } catch { note("not quit: \(error)") }
    }
    if unlink(move) == 0 {
        let test = Background.folder.deletingLastPathComponent()
        do {
            guard let old = OldInstall(test.appendingPathComponent("old"), home: test.appendingPathComponent("home")) else { return note("no old install") }
            try old.replace(with: one)
            note("moved")
        } catch { note("not moved: \(error)") }
    }
}
// No test leaves it behind.
DispatchQueue.main.asyncAfter(deadline: .now() + 180) { exit(0) }
app.run()
