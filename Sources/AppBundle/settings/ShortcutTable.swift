/// What the keys do, per mode. The compiler makes it: the engine gets its bindings from it, the settings window what it shows on the
/// keyboard and next to a workspace
struct ShortcutTable: Equatable, Sendable {
    /// Something that is to happen when the chord is pressed
    struct Claim: Equatable, Sendable {
        enum Source: Hashable, Sendable {
            /// Generated from the name of the workspace, see ``Settings/WorkspaceShortcuts``
            case workspace(String)
            case shortcut(IdentifiedList<Settings.Shortcut>.ID)
        }

        let source: Source
        let actions: [Action]
        /// nil: it takes no keys. It has no action yet, or an invalid one
        let binding: HotkeyBinding?
    }

    /// In the order they were made: the shortcuts of the workspaces, then the user's
    private(set) var claims: [String: [KeyChord: [Claim]]] = [:]

    func claims(_ chord: KeyChord, inMode mode: String) -> [Claim] { claims[mode]?[chord] ?? [] }

    /// The one that the chord runs: the last one that works, so that a shortcut of the user wins over the one of a workspace
    func winner(_ chord: KeyChord, inMode mode: String) -> Claim? { claims(chord, inMode: mode).last { $0.binding != nil } }

    /// The modifier keys that do something with another key, those with the most shortcuts first
    func modifierSets(ofMode mode: String) -> [KeyChord.Modifiers] {
        let counts = (claims[mode] ?? [:]).keys.reduce(into: [:]) { $0[$1.modifiers, default: 0] += 1 }
        return counts.sorted { ($1.value, $0.key.rawValue) < ($0.value, $1.key.rawValue) }.map(\.key)
    }

    func bindings(ofMode mode: String) -> [String: HotkeyBinding] {
        (claims[mode] ?? [:]).keys.reduce(into: [:]) { bindings, chord in
            guard let binding = winner(chord, inMode: mode)?.binding else { return }
            bindings[binding.descriptionWithKeyCode] = binding
        }
    }

    mutating func add(_ claim: Claim, _ chord: KeyChord, inMode mode: String) {
        claims[mode, default: [:]][chord, default: []].append(claim)
    }
}
