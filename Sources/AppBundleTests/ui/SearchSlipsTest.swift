@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

/// Slips of the fingers, on a full desk with the settings: what is found in spite of them, and what isn't shown because of them
@MainActor
@Suite(.serializedGlobally)
struct SearchSlipsTest {
    init() { setUpWorkspacesForTests() }

    private func found(_ query: String) -> [Search.Entry] { FullDesk.search.found(by: query, limit: .max, prices: FullDesk.prices) }

    private func titles(_ query: String) -> [String] { found(query).map(\.title) }

    @Test(arguments: [
        ("safri", "Safari"), ("terminl", "Terminal"), ("shotcuts", "Shortcuts"), ("alendar", "Calendar"), // A letter is missing
        ("sagari", "Safari"), ("calender", "Calendar"), ("rerminal", "Terminal"), // Wrong
        ("saffari", "Safari"), ("slackl", "Slack"), ("xterminal", "Terminal"), // Too many
        ("terminla", "Terminal"), ("mial", "Mail"), ("xocde", "Xcode"), // Swapped
        ("calne", "Calendar"), ("temri", "Terminal"), ("obsidna", "Obsidian"), // Half typed
        ("visaul studio", "Visual Studio Code"), ("ficus left", "Focus left"), ("focsu lfet", "Focus left"), // One of the words, both
        ("mircosfot exel", "Microsoft Excel"), ("acordoin", "Accordion padding"), // Two slips in a long word
        ("éxcle", "Microsoft Excel"), ("1passwrod", "1Password"),
        ("wrkspace", "Workspace 1"), // Its name, before all windows that are on one
    ])
    func testASlipStillFindsIt(typed: String, first: String) {
        assertEquals(titles(typed).first, first)
    }

    /// The commands beside them take nothing away: what is typed for an app finds that app
    @Test(arguments: [
        ("safri", "Safari"), ("terminl", "Terminal"), ("calender", "Calendar"), ("mial", "Mail"), ("xocde", "Xcode"), ("obsidna", "Obsidian"), ("1passwrod", "1Password"),
        ("visaul studio", "Visual Studio Code"), ("spoitfy", "Spotify"), ("focsu lfet", "Focus left"), ("balnce", "Balance the sizes"),
    ])
    func testASlipFindsItBesideTheCommands(typed: String, first: String) {
        assertEquals(FullDesk.withCommands.found(by: typed, limit: 1, prices: FullDesk.prices).map(\.title), [first])
    }

    /// The gaps have their name from the heading above them. The whole word is before the beginning of another one, "pas" of 1Password
    @Test func testTheHeadingOfASettingToo() {
        assertEquals(found("gpas").prefix(3).map(\.target), [.setting(.gapsBetweenWindows), .setting(.gapsAtTheEdges), .setting(.noGapsAroundSingleWindow)])
    }

    /// One window of several of the same app
    @Test func testTheTitleOfAWindowToo() {
        assertEquals(found("safari gihtub").map(\.subtitle), ["GitHub – Pull requests waiting for a review"])
        assertEquals(found("reusme").map(\.subtitle), ["Résumé tips – How to write one that gets read"])
    }

    @Test(arguments: [("terminla", "Terminal"), ("safri", "Safari"), ("calender", "Calendar"), ("spoitfy", "Spotify")])
    func testItStaysFirstAtEveryKey(typed: String, first: String) {
        for count in 2 ... typed.count {
            let typed = String(typed.prefix(count))
            assertEquals(titles(typed).first, first, additionalMsg: typed)
        }
    }

    /// Nobody types the whole word to find out whether the slip was forgiven. Reported by the owner: "Cls" and "Clsu" showed nothing, "Clsud" found "claude" in
    /// the title of a window
    @Test(arguments: [("fprecast", "forecast"), ("rwcipe", "Recipe"), ("huosehold", "Household"), ("fmily", "Family")])
    func testASlipInATitleIsForgivenFromTheThirdLetterOn(typed: String, inTheTitle word: String) {
        for count in 3 ... typed.count {
            let typed = String(typed.prefix(count))
            for search in [FullDesk.search, FullDesk.withCommands] {
                #expect(search.found(by: typed, limit: .max, prices: FullDesk.prices).contains { $0.subtitle.contains(word) }, "\(typed)")
            }
        }
    }

    /// Each of them is one slip away from other words too, but from this one a likely slip: the key beside the right one, a letter that is missing, two that are swapped
    @Test(arguments: [("mwe", "Meeting notes"), ("sls", "Slack"), ("hpu", "Household"), ("fmi", "Family"), ("dsa", "Dashboard")])
    func testTheLikelierSlipIsFirst(typed: String, inTheTitle words: String) {
        let first = FullDesk.withCommands.found(by: typed, limit: 1, prices: FullDesk.prices).first
        #expect(first?.subtitle.contains(words) == true, "\(typed): \(first?.title ?? "") \(first?.subtitle ?? "")")
    }

    /// Ü lies beside P, and U doesn't. It's compared without its dots, but that isn't the key that was pressed
    @Test(arguments: ["üer", "ÜER"])
    func testAnUmlautIsAnotherKey(typed: String) {
        assertEquals(FullDesk.withCommands.found(by: typed, limit: 1, prices: FullDesk.germanPrices).map(\.subtitle), ["Personal"])
    }

    /// Who types it right waits for no prices
    @Test func testNoSlipNoPrices() {
        var asked = 0
        func prices() -> SlipPrices { asked += 1; return FullDesk.prices }
        for typed in ["", "saf", "focus left"] { _ = FullDesk.withCommands.found(by: typed, limit: 1, prices: prices()) }
        assertEquals(asked, 0)
        _ = FullDesk.withCommands.found(by: "sfa", limit: 1, prices: prices())
        assertEquals(asked, 1)
    }

    /// Whoever types it right sees nothing else: "word" is only a slip away from each workspace
    @Test(arguments: ["Word", "Mail", "Notes", "Slack", "Finder", "Safari", "Preview", "Calendar", "Microsoft", "Screenshots"])
    func testWhatIsTypedRightIsAlone(name: String) {
        for count in 3 ... name.count { // From here on a slip is allowed
            let typed = String(name.prefix(count))
            // Whatever has it as it's typed isn't a slip, also a setting that has it in its note
            let others = found(typed).filter { !$0.texts.contains { $0.text.localizedCaseInsensitiveContains(typed) } }
            assertEquals(others.map(\.title), [], additionalMsg: typed)
        }
    }

    /// They are in the middle of "Screenshots". But nothing begins with them, so they may be a slip
    @Test func testWhatHasTheLettersInsideIsBeforeASlip() {
        let titles = titles("shot")
        assertEquals(titles.first, "Finder")
        #expect(titles.contains("Shortcuts"))
    }

    @Test(arguments: [
        "qz", "xi", // A slip would leave a single right letter
        "photoshop 2025", "20261202", // Another number is another thing
        "safari inbix", // The slip is forgiven, but no window of Safari has an inbox
        "discord", "dropbox", "evernote", "todoist", "trello", "blender", "linear", "handbrake", "bitwarden", "jupyter", // Not on the desk
    ])
    func testNoiseIsNotShown(typed: String) {
        assertEquals(titles(typed), [])
        assertEquals(FullDesk.withCommands.found(by: typed, limit: .max, prices: FullDesk.prices).map(\.title), [])
    }
}

/// How far a word is from others
struct TypedWordTest {
    @Test func testTheSlipsAreCounted() {
        func slips(_ typed: String, _ word: String) -> Int? { TypedWord(typed, FullDesk.prices).match(word[...], slips: 2)?.slips.count }
        assertEquals(slips("mail", "mail"), 0)
        assertEquals(slips("mal", "mail"), 1)
        assertEquals(slips("maul", "mail"), 1)
        assertEquals(slips("mauil", "mail"), 1)
        assertEquals(slips("mial", "mail"), 1) // Two that are swapped are one slip
        assertEquals(slips("liam", "mail"), nil)
        assertEquals(slips("pat", "tap"), 2) // Not if they aren't beside each other
        assertEquals(slips("mial", "mailbox"), 1) // Only the beginning counts
        assertEquals(slips("mial", "hotmail"), nil)
        assertEquals(slips("miil", "m"), nil)
        assertEquals(slips("щкола", "школа"), 1) // Letters, not bytes
    }

    /// But one slip that is unlikely is closer than two that are likely
    @Test func testOfAsManySlipsTheLikelierIsCloser() throws {
        func slips(_ typed: String, _ word: String) throws -> TypedWord.Slips { try #require(TypedWord(typed, FullDesk.prices).match(word[...], slips: 2)?.slips) }
        #expect(try slips("cls", "cla") < slips("cls", "clo")) // Beside it, far away
        #expect(try slips("fro", "for") < slips("fro", "fri")) // Swapped, beside it
        #expect(try slips("mail", "maiil") < slips("mail", "mapl")) // Missing, far away
        #expect(try slips("mail", "mpil") < slips("mail", "nsil"))
    }

    @Test func testTheClosestWordCounts() {
        var typed = MistypedWord(TypedWord("calender", FullDesk.prices))
        func closest(_ words: [Substring]) -> (Int, TypedWord.Extent)? { typed.closest(of: words).map { ($0.slips.count, $0.extent) } }
        #expect(closest(["colander", "calendar"])! == (1, .wholeWord))
        #expect(closest(["calendars", "calendar", "colander"])! == (1, .wholeWord))
        #expect(closest(["calendars"])! == (1, .beginning))
        #expect(closest(["mail", "terminal"]) == nil)
        #expect(closest(["colander"])! == (2, .wholeWord))
    }

    @Test func testALongerWordMayHaveMoreSlips() {
        func allowed(_ typed: String) -> Int { TypedWord(typed, FullDesk.prices).slipsAllowed }
        assertEquals(["ab", "abc", "abcdefg", "abcdefgh", "abcdefghijkl"].map(allowed), [0, 1, 1, 2, 3])
        assertEquals(["123", "12345678"].map(allowed), [0, 0])
    }
}

/// The desk of somebody who uses many apps, written by hand: windows with their titles, and the workspaces and the settings of the first launch
@MainActor
enum FullDesk {
    private static let windows: [(workspace: String, app: String, title: String)] = [
        ("B", "Safari", "Résumé tips – How to write one that gets read"),
        ("B", "Safari", "GitHub – Pull requests waiting for a review"),
        ("B", "Safari", "Weather forecast for Zurich: rain in the afternoon"),
        ("B", "Google Chrome", "Dashboard - Google Analytics - Last 28 days"),
        ("B", "Google Chrome", "Flight tickets to Istanbul, cheap flights and airlines | Compare"),
        ("B", "Firefox", "Recipe: Lentil soup with lemon and mint - Cooking at home"),
        ("B", "Zen", "Issue #482: Window jumps to another monitor after waking up · example/project"),
        ("C", "Xcode", "WindowController.swift — Edited"),
        ("C", "Xcode", "main.swift — Playground"),
        ("C", "Visual Studio Code", "docker-compose.yml — backend — Visual Studio Code"),
        ("C", "Visual Studio Code", "● CHANGELOG.md — release-notes — Visual Studio Code"),
        ("F", "Finder", "Downloads"),
        ("F", "Finder", "Screenshots"),
        ("F", "Preview", "Rental agreement signed scan.pdf – Page 3 of 12"),
        ("F", "Adobe Photoshop 2026", "banner.psd @ 66.7% (RGB/8)"),
        ("F", "Figma", "Design system – Components"),
        ("F", "1Password", "Personal"),
        ("M", "Mail", "Inbox – 14 unread"),
        ("M", "Calendar", "December 2026"),
        ("M", "Messages", "Family"),
        ("N", "Notes", "Shopping list"),
        ("N", "Reminders", "Today"),
        ("N", "Obsidian", "Meeting notes 2026-12-01 - Vault"),
        ("S", "Spotify", "Bach – Goldberg Variations"),
        ("S", "System Settings", "Displays"),
        ("T", "Terminal", "swift build — zsh — 120×40"),
        ("T", "Terminal", "ssh admin@server.example — -zsh — 80×24"),
        ("W", "Microsoft Word", "Application letter final (2).docx - Compatibility Mode"),
        ("W", "Microsoft Excel", "Household expenses and savings.xlsx"),
        ("W", "Microsoft Teams", "Weekly planning | Microsoft Teams"),
        ("Z", "Slack", "design-reviews (Channel) - Acme - 2 new items - Slack"),
        ("Z", "Telegram", "Telegram"),
        ("Z", "zoom.us", "Zoom Meeting"),
    ]

    private static let ids = windows.indices.map { OpaqueWindowId(UInt64($0 + 1)) }
    private static let titles = Dictionary(uniqueKeysWithValues: zip(ids, windows.map(\.title)))
    private static let picture = DeskPicture(workspaces: Settings.defaults.workspaces.persistent.map { name in
        let windows = zip(ids, windows).filter { $1.workspace == name }.map { WindowPicture(id: $0, appName: $1.app) }
        return WorkspacePicture(name: name, isEffectivelyEmpty: windows.isEmpty, windows: windows)
    })

    /// Of a US keyboard
    nonisolated static let prices = SlipPrices(Keyboard(.ansi)) { character(of: $0) }

    /// Of a German one: Z and Y have changed places, and there are more letters
    nonisolated static let germanPrices: SlipPrices = {
        let others: [Key: Character] = [.y: "z", .z: "y", .leftBracket: "ü", .semicolon: "ö", .quote: "ä", .minus: "ß"]
        return SlipPrices(Keyboard(.iso)) { others[$0] ?? character(of: $0) }
    }()

    nonisolated private static func character(of key: Key) -> Character? { key.description.count == 1 ? key.description.lowercased().first : nil }

    /// The search over all apps
    static let withCommands = Search(picture, titles: titles, recent: [], Settings.defaults.compile().shortcuts, modes: [mainModeId], mode: mainModeId, windowsAboveTheCommands: 7)

    static let search: Search = {
        var settings = Settings.defaults
        settings.windowRules = [
            Settings.WindowRule(condition: .init(appBundleId: "com.example.calculator"), actions: [.layout([.floating])]),
            Settings.WindowRule(condition: .init(appBundleId: "com.example.podcasts"), actions: [.moveWindowToWorkspace("S")]),
        ]
        return Search(picture, titles: titles, recent: [], settings)
    }()
}
