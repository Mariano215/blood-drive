import Foundation

/// Writes a text so that the Kokoro voices say it right. They know no digits, so they say "ex" for each number, and they
/// guess at names such as TextEdit. Only the voice gets this text: the screen and the log keep the real one.
enum Said {
    static func words(_ text: String) -> String {
        var text = text.replacing(#/(\d),(?=\d{3}(\D|$))/#) { "\($0.1)" }
        text.replace(#/\$(\d+)\.(\d\d)(?!\d)/#) { "\(number($0.1)) dollars and \(number($0.2)) cents" }
        text.replace(#/\$(\d+(?:\.\d+)?)/#) { "\(number($0.1)) dollars" }
        text.replace(#/(^|[^\d:.])(\d{1,2}):(\d\d)(?![\d:])/#) { "\($0.1)\(number($0.2)) \($0.3 == "00" ? "o'clock" : $0.3.hasPrefix("0") ? "oh \(number($0.3.dropFirst()))" : number($0.3))" }
        text.replace(#/(^|[^\w.])(\d{1,3})(st|nd|rd|th)\b/#) { "\($0.1)\(ordinal($0.2))" }
        // A sign before the number, and not the line in "3-5".
        text.replace(#/(^|\s)[-\u{2212}](?=\d)/#) { "\($0.1)minus " }
        // "5kg" and "mp3" are two words.
        text.replace(#/([A-Za-z])(?=\d)/#) { "\($0.1) " }
        text.replace(#/(\d)(?=[A-Za-z])/#) { "\($0.1) " }
        text.replace(#/\d+(?:\.\d+)*/#) { number($0.0) }
        text.replace("%", with: " percent")
        // TextEdit, ComfyUI and iPhone are written as one word, but said as two. "McDonald" is one.
        text.replace(#/([A-Za-z]*?[a-z])(?=[A-Z])/#) { $0.1 == "Mc" ? "Mc" : "\($0.1) " }
        text.replace(#/([A-Z])(?=[A-Z][a-z]{2})/#) { "\($0.1) " }
        text.replace(#/\b[A-Z]{2,4}\b/#) { letters.contains(String($0.0)) ? $0.0.map(String.init).joined(separator: " ") : String($0.0) }
        return text
    }

    /// Said letter by letter. The voice reads others as a word, such as GIMP and RAW.
    private static let letters: Set = ["API", "AR", "CSS", "CPU", "DCP", "GPT", "GPU", "HDR", "HTML", "ID", "IP", "LM", "OBS", "OS", "PC", "PDF", "RGB", "ROI", "SQL", "TV", "UI", "URL", "US", "USB", "VLC", "VPN", "VS"]

    /// Names that are not in its dictionary, or are wrong there, in its own alphabet.
    static let names = [
        "automator": "ˈɔɾəmˌAɾəɹ", "balena": "bəlˈAnə", "blackmagic": "blˈækmˌæʤɪk", "canva": "kˈænvə", "dropbox": "dɹˈɑpbˌɑks", "etcher": "ˈɛʧəɹ",
        "evernote": "ˈɛvəɹnˌOt", "fairlight": "fˈɛɹlˌIt", "figma": "fˈɪɡmə", "firefox": "fˈIəɹfˌɑks", "freeform": "fɹˈifˌɔɹm", "fullscreen": "fˈʊlskɹˌin",
        "grapher": "ɡɹˈæfəɹ", "homebrew": "hˈOmbɹˌu", "launchpad": "lˈɔnʧpˌæd", "iina": "ˈinə", "lightroom": "lˈItɹˌum", "logi": "lˈɑʤi", "microsoft": "mˈIkɹəsˌɔft", "nex": "nˈɛks",
        "ollama": "Olˈɑmə", "paychex": "pˈAʧˌɛks",
        "skool": "skˈul", "spotify": "spˈɑɾəfˌI", "suno": "sˈunO", "tailscale": "tˈAlskˌAl", "trello": "tɹˈɛlO", "vinci": "vˈɪnʧi", "xcode": "ˈɛkskˌOd", "zilla": "zˈɪlə",
    ]

    /// Digits after a point are said one by one, and so is a number that begins with 0, such as a phone number.
    private static func number(_ digits: Substring) -> String {
        let parts = digits.split(separator: ".")
        // "1.2.3" is a version.
        if parts.count > 2 { return parts.map(number).joined(separator: " point ") }
        let whole = parts[0].count > 1 && (parts[0].hasPrefix("0") || parts[0].count > 15) ? oneByOne(parts[0]) : spell(parts[0])
        return parts.count == 1 ? whole : "\(whole) point \(oneByOne(parts[1]))"
    }

    private static func oneByOne(_ digits: Substring) -> String { digits.map { spell(Substring(String($0))) }.joined(separator: " ") }

    private static func spell(_ digits: Substring) -> String {
        let speller = NumberFormatter()
        speller.locale = Locale(identifier: "en_US")
        speller.numberStyle = .spellOut
        // "Twenty-one" with a line is one word that the voice does not know.
        return Int(digits).flatMap { speller.string(from: NSNumber(value: $0)) }?.replacing("-", with: " ") ?? String(digits)
    }

    private static func ordinal(_ digits: Substring) -> String {
        var words = spell(digits).split(separator: " ").map(String.init)
        let last = words.removeLast()
        let special = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]
        return (words + [special[last] ?? (last.hasSuffix("y") ? last.dropLast() + "ieth" : last + "th")]).joined(separator: " ")
    }
}
