import Foundation

/// Finds which installed app the user named. Blood Drive opens an app only by its full name,
/// but people say "Chrome" for "Google Chrome".
enum Apps {
    enum Match: Equatable {
        case one(String)
        case several([String])
        case none
    }

    static func installed() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", home + "/Applications"]
        let found = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
            .filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
        return Set(found + ["Finder"]).sorted()
    }

    /// `asked` is the name from the model. The user's own words, `said`, decide,
    /// and what they said after a correction counts first.
    static func match(_ asked: String, said: String, installed: [String]) -> Match {
        if let last = afterCorrection(said), case let match = find(asked, in: last, installed), match != .none { return match }
        // The model may still want the app that the user corrected.
        if let last = afterCorrection(said), !named(in: last, installed).isEmpty { return .none }
        return find(asked, in: said, installed)
    }

    private static func find(_ asked: String, in said: String, _ installed: [String]) -> Match {
        let wanted = Set(words(asked))
        guard !wanted.isEmpty else { return .none }
        // "Open Calculator and enter these numbers" names Calculator, and Numbers is also an app.
        if let app = installed.first(where: { $0.lowercased() == asked.lowercased() }), isWhole(app, in: said) { return .one(app) }
        let top = named(in: said, installed)
        if top.count > 1 { return .several(top) }
        guard let app = top.first, !wanted.isDisjoint(with: words(app)) else { return .none }
        return .one(app)
    }

    /// The apps that fit the words best: more words first, then the larger share of the name.
    private static func named(in said: String, _ installed: [String]) -> [String] {
        let heard = Set(words(said))
        func score(_ app: String) -> Double {
            let parts = words(app)
            let hits = isWhole(app, in: said) ? parts.count : parts.filter(heard.contains).count
            return hits == 0 ? 0 : Double(hits) + Double(hits) / Double(parts.count) / 2
        }
        let best = installed.map(score).max() ?? 0
        return best > 0 ? installed.filter { score($0) == best } : []
    }

    private static func isWhole(_ app: String, in said: String) -> Bool {
        let parts = words(app), heard = words(said)
        // Speech to text can write "text edit" for TextEdit.
        return !parts.isEmpty && (Set(heard).isSuperset(of: parts)
            || (parts.count == 1 && parts[0].count >= 6 && heard.joined().contains(parts[0])))
    }

    private static func words(_ text: String) -> [String] {
        let skipped: Set = ["a", "the", "up", "app", "open", "launch", "start", "show", "please", "and", "to", "in"]
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !skipped.contains($0) }
    }
}
