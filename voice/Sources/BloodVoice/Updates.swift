import Foundation
import Packaged

/// Tells the user about a newer version. It only asks GitHub for the number of the newest one: it never downloads or
/// runs anything. After a click, the downloaded app updates itself, see OneClick.swift. With a source build, the
/// click opens the web page.
enum Updates {
    static let button = OneApp.current == nil ? "Get the update" : "Update Now"
    /// How the Settings window asks the app for the update: this line, if the app set this variable.
    static let request = "install the update", asks = "BLOOD_VOICE_CAN_UPDATE"
    private static let repository = "Mariano215/blood-drive"
    /// Built here, because an address in the answer could lead anywhere.
    static let page = URL(string: "https://github.com/\(repository)/releases/latest")!
    static let question = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    /// The numbers of a version. Anything else, such as "newest" or "1.2-beta", is no version.
    struct Version: Comparable, CustomStringConvertible {
        let numbers: [Int]
        init?(_ text: String) {
            let parts = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
            guard (1...3).contains(parts.count), parts.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
            numbers = parts.compactMap { Int($0) } + Array(repeating: 0, count: 3 - parts.count)
        }
        var description: String { numbers.map(String.init).joined(separator: ".") }
        static func < (a: Version, b: Version) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
    }

    /// The version of this app. A program from the build folder has none.
    static let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(Version.init)

    /// What the last answer said, for the app and its Settings window, which is a program of its own.
    static var store = UserDefaults.standard
    private static let found = "newestVersion", asked = "updateAnswerAt"

    /// The newer version, if there is one. This asks nobody.
    static func available(_ current: Version? = current) -> Version? {
        guard let current, let newest = store.string(forKey: found).flatMap(Version.init), newest > current else { return nil }
        return newest
    }

    /// When GitHub answered last.
    static var lastAnswer: Date? { store.object(forKey: asked) as? Date }

    /// Once a day is enough. Without the internet nobody was asked, so the next try can be sooner.
    static func isDue(_ now: Date = Date()) -> Bool {
        guard let lastAnswer else { return true }
        // A date in the future comes from a wrong clock.
        return lastAnswer > now || now.timeIntervalSince(lastAnswer) >= 86400
    }

    /// Returns false if there was no usable answer. What is known from before then stays.
    static func check(_ current: Version? = current, at address: URL = question) async -> Bool {
        guard current != nil else { return false }
        // No cookies and nothing saved. The usual headers would name the app's version, macOS and the user's languages.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: address, timeoutInterval: 10)
        request.setValue("blood-drive", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request) else { return false }
        store.set(Date(), forKey: asked)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newest = (json["tag_name"] as? String).flatMap(Version.init) else { return false }
        store.set("\(newest)", forKey: found)
        return true
    }
}
