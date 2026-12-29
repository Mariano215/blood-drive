import Foundation

/// What install.sh put on this Mac: a folder with two apps and the command, a link to the command, and the start at login.
public struct OldInstall {
    let folder: URL, home: URL
    private static let items = ["Blood Drive.app", "Blood Drive Voice.app", "blood-drive", "New version", "Previous version"]

    /// Nil if there is none.
    public init?(_ folder: URL = URL(fileURLWithPath: "/Applications/Blood Drive"), home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard access(folder.appendingPathComponent("Blood Drive.app/Contents/MacOS/blood_drive").path, X_OK) == 0 else { return nil }
        self.folder = folder.resolvingSymlinksInPath()
        self.home = home
    }

    /// Ends the old apps and removes only what install.sh put there. Settings, records and keys are in other places and stay.
    /// Safe to run again after a stop halfway: the background app goes last, and it is what `init` looks for.
    public func replace(with app: OneApp, in data: URL = Background.folder) throws {
        let files = FileManager.default
        guard access(folder.path, W_OK) == 0 else { throw Trouble("This account can't change \"\(folder.path)\". Use an administrator account.") }
        try Background.quit(["Blood Drive.app", "Blood Drive Voice.app"].map { folder.appendingPathComponent($0) }, in: data)
        let link = home.appendingPathComponent(".local/bin/blood-drive")
        if (try? files.destinationOfSymbolicLink(atPath: link.path)) == folder.appendingPathComponent("blood-drive").path {
            try files.removeItem(at: link)
            try files.createSymbolicLink(at: link, withDestinationURL: app.command)
        }
        let agent = home.appendingPathComponent("Library/LaunchAgents/local.blood-drive.start.plist")
        if let old = try? Data(contentsOf: agent), var all = try? PropertyListSerialization.propertyList(from: old, format: nil) as? [String: Any] {
            // Only the background app starts at login, as before.
            all["ProgramArguments"] = ["/usr/bin/open", "-g", app.url.path, "--args", "serve"]
            try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: agent, options: .atomic)
        }
        for item in Self.items.reversed() {
            let file = folder.appendingPathComponent(item)
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        }
        // Only an empty folder goes. Other files in it belong to the person.
        rmdir(folder.path)
    }
}
