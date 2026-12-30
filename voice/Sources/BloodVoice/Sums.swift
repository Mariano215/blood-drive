import Foundation

/// The numbers that the user said, in digits or in words. Each one has the ways to read it: "two hundred and ten" is
/// 210, or 200 and 10. A number that can't be read for sure is left out, and so is a "one" alone, as in "which one".
func saidNumbers(_ said: String) -> [[[String]]] {
    var text = withoutCommas(said.lowercased())
    for (old, new) in [("(?<=[a-z])-(?=[a-z])", " "), ("(?<=[0-9])(?=[a-z])|(?<=[a-z])(?=[0-9])", " "), ("\\.(?![0-9])", " | "), ("[^a-z0-9. ]", " | ")] {
        text = text.replacingOccurrences(of: old, with: new, options: .regularExpression)
    }
    var found: [[[String]]] = [], run: [String] = []
    for word in text.split(separator: " ").map(String.init) + ["|"] {
        if Double(word) != nil || numberWords[word] != nil || ["and", "hundred", "thousand", "million", "point", "oh"].contains(word) { run.append(word); continue }
        found += readings(run)
        run = []
    }
    return found
}

private let numberWords: [String: Int] = {
    let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                 "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    return Dictionary(uniqueKeysWithValues: small.enumerated().map { ($1, $0) } + tens.enumerated().map { ($1, ($0 + 2) * 10) })
}()

/// One run of number words, without other words between them.
private func readings(_ run: [String]) -> [[[String]]] {
    var run = run
    while run.first == "and" { run.removeFirst() }
    while run.last == "and" { run.removeLast() }
    if run.isEmpty || run == ["one"] || run.contains("point") || run.contains("oh") { return [] }
    if let and = run.firstIndex(of: "and") {
        let parts = readings(Array(run[..<and])) + readings(Array(run[(and + 1)...]))
        // Only "hundred and" and "thousand and" can go on with the same number.
        guard ["hundred", "thousand", "million"].contains(run[and - 1]), let whole = value(run.filter { $0 != "and" }) else { return parts }
        return [[[whole]] + (parts.allSatisfy { $0.count == 1 } ? [parts.flatMap { $0[0] }] : [])]
    }
    if run.allSatisfy({ Double($0) != nil }) {
        // Speech to text can write 5,400 as "5 400".
        if run.count > 1, run[0].count <= 3, run.dropFirst().allSatisfy({ $0.count == 3 && Int($0) != nil }) { return [[[run.joined()], run]] }
        return run.map { [[$0]] }
    }
    if let whole = value(run) { return [[[whole]]] }
    // "Five four zero zero" is one number, or four of them.
    let digits = run.compactMap { word in (numberWords[word] ?? Int(word)).flatMap { $0 < 10 ? String($0) : nil } }
    return digits.count == run.count ? [[[digits.joined()], digits]] : []
}

/// "Fifty four hundred" and "54 hundred" as "5400". Nil if the words are no single number.
private func value(_ run: [String]) -> String? {
    if run.count == 1, Double(run[0]) != nil { return run[0] }
    var total = 0, part: Int?, scale = Int.max
    for word in run {
        switch word {
        case "hundred":
            guard (part ?? 1) > 0, (part ?? 1) < 100 else { return nil }
            part = (part ?? 1) * 100
        case "thousand", "million":
            let size = word == "thousand" ? 1000 : 1_000_000
            guard size < scale, (part ?? 1) < 1_000_000 else { return nil }
            total += (part ?? 1) * size
            (part, scale) = (nil, size)
        default:
            guard let number = numberWords[word] ?? Int(word), number < 1_000_000 else { return nil }
            guard let before = part else { part = number; continue }
            let fits = before % 100 == 0 ? before > 0 && number > 0 && number < 100 : before % 10 == 0 && before % 100 >= 20 && number > 0 && number < 10
            guard fits else { return nil }
            part = before + number
        }
    }
    return String(total + (part ?? 0))
}

/// A number that the user said and that the buttons leave out. A small model can lose or swap a digit of a long one.
func missingNumber(_ names: [String], said: String) -> String? {
    let pressed = names.map { $0 == "Point" ? "." : $0.count == 1 ? $0 : " " }.joined().split(separator: " ").map(String.init)
    return saidNumbers(said).first { ways in !ways.contains { $0.allSatisfy(pressed.contains) } }?.first?.joined(separator: " ")
}

private let sayMark = "Say exactly: "

/// The result of a sum with the sentence for it. It comes from the buttons and the display, and not from the model,
/// so that the user hears a number that was heard wrong.
func withSumSaid(_ result: String, _ names: [String], locale: Locale = .current) -> String {
    let shows = "Calculator now shows "
    guard result.hasPrefix("pressed "), let sum = sumInWords(names) else { return result }
    let number = result.range(of: shows).flatMap { shownNumber(String(result[$0.upperBound...]), locale) }
    return result + ". " + sayMark + (number.map { "\(sum) is \($0)." } ?? "I pressed \(sum) in Calculator.")
}

/// The number on the display in the form for the voice. Nil if it is not sure, because "3,5" said as 35 is worse than no result.
func shownNumber(_ display: String, _ locale: Locale) -> String? {
    let marks: Set<Character> = ["\u{200E}", "\u{200F}", "\u{202A}", "\u{202C}", "\u{2066}", "\u{2069}"]
    var text = display.filter { !$0.isWhitespace && !marks.contains($0) }.replacingOccurrences(of: "\u{2212}", with: "-")
    if let group = locale.groupingSeparator, !group.isEmpty { text = text.replacingOccurrences(of: group, with: "") }
    if let point = locale.decimalSeparator, point != "." {
        guard !text.contains(".") else { return nil }
        text = text.replacingOccurrences(of: point, with: ".")
    }
    guard text.wholeMatch(of: #/-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?/#) != nil else { return nil }
    return text.replacingOccurrences(of: "-", with: "minus ")
}

/// The sentence in such a result.
func sumSentence(in result: String) -> String? { result.range(of: sayMark).map { String(result[$0.upperBound...]) } }

/// "5400 times 20 percent" for the buttons. Nil if they are no sum.
private func sumInWords(_ names: [String]) -> String? {
    let words = ["Add": "plus", "Subtract": "minus", "Multiply": "times", "Divide": "divided by", "Percent": "percent", "Equals": "equals", "Change Sign": "with the other sign"]
    var out: [String] = [], number = ""
    let last = names.lastIndex(of: "Clear").map { Array(names[($0 + 1)...]) } ?? names
    guard last.last == "Equals", last.contains(where: { ["Add", "Subtract", "Multiply", "Divide", "Percent"].contains($0) }) else { return nil }
    for name in last.dropLast() + ["Equals"] {
        if name == "Point" || Int(name) != nil { number += name == "Point" ? "." : name; continue }
        if !number.isEmpty { out.append(number); number = "" }
        out.append(words[name] ?? name)
    }
    return out.dropLast().joined(separator: " ")
}
