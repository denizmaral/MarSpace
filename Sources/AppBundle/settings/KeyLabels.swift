import AppKit
import Carbon
import Common
import HotKey

/// The labels of the keys on the current keyboard layout of macOS (QWERTZ, AZERTY, Dvorak, …): a shortcut is stored by its
/// physical key, it's shown with what is printed on that key
@MainActor
enum KeyLabels {
    /// E.g. ⌃⌥Z on a Swiss German keyboard for the key that is Y on a US keyboard
    static func symbols(_ chord: KeyChord) -> String {
        chord.modifiers.symbols.joined() + label(chord.key)
    }

    /// What each key types, per key code, for the current keyboard layout: asking the layout is expensive, a list shows hundreds of keys
    private static var typed: [UInt32: String?] = [:]

    /// The key that types the character, per character, for the current keyboard layout
    private static var keysByLabel: [String: Key]? = nil

    /// Counts the changes of the keyboard layout, for the views
    @Observable
    @MainActor
    final class Layout {
        fileprivate(set) var changes = 0
    }

    private static let layout = Layout()

    /// The keyboard layout of macOS changed
    static func layoutChanged() {
        typed = [:]
        keysByLabel = nil
        layout.changes += 1
    }

    /// The key that types the character (a letter, a digit, …) on the keyboard layout of macOS. Not the keypad
    static func key(typing character: String) -> Key? {
        if keysByLabel == nil {
            let keypad = UInt32(kVK_ANSI_KeypadDecimal) ... UInt32(kVK_ANSI_Keypad9)
            let labels = (UInt32(0) ..< 128).compactMap { code -> (Key, String)? in
                guard !keypad.contains(code), let key = Key(carbonKeyCode: code), special[key] == nil, KeyChord.Modifiers(key: key) == nil else { return nil }
                return (key, label(key))
            }
            keysByLabel = keysByCharacter(labels)
        }
        return keysByLabel?[character.uppercased()]
    }

    /// The key that types each character, from the label of every key (in key code order: the first key wins). A letter or a
    /// digit that no key types without modifiers (the digits of AZERTY, the Latin letters of a Cyrillic layout) is the key at
    /// its place on a US keyboard, unless that key types another letter or digit
    nonisolated static func keysByCharacter(_ labels: [(key: Key, label: String)]) -> [String: Key] {
        var keys: [String: Key] = [:]
        for (key, label) in labels where keys[label] == nil {
            keys[label] = key
        }
        let latin = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init))
        let labelOfKey = Dictionary(labels.map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })
        let us = keyNotationToKeyCode
        for character in latin.sorted() where keys[character] == nil {
            guard let key = us[character.lowercased()], let label = labelOfKey[key], !latin.contains(label) else { continue }
            keys[character] = key
        }
        return keys
    }

    static func label(_ key: Key) -> String {
        if let special = special[key] { return special }
        if let modifier = KeyChord.Modifiers(key: key) { return modifier.symbols.joined() }
        return typedText(key)?.uppercased() ?? key.description
    }

    /// The letter, the digit or the sign that the key types without modifiers on the keyboard layout of macOS: ü, not Ü
    static func character(_ key: Key) -> Character? {
        guard special[key] == nil, KeyChord.Modifiers(key: key) == nil, let text = typedText(key), text.count == 1 else { return nil }
        return text.first
    }

    private static func typedText(_ key: Key) -> String? {
        _ = layout.changes // Who shows it hears about another layout
        if let known = typed[key.carbonKeyCode] { return known }
        let text = typedCharacter(key.carbonKeyCode)
        typed.updateValue(text, forKey: key.carbonKeyCode)
        return text
    }

    private static let special: [Key: String] = [
        .return: "↩", .tab: "⇥", .space: "Space", .delete: "⌫", .forwardDelete: "⌦", .escape: "⎋",
        .leftArrow: "←", .rightArrow: "→", .upArrow: "↑", .downArrow: "↓",
        .home: "↖", .end: "↘", .pageUp: "⇞", .pageDown: "⇟", .keypadEnter: "⌤",
        .capsLock: "⇪", .function: "fn",
    ]

    /// The character that the key types without modifiers on the current keyboard layout
    private static func typedCharacter(_ keyCode: UInt32) -> String? {
        guard let source = unsafe TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = unsafe TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = unsafe Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = unsafe layoutData.withUnsafeBytes { bytes in
            unsafe UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, characters.count, &length, &characters,
            )
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(decoding: characters.prefix(length), as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text
    }
}

extension KeyChord.Modifiers {
    /// In the order of the menus of macOS
    static let named: [(modifier: Self, symbol: String, name: String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
    ]

    /// "⌃ Control"
    var title: String { Self.named.filter { contains($0.modifier) }.lazy.map { "\($0.symbol) \($0.name)" }.joined(separator: " ") }

    var symbols: [String] { Self.named.filter { contains($0.modifier) }.map(\.symbol) }

    /// Of the modifier key itself. nil: another key. Right and left are the same to a shortcut
    init?(key: Key) {
        switch key {
            case .control, .rightControl: self = .control
            case .option, .rightOption: self = .option
            case .shift, .rightShift: self = .shift
            case .command, .rightCommand: self = .command
            default: return nil
        }
    }
}

/// When the keyboard layout of macOS changes, the key labels follow it, and so do the keys of the workspace shortcuts (the
/// key that types the name of the workspace): the settings are applied again
@MainActor
func startObservingKeyboardLayout() {
    DistributedNotificationCenter.default().addObserver(
        forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main,
    ) { _ in
        MainActor.assumeIsolated {
            KeyLabels.layoutChanged()

            Task.startUnstructured { await SettingsStore.shared.reapply() }
        }
    }
}
