@testable import BaruchKit
import Testing

struct HebrewUseTests {
    @Test func aHebrewKeyboardIsEnough() {
        #expect(HebrewUse.isLikely(keyboards: [["en"], ["he"]], preferred: ["en-US"]))
    }

    @Test func soIsHebrewAmongTheMacsLanguages() {
        #expect(HebrewUse.isLikely(keyboards: [["en"]], preferred: ["en-IL", "he-IL"]))
        #expect(HebrewUse.isLikely(keyboards: [], preferred: ["iw"]))
    }

    @Test func nobodyElseIsAsked() {
        #expect(!HebrewUse.isLikely(keyboards: [["en"], ["ar"], []], preferred: ["en-IL", "yi", "ru"]))
    }

    /// Some keyboards say they can write nearly everything.
    @Test func aKeyboardThatCanAlsoWriteHebrewDoesNotCount() {
        #expect(!HebrewUse.isLikely(keyboards: [["en", "de", "he"]], preferred: ["en-US"]))
    }
}
