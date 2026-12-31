import KokoroTTS
import XCTest
@testable import BloodVoice

/// What the Kokoro voices get in place of the text on the screen.
final class SaidTests: XCTestCase {
    func testNumbersAreWords() {
        for (text, said) in [
            ("5400 times 20 percent is 1080.", "five thousand four hundred times twenty percent is one thousand eighty."), ("5,400 and 1,000,000", "five thousand four hundred and one million"),
            ("It is 3.05, or 20%.", "It is three point zero five, or twenty percent."), ("0", "zero"), ("At 7:30, 10:05 PM or 8:00", "At seven thirty, ten oh five PM or eight o'clock"),
            ("the 1st, 2nd and 23rd", "the first, second and twenty third"), ("-5 and 3-5", "minus five and three-five"), ("$4.50 or $20", "four dollars and fifty cents or twenty dollars"),
            ("version 1.2.3", "version one point two point three"), ("call 0123", "call zero one two three"), ("5kg and mp3", "five kg and mp three"), ("no digits here", "no digits here"),
        ] { XCTAssertEqual(Said.words(text), said) }
    }

    func testNamesAreSplitAsPeopleSayThem() {
        for (text, said) in [
            ("TextEdit is open.", "Text Edit is open."), ("DaVinci Resolve", "Da Vinci Resolve"), ("ComfyUI", "Comfy U I"), ("iPhone Mirroring", "i Phone Mirroring"), ("ChatGPT", "Chat G P T"),
            ("MySQLWorkbench", "My S Q L Workbench"), ("the TV app", "the T V app"), ("GIMP and RAW", "GIMP and RAW"), ("McDonald", "McDonald"), ("Xcode, Safari.", "Xcode, Safari."), ("I'm on it. OK?", "I'm on it. OK?"),
        ] { XCTAssertEqual(Said.words(text), said) }
    }

    /// A sound that is not in the alphabet of the voice would be left out without a word.
    func testTheNamesUseOnlySoundsOfTheVoice() throws {
        let list = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/qwen3-speech/models/aufklarer/Kokoro-82M-CoreML/vocab_index.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: list.path), "The Kokoro voice is not on this Mac")
        let voice = try KokoroPhonemizer.loadVocab(from: list)
        voice.addPronunciations(Said.names)
        for (name, sounds) in Said.names { XCTAssertEqual(voice.tokenize(name).count, sounds.unicodeScalars.count + 2, name) }
    }
}
