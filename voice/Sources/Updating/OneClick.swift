import AppKit
import Packaged
import Sparkle

/// Installs an update after one click of the person, with Sparkle. It never asks for one by itself, and nothing here
/// installs anything before `install` is called. Sparkle checks the signatures of the list and of the download.
@MainActor
public final class OneClick: NSObject {
    private let app: OneApp
    /// Shows the progress and the problems: Sparkle's own windows, or nothing in a test.
    private let shown: SPUUserDriver
    /// Says something to the person.
    private let tell: (String) -> Void
    private var updater: SPUUpdater?
    /// From the click to the end of the update, or to the problem that stopped it.
    public private(set) var isBusy = false
    /// The person clicked, and the answer was not used yet.
    private var clicked = false
    private var version: String?
    /// The background app was stopped and the watcher runs.
    private var isPrepared = false

    public init(_ app: OneApp, shown: SPUUserDriver? = nil, tell: @escaping (String) -> Void) {
        self.app = app
        self.shown = shown ?? SPUStandardUserDriver(hostBundle: Bundle(url: app.url) ?? .main, delegate: nil)
        self.tell = tell
    }

    /// The click.
    public func install() {
        guard !isBusy else { return shown.showUpdateInFocus?() ?? () }
        if let problem = app.locked { return tell(problem) }
        guard let host = Bundle(url: app.url), let voice = Bundle(url: app.voice) else { return tell("This copy of Blood Drive is damaged. Get the new version from the web page.") }
        do {
            // The whole app is replaced. Its voice app is the part that must end first.
            let updater = updater ?? SPUUpdater(hostBundle: host, applicationBundle: voice, userDriver: self, delegate: self)
            if self.updater == nil { try updater.start() }
            self.updater = updater
            (isBusy, clicked) = (true, true)
            updater.checkForUpdates()
        } catch { tell("This copy of Blood Drive can't update itself. Get the new version from the web page. \(error.localizedDescription)") }
    }

    /// Copies this version, starts the watcher and ends the background app.
    private func prepare() async throws {
        guard let version else { throw Trouble("The update has no version.") }
        let app = app
        isPrepared = true
        try await Task.detached {
            try Trial.begin(app, to: version)
            // The voice app is this program. The installer ends it.
            try Background.quit([app.url], sparing: [app.voice, app.command])
        }.value
    }

    /// Nothing was replaced, so what `prepare` did is taken back.
    private func takeBack() {
        guard isPrepared else { return }
        isPrepared = false
        Trial.end()
        let how = NSWorkspace.OpenConfiguration()
        how.arguments = ["serve"]
        how.activates = false
        // The one before is ending.
        how.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: how)
    }
}

extension OneClick: SPUUpdaterDelegate {
    public func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        takeBack()
        (isBusy, clicked) = (false, false)
    }
}

/// The two questions of Sparkle get their answer from the one click. Everything else is shown as usual.
extension OneClick: SPUUserDriver {
    public func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard clicked, !item.isInformationOnlyUpdate else { return shown.showUpdateFound(with: item, state: state, reply: reply) }
        clicked = false
        // An installer from before still waits. It would go on without a copy of this version.
        guard state.stage != .installing else {
            reply(.skip)
            return tell("An earlier update was stopped halfway, and it is canceled now. Please try again.")
        }
        version = item.versionString
        reply(.install)
    }

    public func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        Task {
            do {
                try await prepare()
                reply(.install)
            } catch {
                reply(.skip)
                takeBack()
                tell("The update was not installed. \(error)")
            }
        }
    }

    public func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    public func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { shown.showUserInitiatedUpdateCheck(cancellation: cancellation) }
    public func showUpdateReleaseNotes(with data: SPUDownloadData) { shown.showUpdateReleaseNotes(with: data) }
    public func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) { shown.showUpdateReleaseNotesFailedToDownloadWithError(error) }
    public func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) { shown.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement) }
    public func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) { shown.showUpdaterError(error, acknowledgement: acknowledgement) }
    public func showDownloadInitiated(cancellation: @escaping () -> Void) { shown.showDownloadInitiated(cancellation: cancellation) }
    public func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { shown.showDownloadDidReceiveExpectedContentLength(length) }
    public func showDownloadDidReceiveData(ofLength length: UInt64) { shown.showDownloadDidReceiveData(ofLength: length) }
    public func showDownloadDidStartExtractingUpdate() { shown.showDownloadDidStartExtractingUpdate() }
    public func showExtractionReceivedProgress(_ progress: Double) { shown.showExtractionReceivedProgress(progress) }
    public func showInstallingUpdate(withApplicationTerminated ended: Bool, retryTerminatingApplication retry: @escaping () -> Void) {
        shown.showInstallingUpdate(withApplicationTerminated: ended, retryTerminatingApplication: retry)
        // The installer asks this program to quit. That request can get lost, and the update would then wait forever.
        guard !ended else { return }
        Task {
            while isBusy {
                try? await Task.sleep(for: .seconds(3))
                if isBusy { retry() }
            }
        }
    }
    public func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { shown.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement) }
    public func dismissUpdateInstallation() { shown.dismissUpdateInstallation() }
    public func showUpdateInFocus() { shown.showUpdateInFocus?() }
}
