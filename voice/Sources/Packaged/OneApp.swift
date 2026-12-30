import Foundation

/// The downloaded app: one "Blood Drive.app" that holds the background app, the command and the voice app.
/// A source build has two apps in a folder instead, and is never a `OneApp`.
public struct OneApp: Equatable, Sendable {
    public let url: URL

    /// The app at `url`, if it has the parts of a downloaded one.
    public init?(_ url: URL) {
        self.url = url.resolvingSymlinksInPath()
        guard access(background.path, X_OK) == 0 else { return nil }
    }

    /// The app that this program is a part of. The voice app is inside it, in Contents/Helpers.
    public static let current = around(Bundle.main.bundleURL)

    public static func around(_ inner: URL) -> OneApp? {
        OneApp(inner) ?? OneApp(inner.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
    }

    private var helpers: URL { url.appendingPathComponent("Contents/Helpers") }
    public var launcher: URL { url.appendingPathComponent("Contents/MacOS/Blood Drive") }
    public var background: URL { helpers.appendingPathComponent("blood_drive") }
    public var command: URL { helpers.appendingPathComponent("blood-drive") }
    public var voice: URL { helpers.appendingPathComponent("Blood Drive Voice.app") }

    /// Read from the file each time, because an update replaces it.
    public var version: String? { Self.version(at: url) }

    static func version(at app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return all["CFBundleVersion"] as? String
    }

    /// Why this copy is in the wrong place, or nil. macOS runs a downloaded app that was never moved from a
    /// secret folder, and a disk image can't be changed.
    public var misplaced: String? {
        var info = statfs()
        let fixed = statfs(url.path, &info) == 0 && info.f_flags & UInt32(MNT_RDONLY) != 0
        return fixed || url.path.contains("/AppTranslocation/") ? "Drag Blood Drive to the Applications folder first. Then open it from there." : nil
    }

    /// Why this copy can't be replaced, or nil.
    public var locked: String? {
        if let misplaced { return misplaced }
        let place = url.deletingLastPathComponent().path
        return access(place, W_OK) == 0 && access(url.path, W_OK) == 0 ? nil
            : "This account can't change \"\(place)\". Use an administrator account, or get the new version from the web page."
    }
}

/// A message for the person.
public struct Trouble: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ text: String) { description = text }
}
