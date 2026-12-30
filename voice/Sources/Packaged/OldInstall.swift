import Foundation

/// What install.sh put on this Mac: a folder with two apps and the command, a link to the command, and the start at login.
public struct OldInstall {
    let folder: URL, home: URL
    /// What there is to remove. The background app goes last.
    private let items: [String]
    private static let app = "Blood Drive.app", voice = "Blood Drive Voice.app"

    /// The person wants to keep it, so nothing offers to replace it any more, except in Settings.
    public static func isKept(in store: UserDefaults = .standard) -> Bool { store.bool(forKey: "keepsOldInstall") }
    public static func keep(in store: UserDefaults = .standard) { store.set(true, forKey: "keepsOldInstall") }

    /// The one on this Mac, as the downloaded app sees it. A copy with a folder of its own is a test, and leaves the real one alone.
    public static var found: OldInstall? {
        guard let app = OneApp.current, app.misplaced == nil, ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"] == nil else { return nil }
        return OldInstall()
    }

    /// Nil if there is none. One of its two apps is enough: a person may have deleted the other one, or put the downloaded app in
    /// its place. The downloaded app has the same name, and is never a part of the old install.
    public init?(_ folder: URL = URL(fileURLWithPath: "/Applications/Blood Drive"), home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let background = access(folder.appendingPathComponent("\(Self.app)/Contents/MacOS/blood_drive").path, X_OK) == 0
        guard background || access(folder.appendingPathComponent("\(Self.voice)/Contents/MacOS/BloodVoice").path, X_OK) == 0 else { return nil }
        items = ["Previous version", "New version", "blood-drive", Self.voice] + (background ? [Self.app] : [])
        self.folder = folder.resolvingSymlinksInPath()
        self.home = home
    }

    private var apps: [URL] { items.filter { $0.hasSuffix(".app") }.map { folder.appendingPathComponent($0) } }

    /// The old background app may be the one that gets every request. The permission of the new app is then of no use.
    public var isRunning: Bool { !Background.running(apps).isEmpty }

    /// Ends the old apps and removes only what install.sh put there. Settings, records and keys are in other places and stay.
    /// Safe to run again after a stop halfway: the apps go last, and they are what `init` looks for.
    public func replace(with app: OneApp, in data: URL = Background.folder) throws {
        let files = FileManager.default
        guard access(folder.path, W_OK) == 0 else { throw Trouble("This account can't change \"\(folder.path)\". Use an administrator account.") }
        try Background.quit(apps, in: data)
        let link = home.appendingPathComponent(".local/bin/blood-drive")
        if link.resolvingSymlinksInPath().path == folder.appendingPathComponent("blood-drive").path {
            try files.removeItem(at: link)
            try files.createSymbolicLink(at: link, withDestinationURL: app.command)
        }
        let agent = home.appendingPathComponent("Library/LaunchAgents/local.blood-drive.start.plist")
        if let old = try? Data(contentsOf: agent), var all = try? PropertyListSerialization.propertyList(from: old, format: nil) as? [String: Any] {
            // Only the background app starts at login, as before.
            all["ProgramArguments"] = ["/usr/bin/open", "-g", app.url.path, "--args", "serve"]
            try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: agent, options: .atomic)
        }
        for item in items {
            let file = folder.appendingPathComponent(item)
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        }
        // Only an empty folder goes. Other files in it belong to the person, but not the one where Finder keeps how it shows a folder.
        if (try? files.contentsOfDirectory(atPath: folder.path)) == [".DS_Store"] { unlink(folder.appendingPathComponent(".DS_Store").path) }
        rmdir(folder.path)
    }
}
