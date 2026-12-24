/// What the keys do, per mode. The compiler makes it: the engine gets its bindings from it, the window of MarSpace what it shows on the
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

    /// The chords that begin with such an action, those with the fewest modifier keys first
    func chords(inMode mode: String, doing isMeant: (Action) -> Bool) -> [KeyChord] {
        (claims[mode] ?? [:]).keys.filter { winner($0, inMode: mode)?.actions.first.map(isMeant) == true }
            .sorted { ($0.modifiers.rawValue.nonzeroBitCount, $0.modifiers.rawValue, $0.key.carbonKeyCode) < ($1.modifiers.rawValue.nonzeroBitCount, $1.modifiers.rawValue, $1.key.carbonKeyCode) }
    }

    /// The keys of what is all that they do. Of several, those with the fewest modifier keys
    func chords(ofActionsInMode mode: String) -> [Action: KeyChord] {
        chords(inMode: mode) { _ in true }.reduce(into: [:]) { chords, chord in
            guard let actions = winner(chord, inMode: mode)?.actions, let action = actions.singleOrNil() else { return }
            chords[action.withoutSwitches] = chords[action.withoutSwitches] ?? chord
        }
    }

    /// How many chords do something, in all modes
    var workingChords: Int { claims.keys.reduce(0) { $0 + bindings(ofMode: $1).count } }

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
