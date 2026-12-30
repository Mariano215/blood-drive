import Foundation

/// Sorts out what the user meant from what they said. Only sure things are decided here.
/// Words such as "like" can be filler or not, so those are left to the model.

/// The text without sounds that are never words. Empty if nothing was meant.
func withoutFiller(_ text: String) -> String {
    let never: Set = ["um", "umm", "uh", "uhh", "uhm", "erm", "hmm", "hm", "mhm"]
    // These can be words inside a sentence, so they only count as filler when nothing else was said.
    let alone: Set = ["mm", "huh", "ah", "er"]
    let kept = text.split(separator: " ").filter {
        let parts = $0.lowercased().split { !$0.isLetter && !$0.isNumber }
        // A sign alone has no parts. It counts, as in "20 %".
        return parts.isEmpty || !parts.allSatisfy { never.contains(String($0)) }
    }
    let hasWords = kept.contains { word in
        word.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { !never.contains(String($0)) && !alone.contains(String($0)) }
    }
    return hasWords ? kept.joined(separator: " ") : ""
}

/// What follows the last correction, as in "open Safari, no wait, Chrome". Nil if there is none.
func afterCorrection(_ text: String) -> String? {
    let words = " " + plain(text) + " "
    let marks = [" no ", " wait ", " i mean ", " actually ", " scratch that ", " make that ", " sorry ", " instead "]
    guard let end = marks.compactMap({ words.range(of: $0, options: .backwards)?.upperBound }).max() else { return nil }
    let rest = words[end...].trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? nil : rest
}

let correctionInstructions = """
    The user spoke and corrected themselves. Write the sentence again as they finally meant it, and nothing else. \
    Remove the part that was corrected and the words of the correction. Keep every other word. If nothing was corrected, repeat the sentence unchanged. Examples:
    "add two and three no wait two and four" -> add two and four
    "open notes sorry i mean mail and write to ann" -> open mail and write to ann
    "press one plus one actually one plus nine equals" -> press one plus nine equals
    "there is no milk is there" -> there is no milk is there
    "divide ten by two no by five" -> divide ten by five
    """

/// Takes the model's corrected sentence only if every word in it is the user's own.
func checkedCorrection(_ corrected: String, of text: String) -> String {
    let words = plain(corrected).split(separator: " ")
    return !words.isEmpty && Set(words).isSubset(of: plain(text).split(separator: " ")) ? words.joined(separator: " ") : text
}

/// True for "open Mail, no, never mind". Nothing may run then, whatever the model decides.
func tookItBack(_ text: String) -> Bool {
    let words = " " + withoutFiller(plain(text))
    return [" never mind", " nevermind", " forget it", " forget that", " cancel that", " scratch that", " dont do that"].contains { words.hasSuffix($0) }
}

func plain(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
}

/// "I cannot close Comfy Desktop." The model doesn't know what Blood Drive can do, so it may not say that.
func deniesPower(_ text: String) -> Bool {
    plain(text).contains(#/\b(i (cant|cannot|can not|could not|couldnt|wont be able|am unable|am not able|am not allowed|do not have|dont have)|im (unable|not able|not allowed))\b/#)
}

/// Holds back the first sentence of an answer until it is clear that it does not deny what Blood Drive can do.
struct DenialGuard {
    private var held = "", decided = false
    private(set) var denied = false

    /// `on` is false if the user asked for nothing on this Mac. Then nothing is held back.
    init(on: Bool) { decided = !on }

    /// What may be spoken now.
    mutating func add(_ text: String) -> String {
        if denied { return "" }
        if decided { return text }
        held += text
        return held.contains { ".!?\n".contains($0) } ? finish() : ""
    }

    mutating func finish() -> String {
        if decided || denied { return "" }
        if deniesPower(held) { denied = true; return "" }
        decided = true
        return held
    }
}

/// Finds the start of an answer that must never be spoken: the mark for speech that was meant for somebody else,
/// or a tool call that a small model wrote as text.
struct SkipMark {
    static let text = "[skip]"
    private var start = ""
    private var decided = false
    private(set) var skipped = false
    private(set) var brokenCall = false
    private static let calls = allTools.compactMap { $0["name"] as? String }.flatMap { [$0 + "{", $0 + "[", $0 + "(", "call:" + $0] }

    /// Returns what may be spoken. Holds text back only while it can still be the mark.
    mutating func add(_ piece: String) -> String {
        if brokenCall { start += piece }
        if skipped || brokenCall { return "" }
        if decided { return piece }
        start += piece
        let seen = start.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if seen.hasPrefix(Self.text) { skipped = true; return "" }
        if Self.calls.contains(where: seen.hasPrefix) { brokenCall = true; return "" }
        if ([Self.text] + Self.calls).contains(where: { $0.hasPrefix(seen) }) { return "" }
        decided = true
        return start
    }

    /// The tool call that a small model wrote as text, such as open_app{app:Mail}. Nil if it is not complete.
    /// `runTool` checks it against the user's words like any other call.
    var call: (name: String, arguments: [String: Any])? {
        let text = start.replacingOccurrences(of: "<|\"|>", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
        guard brokenCall, let end = text.last, "}])".contains(end), let name = allTools.compactMap({ $0["name"] as? String }).first(where: text.contains),
              let colon = text.range(of: name).flatMap({ text[$0.upperBound...].firstIndex { ":=".contains($0) } }) else { return nil }
        let values = text[text.index(after: colon)...].split { "{}[](),\"'".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !values.isEmpty else { return nil }
        switch name {
        case "open_app", "close_app": return (name, ["app": values[0]])
        case taskName: return (name, ["request": values.joined(separator: ", ")])
        default: return (name, ["names": values])
        }
    }

    /// Text that was held back but was not the mark after all.
    mutating func finish() -> String {
        defer { decided = true }
        return decided || skipped || brokenCall ? "" : start
    }
}
