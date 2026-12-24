import Common
import HotKey
import SwiftUI

/// The shortcuts on the keyboard that they are pressed on. Holding modifier keys lights up the keys that do something with them. A click on
/// a key opens what it does beside the keyboard
struct ShortcutsPlace: View {
    let size: CGSize
    let picture: DeskPicture
    @Bindable var model: KeyboardModel
    @Environment(SettingsStore.self) private var store
    private static let largestKey: CGFloat = 78
    private static let headline: CGFloat = 72
    private static let spacing: CGFloat = 30
    /// The row under the keyboard has at least the height of a pill, and that of a low key
    private static let pill = MainLabel.height
    private static let lowKey: CGFloat = 0.7

    var body: some View {
        let keyboard = Keyboard.ofThisMac
        let isOpen = model.open != nil
        let width = size.width - 2 * WindowGeometry.margin - (isOpen ? WindowGeometry.margin + WindowGeometry.column : 0)
        let room = size.height - WindowGeometry.bar - WindowGeometry.margin
        let unit = min(width / Keyboard.size.width, (room - Self.headline - 2 * Self.spacing) / (Keyboard.size.height + Self.lowKey), Self.largestKey)
        let height = Self.headline + 2 * Self.spacing + unit * Keyboard.size.height + max(Self.pill, unit * Self.lowKey)
        let top = WindowGeometry.bar + (room - height) / 2
        HStack(alignment: .top, spacing: WindowGeometry.margin) {
            VStack(spacing: Self.spacing) {
                headline.frame(height: Self.headline)
                ZStack(alignment: .topLeading) {
                    ForEach(keyboard.places) { place in
                        key(place.key, place.rect.size, unit, delay: Self.delay(place.rect))
                            .offset(x: place.rect.minX * unit, y: place.rect.minY * unit)
                            .zIndex(model.pointed == place.key ? 1 : 0)
                    }
                }
                .frame(width: Keyboard.size.width * unit, height: Keyboard.size.height * unit, alignment: .topLeading)
                underTheKeyboard(keyboard, unit)
            }
            .frame(width: Keyboard.size.width * unit)
            if let open = model.open {
                Group {
                    switch open {
                        case .chord(let chord): ChordColumn(chord: chord, model: model)
                        case .workspaces: WorkspaceKeysColumn()
                    }
                }
                .scrollsAsColumn(bottom: WindowGeometry.margin)
                .frame(height: size.height - top)
                .transition(WindowView.beside)
            }
        }
        .padding(.top, top)
        .frame(width: size.width, height: size.height, alignment: .top)
        .onModifierKeysChanged(mask: [.control, .option, .shift, .command], initial: false) { _, keys in model.held = .init(keys) }
        .onDisappear {
            model.held = []
            model.stopRecording()
        }
    }

    private func key(_ key: Key, _ size: CGSize, _ unit: CGFloat, delay: Double) -> some View {
        let (compiled, modifiers) = (store.compiled, model.modifiers)
        let chord = KeyChord(modifiers, key)
        let claims = compiled.shortcuts.claims(chord, inMode: model.mode)
        let modifier = KeyChord.Modifiers(key: key)
        let action = (compiled.shortcuts.winner(chord, inMode: model.mode) ?? claims.last)?.actions.first
        return KeyView(
            label: KeyLabels.label(key),
            size: CGSize(width: size.width * unit, height: size.height * unit),
            unit: unit,
            state: modifier.map { modifiers.isSuperset(of: $0) ? .held : .idle } ?? (claims.isEmpty ? .idle : .lit),
            isModifier: modifier != nil,
            isMarked: model.pointed == key || model.open == .chord(chord),
            isPointed: model.pointed == key,
            app: action?.workspace.flatMap { name in picture.workspaces.first { $0.name == name }?.appBundleUrls.first },
            symbol: action?.symbol,
            hasProblem: claims.contains { !compiled.problems(of: $0).isEmpty },
            words: claims.isEmpty && modifier == nil ? "Free" : claims.map(\.summary).joined(separator: ". "),
            delay: delay,
        ) { model.press(key) }
            .onHover { inside in
                if inside { model.pointed = key } else if model.pointed == key { model.pointed = nil }
            }
            .disabled(Keyboard.withoutShortcuts.contains(key))
    }

    /// The light goes out from the modifier keys at the lower left
    private static func delay(_ rect: CGRect) -> Double {
        // The keyboard is much wider than high: a row counts more than a key, or the light would only go sideways
        let (dx, dy) = (rect.midX - 1.5, (rect.midY - Keyboard.size.height) * 1.6)
        return Motion.delay(ofKeysAway: (dx * dx + dy * dy).squareRoot())
    }

    /// What the key under the mouse does, or what can be done here
    private var headline: some View {
        VStack(spacing: 8) {
            if let key = model.pointed, let modifier = KeyChord.Modifiers(key: key) {
                headline(modifier.title, "Hold it or click it to see the keys that go with it")
            } else if let key = model.pointed, !Keyboard.withoutShortcuts.contains(key) {
                headline(of: KeyChord(model.modifiers, key))
            } else {
                switch model.recording {
                    case .look: headline("Press the keys", howToEnd)
                    case .shortcut: headline("Press the new keys, or click them", howToEnd)
                    case .new(let action): headline("Press the keys for “\(action.summary)”", "Or click them. \(howToEnd)")
                    case nil where !model.isInUse(model.modifiers):
                        let keys = model.modifiers.symbols.joined(separator: " ")
                        headline(keys.isEmpty ? "No shortcut is on a key alone" : "Nothing is on \(keys) yet", "Click a key to give it a shortcut, or hold other keys")
                    case nil: headline("Hold ⌃, ⌥, ⇧ or ⌘ to see what the keys do", "Click a key to change what it does, or a free one to give it a shortcut")
                }
            }
        }
    }

    private var howToEnd: String { model.wasRefused ? "These keys can't be a shortcut, try others. Esc cancels" : "Esc cancels" }

    private func headline(of chord: KeyChord) -> some View {
        let compiled = store.compiled
        let claims = compiled.shortcuts.claims(chord, inMode: model.mode)
        let claim = compiled.shortcuts.winner(chord, inMode: model.mode) ?? claims.last
        let more = switch model.recording {
            case .shortcut, .new: "Click it to use these keys"
            case nil where claims.isEmpty: "Click it to choose what it does"
            case nil, .look: claims.flatMap { compiled.problems(of: $0) }.map(\.reason).joined(separator: ". ")
        }
        return Group {
            HStack(spacing: 16) {
                ChordCaps(chord: chord)
                Text(claim?.summary ?? "Free").font(.heading).foregroundStyle(claim == nil ? .faint : .text).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(height: 40)
            note(more)
        }
    }

    @ViewBuilder
    private func headline(_ words: String, _ more: String) -> some View {
        Text(words).font(.heading).foregroundStyle(.text).lineLimit(1).minimumScaleFactor(0.6).frame(height: 40)
        note(more)
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.body14).foregroundStyle(.quiet).lineLimit(1)
    }

    private func underTheKeyboard(_ keyboard: Keyboard, _ unit: CGFloat) -> some View {
        let others = store.compiled.shortcuts.keys(model.modifiers, inMode: model.mode).filter { !keyboard.isDrawn($0) }
        return HStack(spacing: 20) {
            ModeChoice(model: model)
            Spacer(minLength: 0)
            if !others.isEmpty {
                HStack(spacing: 0) { ForEach(others, id: \.self) { key($0, CGSize(width: 1, height: Self.lowKey), unit, delay: 0) } }
            }
            modifierSets
            Spacer(minLength: 0)
            QuietButton(title: WindowPlace.workspaces.title, symbol: WindowPlace.workspaces.symbol, isSymbolOnly: model.open != nil) { if model.open == .workspaces { model.close() } else { model.show(.workspaces) } }
                .help("The keys that every workspace has")
            QuietButton(title: "Find", symbol: "keyboard", isSymbolOnly: model.open != nil) { model.record(.look) }
                .help("Press the keys of a shortcut to see what they do")
            ActionChooser(context: .shortcut) { model.record(.new($0)) } label: {
                MainLabel(title: "Add Shortcut", symbol: "plus", isSymbolOnly: model.open != nil)
            }
            .fixedSize()
            .help("Choose what it does, then press its keys")
        }
        .padding(.horizontal, KeyView.gap)
        .frame(height: max(Self.pill, unit * Self.lowKey))
    }

    /// Every set of modifier keys that has shortcuts, to choose one without holding it
    private var modifierSets: some View {
        let modifiers = model.modifiers
        return HStack(spacing: 8) {
            ForEach(store.compiled.shortcuts.modifierSets(ofMode: model.mode), id: \.self) { set in
                let isChosen = modifiers == set
                Button { model.choose(set) } label: {
                    Text(set.isEmpty ? "Alone" : set.symbols.joined(separator: " "))
                        .font(.body14.weight(.medium))
                        .foregroundStyle(isChosen ? .onAccent : .text)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 16)
                        .frame(height: Self.pill)
                        .background(isChosen ? .accent : .well, in: .capsule)
                }
                .buttonStyle(Pressed())
                .accessibilityLabel(set.isEmpty ? "Keys without a modifier" : KeyChord.Modifiers.named.filter { set.contains($0.modifier) }.map(\.name).joined(separator: " "))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .animation(Motion.surface.allowed, value: modifiers)
    }
}

/// Which of the modes the keyboard shows. One is made and removed here too
private struct ModeChoice: View {
    let model: KeyboardModel
    @Environment(SettingsStore.self) private var store
    @State private var newName: String? = nil
    @FocusState private var isNaming: Bool

    var body: some View {
        if let name = newName {
            Field(title: "Name of the new mode", text: Binding(get: { name }, set: { newName = $0 }), prompt: "New mode")
                .frame(width: 130)
                .focused($isNaming)
                .onAppear { isNaming = true }
                .onSubmit {
                    model.addMode(name)
                    newName = nil
                }
                .onExitCommand { newName = nil }
                .onChange(of: isNaming) { if !isNaming { newName = nil } }
        } else {
            Choice(title: "Mode", value: "\(model.mode.capitalized) mode", ink: .text) {
                ChoiceOptions(
                    title: "Mode", options: store.settings.modes.map { ($0.name, $0.name.capitalized) },
                    selection: Binding(get: { model.mode }, set: { model.show(mode: $0) }),
                )
                Divider()
                Button("New Mode…") { newName = "" }
                if model.mode != mainModeId { Button("Remove the \(model.mode.capitalized) Mode") { model.removeMode() } }
            }
            .help("A mode is a set of shortcuts, there until a shortcut switches to another one")
        }
    }
}

private struct KeyView: View {
    enum State { case idle, lit, held }

    let label: String
    let size: CGSize
    let unit: CGFloat
    let state: State
    let isModifier: Bool
    /// The mouse is over it, or it is open beside the keyboard
    let isMarked: Bool
    let isPointed: Bool
    let app: URL?
    let symbol: String?
    let hasProblem: Bool
    let words: String
    /// Until the light reaches it
    let delay: Double
    let press: () -> Void
    /// Half of what is between two keys
    static let gap: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.key(ofHeight: size.height), style: .continuous)
        Button(action: press) {
            ZStack {
                shape.fill(.pane)
                shape.fill(state == .held ? .accent : .raised).opacity(state == .idle ? 0 : 1)
                shape.strokeBorder(isMarked ? .accent : .lineStrong, lineWidth: isMarked ? Line.strong : Line.thin).opacity(state == .lit || isMarked && state == .idle ? 1 : 0)
                face
                if hasProblem { Circle().fill(.waiting).frame(width: unit * 0.13).padding(unit * 0.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing) }
            }
            .padding(Self.gap)
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .scaleEffect(state == .held ? 0.96 : isPointed && state == .lit ? 1.06 : 1)
        .animation(Motion.surface.allowed?.delay(state == .held ? 0 : delay), value: state)
        .animation(Motion.press.allowed, value: isPointed)
        .animation(Motion.press.allowed, value: isMarked)
        .accessibilityLabel(label)
        .accessibilityValue(words)
    }

    /// A low key (the arrows, F1 …) has no room for a picture above its label. A free key shows under the mouse that it can get a shortcut
    @ViewBuilder
    private var face: some View {
        let isOffered = state == .idle && isPointed && !isModifier
        let symbol = isOffered ? "plus" : symbol
        let hasPicture = (state == .lit || isOffered) && size.height >= unit && (app != nil || symbol != nil)
        VStack(spacing: unit * 0.06) {
            if hasPicture {
                Group {
                    if let app, let icon = AppIconCache.bitmap(app, side: Int(unit * 0.84)) {
                        Image(decorative: icon, scale: 1).resizable().frame(width: unit * 0.42, height: unit * 0.42)
                    } else if let symbol {
                        Image(systemName: symbol).font(.key(unit)).foregroundStyle(.text)
                    }
                }
                .frame(height: unit * 0.42)
            }
            Text(label)
                .font(hasPicture ? .keyWithPicture(unit) : .key(unit))
                .foregroundStyle(state == .held ? .onAccent : state == .lit ? .text : .faint)
                .opacity(state == .idle && !isOffered ? Pale.idle : 1)
                .lineLimit(1)
        }
    }
}

/// The keys of a shortcut, each on a cap of its own
struct ChordCaps: View {
    let chord: KeyChord
    /// In a row
    var isSmall = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(chord.modifiers.symbols + [KeyLabels.label(chord.key)], id: \.self) { cap in
                Text(cap)
                    .font(isSmall ? .caption13.weight(.medium) : .subtitle)
                    .foregroundStyle(.text)
                    .frame(minWidth: isSmall ? 14 : 18)
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .frame(height: isSmall ? 26 : 34)
                    .background(.well, in: .rect(cornerRadius: isSmall ? Corner.cap : Corner.highlight, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KeyLabels.symbols(chord))
    }
}

extension ShortcutTable {
    /// The keys that do something with exactly these modifiers, by what is printed on them
    @MainActor
    func keys(_ modifiers: KeyChord.Modifiers, inMode mode: String) -> [Key] {
        (claims[mode] ?? [:]).keys.filter { $0.modifiers == modifiers }.map(\.key)
            .sorted { KeyLabels.label($0).localizedStandardCompare(KeyLabels.label($1)) == .orderedAscending }
    }
}

extension ShortcutTable.Claim {
    var summary: String { actions.summary }
}

extension KeyChord.Modifiers {
    init(_ keys: EventModifiers) {
        self = []
        if keys.contains(.control) { insert(.control) }
        if keys.contains(.option) { insert(.option) }
        if keys.contains(.shift) { insert(.shift) }
        if keys.contains(.command) { insert(.command) }
    }
}
