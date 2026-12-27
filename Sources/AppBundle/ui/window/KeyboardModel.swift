import AppKit
import Common
import HotKey

/// Which keys the user looks at, and what is open beside them
@MainActor
@Observable
final class KeyboardModel {
    enum Subject: Equatable {
        /// What it does in the mode that is shown
        case chord(KeyChord)
        /// The modifier keys that every workspace has with the key of its name
        case workspaces
    }

    /// What the keys that are pressed next are for
    enum Recording: Equatable {
        /// To see what they do
        case look
        /// The shortcut gets them
        case shortcut(IdentifiedList<Settings.Shortcut>.ID)
        /// A new shortcut that does this gets them
        case new(Action)
    }

    /// On the real keyboard, right now
    var held: KeyChord.Modifiers = []
    /// With the mouse
    var pointed: Key? = nil
    private(set) var open: Subject? = nil
    private(set) var recording: Recording? = nil
    /// The last keys that were recorded can't be those of a shortcut
    private(set) var wasRefused = false
    private var chosenMode = mainModeId
    /// nil: those with the most shortcuts
    private var chosen: KeyChord.Modifiers? = nil

    @ObservationIgnored private let store: SettingsStore
    /// MarSpace's own shortcuts would take the keys that are recorded
    @ObservationIgnored private let pauseHotkeys: @MainActor (Bool) -> Void
    @ObservationIgnored private var keyMonitor: Any? = nil

    init(store: SettingsStore, pauseHotkeys: @escaping @MainActor (Bool) -> Void) {
        self.store = store
        self.pauseHotkeys = pauseHotkeys
    }

    /// The monitor belongs to the app, not to this model: without its end it would keep every key of the app, and the shortcuts would stay off
    isolated deinit { if recording != nil { stopListening() } }

    /// The main one once the chosen one is gone (it was removed, or its making was undone)
    var mode: String { store.settings.modes.contains { $0.name == chosenMode } ? chosenMode : mainModeId }

    /// The held keys count as long as nobody can be typing beside the keyboard
    var modifiers: KeyChord.Modifiers {
        if !held.isEmpty, open == nil || recording != nil { return held }
        if open == .workspaces, let goTo = store.settings.workspaceShortcuts.goTo { return goTo }
        return chosen ?? store.compiled.shortcuts.modifierSets(ofMode: mode).first ?? []
    }

    func press(_ key: Key) {
        if let modifier = KeyChord.Modifiers(key: key) { return choose(modifiers.symmetricDifference(modifier)) }
        let chord = KeyChord(modifiers, key)
        if recording != nil { return recorded(.chord(chord)) }
        if open == .chord(chord) { close() } else { show(.chord(chord)) }
    }

    func choose(_ modifiers: KeyChord.Modifiers) {
        chosen = modifiers
        guard recording == nil else { return }
        switch open {
            case .chord(let chord): show(.chord(KeyChord(modifiers, chord.key)))
            case .workspaces: close()
            case nil: break
        }
    }

    func show(_ subject: Subject) {
        stopRecording()
        (open == nil ? Motion.travel : .surface).run {
            if case .chord(let chord) = subject { chosen = chord.modifiers }
            open = subject
        }
    }

    func close() {
        stopRecording()
        Motion.back.run {
            // The keyboard stays with the modifier keys of the chord that was open. Those that have no shortcut would leave it dark, as if all
            // shortcuts were gone
            if case .chord(let chord) = open, !isInUse(chord.modifiers) { chosen = nil }
            open = nil
        }
    }

    /// The shown mode has shortcuts with them
    func isInUse(_ modifiers: KeyChord.Modifiers) -> Bool { store.compiled.shortcuts.modifierSets(ofMode: mode).contains(modifiers) }

    /// Another window or app has the keyboard. This one doesn't hear anymore that a key is let go, nor what is pressed, and the
    /// shortcuts of MarSpace work again: e.g. the keys that were pressed for a recording open something of macOS
    func loseTheKeyboard() {
        stopRecording()
        held = []
    }

    // MARK: Modes

    func show(mode: String) {
        close()
        Motion.surface.run { (chosenMode, chosen) = (mode, nil) }
    }

    func addMode(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        var isNew = false
        store.update("Add Mode") { isNew = $0.addMode(name) }
        if isNew { show(mode: name) }
    }

    func removeMode() {
        let name = mode
        store.removing("Remove Mode", "The \(name) mode was removed") { settings in settings.modes.removeAll { $0.name == name } }
        show(mode: mainModeId)
    }

    // MARK: Changes

    /// A new shortcut, which wins over what the chord did before
    func add(_ action: Action, on chord: KeyChord) {
        let mode = mode
        store.update("Add Shortcut") { settings in
            guard let index = settings.modes.firstIndex(where: { $0.name == mode }) else { return }
            settings.modes[index].shortcuts.append(Settings.Shortcut(chord: chord, actions: [action]))
        }
    }

    func remove(_ shortcut: IdentifiedList<Settings.Shortcut>.ID) {
        stopRecording()
        store.removing("Delete Shortcut", "Shortcut deleted") { $0.modes[shortcut: shortcut] = nil }
    }

    // MARK: Recording

    func record(_ purpose: Recording) {
        stopRecording()
        (recording, wasRefused) = (purpose, false)
        pauseHotkeys(true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.recorded(RecordedKeys(keyCode: event.keyCode, event.modifierFlags))
            return nil
        }
    }

    func recorded(_ keys: RecordedKeys) {
        switch (keys, recording) {
            case (_, nil): break
            case (.unknown, _): wasRefused = true
            case (.cancel, _): stopRecording()
            case (.chord(let chord), .look): show(.chord(chord))
            case (.chord(let chord), .shortcut(let id)):
                store.update("Change Keys") { $0.modes[shortcut: id]?.chord = chord }
                show(.chord(chord))
            case (.chord(let chord), .new(let action)):
                add(action, on: chord)
                show(.chord(chord))
        }
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        stopListening()
    }

    private func stopListening() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        pauseHotkeys(false)
    }
}
