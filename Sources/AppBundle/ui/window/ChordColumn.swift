import Common
import HotKey
import SwiftUI

/// Beside the keyboard: everything that the chord does, and what it could do
struct ChordColumn: View {
    let chord: KeyChord
    let model: KeyboardModel
    @Environment(SettingsStore.self) private var store

    var body: some View {
        let compiled = store.compiled
        let claims = compiled.shortcuts.claims(chord, inMode: model.mode)
        let winner = compiled.shortcuts.winner(chord, inMode: model.mode)
        VStack(alignment: .leading, spacing: 20) {
            ChordCaps(chord: chord)
            if chord.isUsedByApps, model.mode == mainModeId {
                Text(claims.isEmpty ? "Apps use this key: with a shortcut, they don't get it anymore" : "Apps don't get this key anymore").note()
            }
            if let winner { does(winner, compiled, losesTo: nil) }
            ForEach(claims.filter { $0.source != winner?.source }, id: \.source) { does($0, compiled, losesTo: winner) }
            if !claims.contains(where: \.isOfTheUser) {
                Pane {
                    NewActionRow(title: claims.isEmpty ? "Choose what it does" : "Do something else", context: .shortcut) { action in
                        Motion.surface.run { model.add(action, on: chord) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func does(_ claim: ShortcutTable.Claim, _ compiled: SettingsStore.Compiled, losesTo winner: ShortcutTable.Claim?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch claim.source {
                case .workspace: WorkspaceShortcut(claim: claim) { model.show(.workspaces) }
                case .shortcut(let id):
                    if let shortcut = store.settings.modes[shortcut: id] { ShortcutEditor(id: id, last: shortcut, model: model) }
            }
            if winner != nil, claim.binding != nil { Text("The one above has the keys").note().padding(.horizontal, 16) }
            ForEach(compiled.problems(of: claim), id: \.message) { ProblemNote(problem: $0) }
        }
    }
}

/// It comes from the name of the workspace: only the modifier keys can be changed, those of all workspaces
private struct WorkspaceShortcut: View {
    let claim: ShortcutTable.Claim
    let showKeys: () -> Void

    var body: some View {
        Pane {
            HStack(spacing: 12) {
                ActionFace(action: claim.actions.first)
                Text(claim.summary).font(.body14).foregroundStyle(.text)
            }
            .paneRow()
            Button(action: showKeys) {
                LabeledRow(title: "Keys of all workspaces") { Image(systemName: "chevron.right").font(.micro).foregroundStyle(.faint) }.contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ShortcutEditor: View {
    let id: IdentifiedList<Settings.Shortcut>.ID
    /// It may be removed while it's shown
    let last: Settings.Shortcut
    let model: KeyboardModel
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let shortcut = Binding($store.settings[dynamicMember: \.modes[shortcut: id]], or: last)
        let isRecording = model.recording == .shortcut(id)
        Pane {
            ActionRows(actions: shortcut.actions, context: .shortcut)
            LabeledRow(title: "Repeats while held") {
                Switch(title: "Repeats while held", isOn: Binding(get: { shortcut.wrappedValue.repeats }, set: { shortcut.wrappedValue.repeatsWhileHeld = $0 }))
            }
        }
        HStack(spacing: 20) {
            QuietButton(title: isRecording ? "Cancel" : "Change keys", symbol: isRecording ? "xmark" : "keyboard") {
                if isRecording { model.stopRecording() } else { model.record(.shortcut(id)) }
            }
            QuietButton(title: "Delete", symbol: "trash") { Motion.surface.run { model.remove(id) } }
        }
        .padding(.horizontal, 16)
    }
}

/// The modifier keys that every workspace has with the key of its name
struct WorkspaceKeysColumn: View {
    @Environment(SettingsStore.self) private var store
    private static let defaults = Settings.WorkspaceShortcuts()

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Every workspace").font(.heading).foregroundStyle(.text)
                Text("With these keys and the one of its name").note()
            }
            Pane {
                keys("Go there", $store.settings.workspaceShortcuts.goTo, Self.defaults.goTo)
                if store.settings.workspaceShortcuts.goTo != nil {
                    LabeledRow(title: "Again goes back") { Switch(title: "Again goes back", isOn: $store.settings.workspaceShortcuts.goToTogglesBack) }
                }
            }
            Pane { keys("Move the window there", $store.settings.workspaceShortcuts.moveWindowTo, Self.defaults.moveWindowTo) }
            ForEach(store.compiled.problems(at: .workspaceShortcuts), id: \.message) { ProblemNote(problem: $0) }
            Text(names).note()
        }
    }

    private var names: String {
        let names = store.settings.workspaces.persistent.filter { $0.count == 1 }
        return names.isEmpty ? "A workspace whose name is one key gets them" : names.joined(separator: " ")
    }

    private func keys(_ title: String, _ modifiers: Binding<KeyChord.Modifiers?>, _ whenTurnedOn: KeyChord.Modifiers?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.body14).foregroundStyle(.text)
                Spacer()
                Switch(title: title, isOn: Binding(get: { modifiers.wrappedValue != nil }, set: { modifiers.wrappedValue = $0 ? whenTurnedOn : nil }))
            }
            if let set = modifiers.wrappedValue {
                HStack(spacing: 6) {
                    ForEach(KeyChord.Modifiers.named, id: \.symbol) { key in
                        Chip(title: key.symbol, isOn: Binding(get: { set.contains(key.modifier) }, set: { _ in modifiers.wrappedValue = set.symmetricDifference(key.modifier) }))
                            .accessibilityLabel(key.name)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .paneRow()
    }
}

private struct ProblemNote: View {
    let problem: SettingsProblem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.waiting).frame(width: 7, height: 7)
            Text(problem.message.prefix { $0 != "\n" }).note() // Below it a command lists what it takes
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

extension Text {
    /// A line about what stands next to it
    func note() -> some View { font(.caption13).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
}

extension ShortcutTable.Claim {
    fileprivate var isOfTheUser: Bool { if case .shortcut = source { true } else { false } }
}
