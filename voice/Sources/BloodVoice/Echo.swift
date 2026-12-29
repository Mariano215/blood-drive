import Foundation

/// Finds Blood Drive's own voice in what the microphone heard. macOS removes most of the echo, but not from
/// every speaker: a Bluetooth speaker plays so late that its sound comes back as if somebody said it.
enum Echo {
    /// These words always count as the user's, unless Blood Drive just said them at that place.
    private static let urgent: Set = ["stop", "wait", "no", "cancel", "quit", "quiet", "enough", "hold", "pause", "shut", "hey"]

    /// True if all of `heard` can be the echo of `said`. A few wrong words are allowed, because the echo is not clear.
    static func matches(_ heard: String, _ said: String) -> Bool {
        let heard = words(heard)
        guard !heard.isEmpty else { return false }
        let other = notSaid(heard, words(said))
        // "Stop" alone must always work, also when the answer has that word in it.
        if heard == ["stop"] || other.contains(where: urgent.contains) { return false }
        return other.count * 6 <= heard.count
    }

    /// What the user said when the echo came before or after it: "the result is stop that" is "stop that".
    static func removed(from heard: String, _ said: String) -> String {
        let parts = heard.split(separator: " ").map(String.init), said = words(said)
        func isSaid(_ part: ArraySlice<String>) -> Bool {
            let w = words(part.joined(separator: " "))
            return w.count > 1 && notSaid(w, said, room: 0).isEmpty
        }
        // Three words or more, because people repeat a word or two of an answer when they ask about it.
        let front = (3...max(3, parts.count)).last { $0 <= parts.count && isSaid(parts[..<$0]) } ?? 0
        let rest = parts[front...]
        let back = (3...max(3, rest.count)).last { $0 <= rest.count && isSaid(rest.suffix($0)) } ?? 0
        return rest.dropLast(back).joined(separator: " ")
    }

    /// The words of `heard` that are not in the best matching part of `said`, in order.
    private static func notSaid(_ heard: [String], _ said: [String], room: Int = 2) -> [String] {
        var best = heard
        for start in said.indices {
            let part = Array(said[start..<min(said.count, start + heard.count + room)])
            // The longest list of words that both have in the same order.
            var table = [[Int]](repeating: [Int](repeating: 0, count: part.count + 1), count: heard.count + 1)
            for i in heard.indices.reversed() {
                for j in part.indices.reversed() {
                    table[i][j] = same(heard[i], part[j]) ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
            guard heard.count - table[0][0] < best.count else { continue }
            var other: [String] = [], i = 0, j = 0
            while i < heard.count {
                if j < part.count, same(heard[i], part[j]) { i += 1; j += 1 }
                else if j < part.count, table[i][j + 1] >= table[i + 1][j] { j += 1 }
                else { other.append(heard[i]); i += 1 }
            }
            best = other
            if best.isEmpty { break }
        }
        return best
    }

    /// The same word, a piece of it, because an echo often starts in the middle of a word, or nearly the same,
    /// such as "primary" for "primarily".
    private static func same(_ heard: String, _ said: String) -> Bool {
        if heard == said { return true }
        guard heard.count > 2, !urgent.contains(heard) else { return false }
        let begin = heard.commonPrefix(with: said).count
        return said.hasPrefix(heard) || said.hasSuffix(heard) || (begin > 3 && begin * 3 >= max(heard.count, said.count) * 2)
    }

    private static func words(_ text: String) -> [String] {
        plain(text).split(separator: " ").flatMap { word -> [String] in
            guard let number = Int(word) else { return [String(word)] }
            let spelled = NumberFormatter()
            spelled.locale = Locale(identifier: "en_US")
            spelled.numberStyle = .spellOut
            return plain(spelled.string(from: number as NSNumber) ?? "").split(separator: " ").map(String.init)
        }
    }
}
