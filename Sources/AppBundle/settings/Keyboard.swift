import Carbon
import HotKey

/// The keyboard of this Mac, as it lies on the desk. What is printed on its keys: ``KeyLabels``
struct Keyboard {
    struct Place: Identifiable {
        let key: Key
        /// 1 is the width of a letter
        let rect: CGRect

        var id: Key { key }
    }

    /// A Japanese keyboard is drawn as `ansi`: its keys of its own are missing, like those of a keypad (see ``isDrawn(_:)``)
    enum Form { case ansi, iso }

    let places: [Place]
    static let size = CGSize(width: 14.5, height: 5.7)
    /// macOS keeps them for itself
    static let withoutShortcuts: Set<Key> = [.capsLock, .function]
    /// Of the escape and function keys
    private static let topRow: CGFloat = 0.7

    /// Of the keyboard that was typed on last
    static var ofThisMac: Keyboard { Keyboard(KBGetLayoutType(Int16(LMGetKbdType())) == UInt32(kKeyboardISO) ? .iso : .ansi) }

    init(_ form: Form) {
        var places: [Place] = []
        func row(_ y: CGFloat, height: CGFloat = 1, _ keys: [(key: Key, width: CGFloat)]) {
            var x: CGFloat = 0
            for (key, width) in keys {
                places.append(Place(key: key, rect: CGRect(x: x, y: y, width: width, height: height)))
                x += width
            }
        }
        func wide(_ width: CGFloat, _ keys: Key...) -> [(key: Key, width: CGFloat)] { keys.map { ($0, width) } }

        row(0, height: Self.topRow, wide(1.5, .escape) + wide(13.0 / 12, .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12))
        let digits = Self.topRow, upper = digits + 1, home = upper + 1, lower = home + 1, bottom = lower + 1
        row(digits, wide(1, form == .iso ? .section : .grave, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine, .zero, .minus, .equal) + wide(1.5, .delete))
        let upperLetters = wide(1.5, .tab) + wide(1, .q, .w, .e, .r, .t, .y, .u, .i, .o, .p, .leftBracket, .rightBracket)
        let homeLetters = wide(1.75, .capsLock) + wide(1, .a, .s, .d, .f, .g, .h, .j, .k, .l, .semicolon, .quote)
        let lowerLetters = wide(1, .z, .x, .c, .v, .b, .n, .m, .comma, .period, .slash) + wide(2.25, .rightShift)
        switch form {
            case .iso:
                row(upper, upperLetters)
                row(home, homeLetters + wide(1, .backslash))
                places.append(Place(key: .return, rect: CGRect(x: 13.75, y: upper, width: 0.75, height: 2)))
                row(lower, wide(1.25, .shift) + wide(1, .grave) + lowerLetters)
            case .ansi:
                row(upper, upperLetters + wide(1, .backslash))
                row(home, homeLetters + wide(1.75, .return))
                row(lower, wide(2.25, .shift) + lowerLetters)
        }
        row(bottom, wide(1, .function, .control, .option) + wide(1.25, .command) + wide(5, .space) + wide(1.25, .rightCommand) + wide(1, .rightOption))
        for (key, x, y) in [(Key.leftArrow, 11.5, 0.5), (.upArrow, 12.5, 0), (.downArrow, 12.5, 0.5), (.rightArrow, 13.5, 0.5)] {
            places.append(Place(key: key, rect: CGRect(x: x, y: bottom + y, width: 1, height: 0.5)))
        }
        self.places = places
    }

    func isDrawn(_ key: Key) -> Bool { places.contains { $0.key == key } }
}
