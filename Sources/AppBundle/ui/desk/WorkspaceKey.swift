import AppKit

/// The key of a workspace, wherever a picture of the desk has the keyboard: it types the name
struct WorkspaceKey: Equatable {
    /// In capitals
    private let typed: String
    let hasOption: Bool

    /// - Parameter characters: what it types without the modifier keys. Option types another character: Option-G is © on a Swiss German keyboard
    /// - Returns: nil for the key of a shortcut: with ⌘ or ⌃, or with fn, which macOS has some for
    init?(characters: String?, _ flags: NSEvent.ModifierFlags) {
        guard let typed = characters?.uppercased(), !typed.isEmpty, flags.isDisjoint(with: [.command, .control, .function]) else { return nil }
        (self.typed, hasOption) = (typed, flags.contains(.option))
    }

    init?(_ event: NSEvent) { self.init(characters: event.charactersIgnoringModifiers, event.modifierFlags) }

    func means(_ workspace: String) -> Bool { workspace.uppercased() == typed }
}
