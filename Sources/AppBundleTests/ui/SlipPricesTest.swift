@testable import AppBundle
import Common
import HotKey
import Testing

/// Which slip is likelier, on which keyboard
struct SlipPricesTest {
    private let us = FullDesk.prices
    private let german = FullDesk.germanPrices

    @Test func testAKeyWithinReachIsLikelier() {
        let far = us.wrong("q", insteadOf: "m")
        #expect(us.wrong("s", insteadOf: "a") < us.wrong("w", insteadOf: "a")) // Beside it, over the one beside it
        #expect(us.wrong("w", insteadOf: "a") < far)
        assertEquals(us.wrong("d", insteadOf: "a"), far) // The second one is out of reach already, and wrong is wrong
        assertEquals(us.wrong("a", insteadOf: "s"), us.wrong("s", insteadOf: "a"))
    }

    @Test func testItIsTheKeyboardThatCounts() {
        #expect(german.wrong("z", insteadOf: "t") < us.wrong("z", insteadOf: "t"))
        #expect(us.wrong("y", insteadOf: "t") < german.wrong("y", insteadOf: "t"))
        assertEquals(german.wrong("ü", insteadOf: "p"), german.wrong("o", insteadOf: "p")) // One on each side
    }

    /// Whatever the layout of this Mac is: what two keys beside each other type is close
    @MainActor
    @Test func testTheKeyboardOfThisMac() throws {
        func character(_ key: Key) throws -> Character { try #require(KeyLabels.character(key)) }
        let prices = SlipPrices.ofThisMac
        #expect(try prices.wrong(character(.a), insteadOf: character(.s)) < prices.wrong(character(.a), insteadOf: character(.l)))
    }

    /// Of another alphabet
    @Test func testALetterThatNoKeyHasIsAsWrongAsAnyOther() {
        assertEquals(us.wrong("щ", insteadOf: "a"), us.wrong("p", insteadOf: "a"))
    }

    @Test func testALetterThatIsTooMany() {
        func price(_ word: String, _ index: Int) -> Double { us.tooMany(index, of: Array(word)) }
        #expect(price("maail", 2) < price("masil", 2)) // The key that was pressed twice, the one beside it that was touched
        #expect(price("masil", 2) < price("mzgil", 2)) // Far from both
        assertEquals(price("masil", 2), price("saail", 0)) // Beside the one before it or the one after it
    }
}
