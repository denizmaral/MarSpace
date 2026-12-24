@testable import AppBundle
import Foundation
import SwiftUI
import Testing

/// The window binds, edits and removes by id (IdentifiedList): a view of a removed element (a column that slides out, a
/// text field that ends editing) reads what it was given and writes nothing. SwiftUI builds a view again after its element was
/// removed: by index, it read past the end (a crash when a window rule was deleted)
@MainActor
@Suite
struct SettingsBindingTest {
    @MainActor private final class Rows {
        var values: IdentifiedList<Int> = [1, 2, 3]
    }

    private func element(_ id: UUID, of list: Binding<IdentifiedList<Int>>, or fallback: Int) -> Binding<Int> {
        Binding(list[dynamicMember: \.[id: id]], or: fallback)
    }

    @Test func testElementOfARemovedRow() {
        let rows = Rows()
        let list = Binding(get: { rows.values }, set: { rows.values = $0 })
        let thirdId = rows.values.ids[2]
        let third = element(thirdId, of: list, or: 3)
        rows.values[id: thirdId] = nil
        assertEquals(third.wrappedValue, 3)
        third.wrappedValue = 9 // Writes nothing
        assertEquals(Array(rows.values), [1, 2])
        // Created after the element was removed
        let removed = element(thirdId, of: list, or: 0)
        assertEquals(removed.wrappedValue, 0)
        removed.wrappedValue = 9
        assertEquals(Array(rows.values), [1, 2])
        // An element that is there is read and written, wherever it moved
        let firstId = rows.values.ids[0]
        rows.values.move(fromOffsets: [0], toOffset: 2)
        element(firstId, of: list, or: 0).wrappedValue = 7
        assertEquals(Array(rows.values), [2, 7])
    }

    /// The ids stay with their elements, whatever changes the list
    @Test func testIdsFollowTheirElements() {
        var list: IdentifiedList<String> = ["a", "b", "c"]
        let (a, b, c) = (list.ids[0], list.ids[1], list.ids[2])
        list.move(fromOffsets: [2], toOffset: 0)
        assertEquals(list.ids, [c, a, b])
        list.swapAt(0, 2)
        assertEquals(Array(list), ["b", "a", "c"])
        assertEquals(list.ids, [b, a, c])
        list.sort()
        assertEquals(list.ids, [a, b, c])
        list[1] = "B" // In place
        assertEquals(list[id: b], "B")
        list.removeAll { $0 == "a" }
        assertEquals(list.ids, [b, c])
        list.append("d")
        assertEquals(list.count, 3)
        #expect(!Set([a, b, c]).contains(list.lastId!)) // A new element, a new id
    }

    /// Stored as a plain array: the file format doesn't know the ids. And they don't count for equality
    @Test func testAPlainArrayOnDiskAndEqualityWithoutIds() throws {
        let list: IdentifiedList<Int> = [1, 2]
        let encoded = try JSONEncoder().encode(list)
        assertEquals(String(decoding: encoded, as: UTF8.self), "[1,2]")
        let decoded = try JSONDecoder().decode(IdentifiedList<Int>.self, from: encoded)
        assertEquals(decoded, list)
        #expect(decoded.ids != list.ids)
    }

    /// Esc cancels the recording of a shortcut, also with Caps Lock on (it was recorded as the shortcut then)
    @Test func testEscCancelsTheRecordingOfAShortcut() {
        assertEquals(RecordedKeys(keyCode: 53, []), .cancel)
        assertEquals(RecordedKeys(keyCode: 53, [.capsLock]), .cancel)
        assertEquals(RecordedKeys(keyCode: 53, [.capsLock, .function, .numericPad]), .cancel)
        assertEquals(RecordedKeys(keyCode: 53, [.control]), .chord(KeyChord(.control, .escape))) // ⌃Esc is a shortcut
        assertEquals(RecordedKeys(keyCode: 53, [.capsLock, .shift]), .chord(KeyChord(.shift, .escape)))
        assertEquals(RecordedKeys(keyCode: 0, [.capsLock]), .chord(KeyChord([], .a)))
        assertEquals(RecordedKeys(keyCode: 49, [.function]), .unknown) // fn Space isn't Space
        assertEquals(RecordedKeys(keyCode: 49, [.function, .control]), .unknown)
        assertEquals(RecordedKeys(keyCode: 49, [.option, .command]), .chord(KeyChord([.option, .command], .space)))
        assertEquals(RecordedKeys(keyCode: 123, [.function, .numericPad, .control]), .chord(KeyChord(.control, .leftArrow))) // It always has the flag
        assertEquals(RecordedKeys(keyCode: 96, [.function]), .chord(KeyChord([], .f5)))
        assertEquals(RecordedKeys(keyCode: 200, [.control]), .unknown) // No key that a shortcut can have
    }
}
