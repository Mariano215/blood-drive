import Foundation

/// The on or off choice for Fang. It is in the settings file that all parts of Blood Drive share, and the voice
/// program writes it.
struct Switch {
    static let file = (ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Blood Drive"))
        .appendingPathComponent("settings.json")
    var file = Self.file

    /// On until somebody turns it off.
    var isOn: Bool {
        let all = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return all?["fang"] as? Bool ?? true
    }

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// Calls `changed` on the main thread when something in the folder changes. The file itself is replaced
    /// at each change, so there is no use in watching it.
    func watch(_ changed: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        try? makeFolder()
        let fd = open(file.deletingLastPathComponent().path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
