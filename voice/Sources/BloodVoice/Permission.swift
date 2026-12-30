import AppKit
import Packaged

/// The permission to control other apps: what is missing, and what the person can do. Only the downloaded app shows the
/// window, because only its launcher can say when the permission is there.
struct Permission: Equatable {
    enum Step: Equatable {
        case hidden
        /// macOS lets Blood Drive control no app.
        case missing
        /// macOS refused this app. Since macOS 27.3 that can also happen with the permission.
        case refused(String)
        case there
    }
    private(set) var step = Step.hidden
    /// The person closed the window, so only a refusal opens it again.
    private var closed = false
    /// The last answer of the launcher was no.
    private var none = false
    let mac: OperatingSystemVersion

    init(mac: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) { self.mac = mac }

    static func == (a: Permission, b: Permission) -> Bool { a.step == b.step && a.closed == b.closed }

    /// Since macOS 27.3 a person can allow single apps, and "yes" only means at least one.
    static func hasChosenApps(_ mac: OperatingSystemVersion) -> Bool { mac.majorVersion > 27 || (mac.majorVersion == 27 && mac.minorVersion >= 3) }
    private var choosesApps: Bool { Self.hasChosenApps(mac) }

    static func page(_ mac: OperatingSystemVersion) -> String {
        hasChosenApps(mac) ? "System & App Protection Override" : mac.majorVersion == 27 ? "Device Control and Data Access" : "Accessibility"
    }

    // MARK: What happens

    /// The launcher looked.
    mutating func heard(allowed: Bool) {
        switch (step, allowed) {
        case (.hidden, false): if !closed { step = .missing }
        case (.missing, true): step = .there
        // With single apps, this app can still be missing from the list.
        case (.refused, true): if none || !choosesApps { step = .there }
        case (.there, false): step = .missing
        default: break
        }
        none = !allowed
    }
    mutating func refused(_ app: String) { step = .refused(app) }
    /// An action worked.
    mutating func worked() { if step != .hidden { step = .hidden } }
    mutating func close() { closed = true; step = .hidden }
    /// The person opened the app again.
    mutating func reopen() { closed = false }

    // MARK: What the window says

    var words: (title: String, text: String, help: String?) {
        let page = Self.page(mac)
        let old = "If an older Blood Drive is in the list, remove it first with the minus button."
        let add = "Click the plus button and choose Blood Drive. Then pick Choose Apps and add the apps it may use, or pick Bypass System Protections for every app."
        let help = "Blood Drive notices the permission by itself in a few seconds. If nothing happens within a minute, restart it here."
        switch step {
        case .hidden: return ("", "", nil)
        case .missing where choosesApps:
            return ("Blood Drive needs your permission", "It can't control other apps yet. Open Privacy & Security, \(page). \(add)\n\n\(old)", help)
        case .missing:
            return ("Blood Drive needs your permission", "It can't control other apps yet. Open Privacy & Security, \(page), and turn on Blood Drive. If it is not in the list, click the plus button and choose it.\n\n\(old)", help)
        case .refused(let app) where choosesApps:
            return ("macOS does not let Blood Drive use \(app)", """
                Open Privacy & Security, \(page). If Blood Drive is in the list, click the i button next to it and add \(app). If it is not there: \(add)

                \(old) Blood Drive can't see which apps you added, so ask it again when you are done.
                """, "If it is still refused after that, restart Blood Drive here.")
        case .refused(let app):
            return ("macOS does not let Blood Drive use \(app)", "Open Privacy & Security, \(page), and turn on Blood Drive. If it is not in the list, click the plus button and choose it.\n\n\(old)", help)
        case .there where choosesApps:
            return ("Blood Drive has a permission now", "macOS lets it use at least one app, but does not say which. If macOS refuses an app, this window comes back.", nil)
        case .there:
            return ("Blood Drive has its permission now", "You can ask it to use your apps.", nil)
        }
    }

    // MARK: What the voice says

    private static let mark = "error: tell the user: ", end = " Do not try again."

    /// The result of a refused action for the model. `shows` says that the window is there.
    static func result(_ app: String, shows: Bool, mac: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        let how = shows ? "The window on your screen shows what to allow."
            : "Allow Blood Drive in System Settings, under Privacy & Security, \(page(mac)). Then quit Blood Drive and open it again."
        return "\(mark)macOS doesn't let me use \(app) yet. \(how)\(end)"
    }

    /// A result that is said as it is.
    static func tell(_ text: String) -> String { mark + text + end }

    /// The sentence in such a result. It is said as it is, because a small model said only "I can't control that app right now".
    static func sentence(in result: String) -> String? {
        guard result.hasPrefix(mark), let last = result.range(of: end) else { return nil }
        return String(result[result.index(result.startIndex, offsetBy: mark.count)..<last.lowerBound])
    }

    /// Apple does not promise this address, so the window also names the page.
    static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
}

/// Shows the steps, and goes away by itself when the permission is there.
@MainActor
final class PermissionWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let title = NSTextField(wrappingLabelWithString: ""), text = NSTextField(wrappingLabelWithString: "")
    private let help = NSTextField(wrappingLabelWithString: "")
    private let buttons: NSStackView, line = NSBox(), restart: NSButton
    private let open: (URL) -> Void, show: (URL) -> Void, startAgain: () -> Void
    private(set) var permission: Permission
    private let app: URL
    /// How long the good news stays.
    private let stays: Double

    init(_ app: URL, _ permission: Permission = Permission(), stays: Double = 8, open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         show: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }, restart startAgain: @escaping () -> Void) {
        self.app = app
        self.permission = permission
        self.stays = stays
        self.open = open
        self.show = show
        self.startAgain = startAgain
        restart = NSButton(title: "Restart Blood Drive", target: nil, action: nil)
        let settings = NSButton(title: "Open System Settings", target: nil, action: #selector(openSettings))
        settings.keyEquivalent = "\r"
        let finder = NSButton(title: "Show Blood Drive in Finder", target: nil, action: #selector(showApp))
        buttons = NSStackView(views: [finder, settings])
        // Restart is for the case that nothing happens. It is small and below a line, because it was once clicked first.
        line.boxType = .separator
        restart.controlSize = .small
        let all = NSStackView(views: [title, text, buttons, line, help, restart])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 12
        all.setCustomSpacing(24, after: buttons)
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        title.font = .boldSystemFont(ofSize: 15)
        help.textColor = .secondaryLabelColor
        for label in [title, text, help] { label.preferredMaxLayoutWidth = 400 }
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Blood Drive"
        window.isReleasedWhenClosed = false
        window.contentView = all
        super.init()
        settings.target = self
        finder.target = self
        restart.target = self
        restart.action = #selector(startOver)
        window.delegate = self
    }

    /// Changes what is known, and shows it. `front` brings the window forward, for tests without one.
    func change(front: @MainActor (NSWindow) -> Void = SettingsWindow.bringForward, _ change: (inout Permission) -> Void) {
        let old = permission.step
        change(&permission)
        let step = permission.step
        guard step != old else { return }
        guard step != .hidden else { return window.orderOut(nil) }
        let words = permission.words
        title.stringValue = words.title
        text.stringValue = words.text
        for view in [buttons, line, help, restart] { view.isHidden = words.help == nil }
        help.stringValue = words.help ?? ""
        let top = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(NSSize(width: 440, height: window.contentView!.fittingSize.height))
        if old == .hidden { window.center() } else { window.setFrameTopLeftPoint(top) }
        front(window)
        guard step == .there else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + stays) { [weak self] in
            MainActor.assumeIsolated { if self?.permission.step == .there { self?.change { $0.worked() } } }
        }
    }

    func windowWillClose(_ notification: Notification) { permission.close() }

    @objc private func openSettings() { open(Permission.settings) }
    @objc private func showApp() { show(app) }
    @objc private func startOver() { startAgain() }
}
