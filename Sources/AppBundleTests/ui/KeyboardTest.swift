@testable import AppBundle
import Common
import CoreGraphics
import HotKey
import Testing

/// The drawn keyboard, and which of its keys light up
@MainActor
@Suite(.serializedGlobally)
struct KeyboardTest {
    init() { setUpWorkspacesForTests() }

    private let controlOption: KeyChord.Modifiers = [.control, .option]

    /// A key that is there twice, or under another one, can't be found or pressed
    @Test(arguments: [Keyboard.Form.ansi, .iso])
    func testEveryKeyHasAPlaceOfItsOwn(_ form: Keyboard.Form) {
        let places = Keyboard(form).places
        assertEquals(Set(places.map(\.key)).count, places.count)
        let size = CGRect(origin: .zero, size: Keyboard.size).insetBy(dx: -0.001, dy: -0.001)
        for (index, place) in places.enumerated() {
            #expect(size.contains(place.rect), "\(place.key)")
            #expect(!KeyLabels.label(place.key).isEmpty, "\(place.key)")
            for other in places.dropFirst(index + 1) {
                let shared = place.rect.insetBy(dx: 0.001, dy: 0.001).intersection(other.rect)
                #expect(shared.isEmpty, "\(place.key) and \(other.key)")
            }
        }
    }

    /// The key next to the left shift, and the one at the upper left: § and < on a Swiss German keyboard
    @Test func testTheKeyThatOnlyAnISOKeyboardHas() {
        #expect(Keyboard(.iso).isDrawn(.section))
        #expect(!Keyboard(.ansi).isDrawn(.section))
        #expect(!Keyboard(.iso).isDrawn(.f13))
    }

    private func table() -> ShortcutTable {
        var settings = Settings()
        settings.workspaces.persistent = ["1", "T"]
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [
            Settings.Shortcut(chord: KeyChord([.command], .f13), actions: [.closeWindow]),
        ])]
        return settings.compile(keyForCharacter: { keyNotationToKeyCode[$0.lowercased()] }).shortcuts
    }

    @Test func testTheModifierKeysWithTheMostShortcutsAreThere() {
        let table = table()
        assertEquals(table.modifierSets(ofMode: mainModeId), [controlOption, [.control, .option, .shift], [.command]])
        assertEquals(table.modifierSets(ofMode: "another"), [])
        assertEquals(table.keys([.command], inMode: mainModeId), [.f13])
        assertEquals(table.keys([.control], inMode: mainModeId), [])
    }

    /// What is held on the real keyboard comes before what was chosen with the mouse, which is there again after it
    @Test func testHeldKeysComeBeforeTheChosenOnes() {
        let (model, table) = (KeyboardModel(), table())
        assertEquals(model.modifiers(table), controlOption)
        model.chosen = [.command]
        assertEquals(model.modifiers(table), [.command])
        model.held = [.shift]
        assertEquals(model.modifiers(table), [.shift])
        model.held = []
        assertEquals(model.modifiers(table), [.command])
    }

    /// The keys that do opposite things don't look the same
    @Test func testOppositeActionsHaveTheirOwnSymbols() {
        #expect(Action.resize(.smart, .add(50)).symbol != Action.resize(.smart, .subtract(50)).symbol)
        #expect(Action.layout([.tiles, .horizontal, .vertical]).symbol != Action.layout([.accordion, .horizontal, .vertical]).symbol)
    }
}
