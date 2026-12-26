import Common
import Testing

struct ControlCharactersTest {
    /// A title that would write to the clipboard of the terminal, one that would write over the line before, and one with the short form of ESC [
    @Test(arguments: [
        ("a\u{1B}]52;c;eA==\u{07}b", "a␛]52;c;eA==␇b"),
        ("1 | Mail\r2 | Bank", "1 | Mail␍2 | Bank"),
        ("a\r\nb", "a␍\nb"),
        ("\u{9B}2J\u{7F}\u{0}", "\u{FFFD}2J␡␀"),
    ]) func testATitleGivesTheTerminalNoCommands(title: String, shown: String) {
        #expect(title.withVisibleControlCharacters == shown)
    }

    @Test func testTheRestStaysAsItIs() {
        let table = "1\tMäil – 日本 👩‍💻\n2\té"
        #expect(table.withVisibleControlCharacters == table)
    }
}
