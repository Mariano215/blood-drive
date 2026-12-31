import AppKit
import Foundation

/// Finds which installed app the user named. Blood Drive opens an app only by its full name,
/// but people say "Chrome" for "Google Chrome".
enum Apps {
    enum Match: Equatable {
        case one(String)
        case several([String])
        case none
    }

    /// The names of the installed apps, and of the ones that the user added.
    static func installed() -> [String] {
        Set((paths() + AppRules.added().map(\.path)).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } + ["Finder"]).sorted()
    }

    /// Other names that the user gave to apps: the joined name, and the app.
    static func others() -> [String: String] {
        Dictionary(AppRules.added().flatMap { app in app.names.map { (joined($0), app.name) } }, uniquingKeysWith: { first, _ in first })
    }

    static func paths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", home + "/Applications"]
        return (folders + inner(["/Applications", home + "/Applications"])).flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { folder + "/" + $0 }
        }
    }

    /// The folders inside these, such as "DaVinci Resolve", which has the app with the same name. The background app looks there too.
    private static func inner(_ folders: [String]) -> [String] {
        folders.flatMap { folder in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasSuffix(".app") && !$0.hasPrefix(".") }.map { folder + "/" + $0 } }
    }

    /// `asked` is the name from the model. The user's own words, `said`, decide,
    /// and what they said after a correction counts first.
    static func match(_ asked: String, said: String, installed: [String], others: [String: String] = others()) -> Match {
        let heard = plain(said).split(separator: " ").map(String.init)
        // A name that the user gave to an app, of up to four words, if the model means it too.
        for n in 1...4 where heard.count >= n && afterCorrection(said) == nil {
            for i in 0...(heard.count - n) {
                let name = heard[i..<(i + n)].joined()
                if let app = others[name], installed.contains(app), [name, joined(app)].contains(joined(asked)) { return .one(app) }
            }
        }
        if let direct = directRequest(said, installed: { installed }, others: others), joined(direct.app) == joined(asked) { return .one(direct.app) }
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
        // The model may write "ComfyUI" for "open comfy", when the app is Comfy Desktop.
        guard let app = top.first, !wanted.isDisjoint(with: words(app)) || joined(app).commonPrefix(with: joined(asked)).count >= 4 else { return .none }
        return .one(app)
    }

    /// The apps that fit the words best: more words first, then the larger share of the name.
    private static func named(in said: String, _ installed: [String]) -> [String] {
        let heard = Set(words(said).flatMap { [$0, base([$0])] })
        func score(_ app: String) -> Double {
            let parts = words(app)
            let hits = isWhole(app, in: said) ? parts.count : parts.filter(heard.contains).count
            return hits == 0 ? 0 : Double(hits) + Double(hits) / Double(parts.count) / 2
        }
        let best = installed.map(score).max() ?? 0
        return best > 0 ? installed.filter { score($0) == best } : []
    }

    /// The one app with this name. Speech to text can split a name or get a letter or two of a long one wrong.
    static func named(_ said: [String], _ installed: [String], others: [String: String] = others()) -> String? {
        let heard = said.joined()
        if let app = installed.first(where: { joined($0) == heard }) { return app }
        if let app = others[heard], installed.contains(app) { return app }
        // "ComfyUI", "Comfy UI" or "Comfy" for Comfy Desktop.
        let short = base(said), same = short.count < 3 ? [] : installed.filter { base(plain($0).split(separator: " ").map(String.init)) == short }
        if !same.isEmpty { return same.count == 1 ? same[0] : nil }
        let near = heard.count < 5 ? [] : installed.filter { app in
            let name = joined(app)
            return max(name.count, heard.count) >= 6 && distance(Array(name), Array(heard), atMost: heard.count >= 11 ? 2 : 1)
        }
        if !near.isEmpty { return near.count == 1 ? near[0] : nil }
        // "Company desktop" or "coffee desktop" for Comfy Desktop: one word was heard wrong, but it starts the same.
        let alike = installed.filter { app in
            let parts = plain(app).split(separator: " ").map(String.init)
            guard parts.count == said.count, parts.count > 1 else { return false }
            let wrong = zip(parts, said).filter { $0 != $1 }
            return wrong.count == 1 && wrong[0].0.count > 3 && wrong[0].0.prefix(2) == wrong[0].1.prefix(2)
        }
        return alike.count == 1 ? alike[0] : nil
    }

    /// The one app with exactly this name, or with this name and only a word such as Desktop after it: "comfy" for Comfy Desktop.
    static func whole(_ said: String, _ installed: [String]) -> String? {
        if let app = installed.first(where: { joined($0) == said }) { return app }
        let same = said.count < 3 ? [] : installed.filter { base(plain($0).split(separator: " ").map(String.init)) == base([said]) }
        return same.count == 1 ? same[0] : nil
    }

    /// The only app that has all of these words in its name, such as Google Chrome for "chrome". One of the words must be a long one.
    static func partly(_ said: [String], _ installed: [String]) -> String? {
        guard said.contains(where: { $0.count >= 4 }) else { return nil }
        let fit = parts(said, installed)
        return fit.count == 1 ? fit[0] : nil
    }

    /// The apps that have all of these words in their names.
    static func parts(_ said: [String], _ installed: [String]) -> [String] {
        installed.filter { Set(said).isSubset(of: plain($0).split(separator: " ").map(String.init)) }
    }

    /// The only app whose name starts like these words, such as Calculator for "calc". That is near, not sure.
    static func startsLike(_ said: [String], _ installed: [String]) -> String? {
        // More words are more than a name, as in "open notes and wait".
        guard said.count <= 2 else { return nil }
        let heard = said.joined()
        let fit = installed.filter { joined($0).commonPrefix(with: heard).count >= 4 }
        return fit.count == 1 ? fit[0] : nil
    }

    /// The only app that the text names with its whole name, if the text has at most two other words.
    static func alone(in said: String, _ installed: [String]) -> String? {
        let top = named(in: said, installed)
        guard top.count == 1, isWhole(top[0], in: said), plain(said).split(separator: " ").count <= words(top[0]).count + 2 else { return nil }
        return top[0]
    }

    /// If two words that follow each other are the name of an installed app, also as speech to text can get it wrong.
    static func hears(_ text: String, _ installed: [String]) -> Bool {
        let said = plain(text).split(separator: " ").map(String.init)
        return zip(said, said.dropFirst()).contains { named([$0, $1], installed) != nil }
    }

    /// The names of the apps that run now, as their files are called.
    static func running() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL?.deletingPathExtension().lastPathComponent })
    }

    /// If the text has the whole name of an installed app.
    static func names(_ text: String, _ installed: [String]) -> Bool {
        let joined = " " + plain(text) + " "
        return installed.contains { joined.contains(" \(plain($0)) ") }
    }

    /// The name without the words that people leave out or change, such as Desktop in "Comfy Desktop" and UI in "ComfyUI".
    private static func base(_ name: [String]) -> String {
        let extra: Set = ["desktop", "ui", "u", "i", "app", "studio"]
        guard let first = name.first else { return "" }
        let kept = [first] + name.dropFirst().filter { !extra.contains($0) }
        let last = kept[kept.count - 1]
        return (kept.dropLast() + [last.count > 5 && last.hasSuffix("ui") ? String(last.dropLast(2)) : last]).joined()
    }

    static func joined(_ name: String) -> String { plain(name).replacingOccurrences(of: " ", with: "") }

    /// If so few letters must change to make one from the other.
    private static func distance(_ a: [Character], _ b: [Character], atMost limit: Int) -> Bool {
        guard abs(a.count - b.count) <= limit else { return false }
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var corner = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let new = min(row[j + 1] + 1, row[j] + 1, corner + (x == y ? 0 : 1))
                corner = row[j + 1]
                row[j + 1] = new
            }
        }
        return row[b.count] <= limit
    }

    private static func isWhole(_ app: String, in said: String) -> Bool {
        let parts = words(app), heard = words(said)
        // Speech to text can write "text edit" for TextEdit.
        return !parts.isEmpty && (Set(heard).isSuperset(of: parts)
            || (parts.count == 1 && parts[0].count >= 6 && heard.joined().contains(parts[0])))
    }

    private static func words(_ text: String) -> [String] {
        let skipped: Set = ["a", "the", "up", "app", "open", "launch", "start", "show", "close", "quit", "exit", "please", "and", "to", "in"]
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !skipped.contains($0) }
    }
}
