import AppKit

/// The watcher as a program: `Blood Drive watch FOLDER`, from the copy of the old version.
public func watchUpdate(_ folder: String) {
    Trial.watch(in: URL(fileURLWithPath: folder)) { app in
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [app.path]
        try? open.run()
        open.waitUntilExit()
    }
}
