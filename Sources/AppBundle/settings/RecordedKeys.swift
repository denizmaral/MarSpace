import AppKit
import Common
import HotKey

/// What a key press means while a shortcut is recorded
enum RecordedKeys: Equatable {
    case chord(KeyChord)
    case cancel
    /// No key of a shortcut: the recording goes on
    case unknown

    /// Esc alone cancels. Caps Lock (and fn, the numeric pad) isn't a modifier of a shortcut: with Caps Lock on, Esc was
    /// recorded as the shortcut, and took the Esc key from every app
    init(keyCode: UInt16, _ flags: NSEvent.ModifierFlags) {
        let modifiers = KeyChord.Modifiers(flags)
        let key = Key(carbonKeyCode: UInt32(keyCode))
        self = switch key {
            case .escape where modifiers.isEmpty: .cancel
            case let key?: .chord(KeyChord(modifiers, key))
            case nil: .unknown
        }
    }
}
