import Common
import HotKey
import SwiftUI

/// Which keys the user looks at
@MainActor
@Observable
final class KeyboardModel {
    var mode = mainModeId
    /// On the real keyboard, right now
    var held: KeyChord.Modifiers = []
    /// With the mouse. nil: those with the most shortcuts
    var chosen: KeyChord.Modifiers? = nil
    var pointed: Key? = nil

    func modifiers(_ table: ShortcutTable) -> KeyChord.Modifiers {
        held.isEmpty ? chosen ?? table.modifierSets(ofMode: mode).first ?? [] : held
    }
}

/// The shortcuts on the keyboard that they are pressed on. Holding modifier keys lights up the keys that do something with them
struct ShortcutsPlace: View {
    let size: CGSize
    let picture: DeskPicture
    @Bindable var model: KeyboardModel
    @Environment(SettingsStore.self) private var store
    private static let largestKey: CGFloat = 78
    /// Of what stands above and below the keyboard
    private static let words: CGFloat = 230

    var body: some View {
        let compiled = store.compiled
        let keyboard = Keyboard.ofThisMac
        let modifiers = model.modifiers(compiled.shortcuts)
        let unit = min(
            (size.width - 2 * WindowGeometry.margin) / Keyboard.size.width,
            (size.height - WindowGeometry.bar - Self.words) / Keyboard.size.height, Self.largestKey,
        )
        VStack(spacing: 30) {
            headline(compiled, modifiers)
            ZStack(alignment: .topLeading) {
                ForEach(keyboard.places) { place in
                    key(place.key, place.rect.size, unit, compiled, modifiers, delay: Self.delay(place.rect))
                        .offset(x: place.rect.minX * unit, y: place.rect.minY * unit)
                        .zIndex(model.pointed == place.key ? 1 : 0)
                }
            }
            .frame(width: Keyboard.size.width * unit, height: Keyboard.size.height * unit, alignment: .topLeading)
            HStack(spacing: 24) {
                let others = compiled.shortcuts.keys(modifiers, inMode: model.mode).filter { !keyboard.isDrawn($0) }
                if !others.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(others, id: \.self) { key($0, CGSize(width: 1, height: 0.7), unit, compiled, modifiers, delay: 0) }
                    }
                }
                modifierSets(compiled.shortcuts, modifiers)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, WindowGeometry.bar)
        .onModifierKeysChanged(mask: [.control, .option, .shift, .command], initial: false) { _, keys in model.held = .init(keys) }
        .onDisappear { model.held = [] }
    }

    private func key(
        _ key: Key, _ size: CGSize, _ unit: CGFloat,
        _ compiled: SettingsStore.Compiled, _ modifiers: KeyChord.Modifiers, delay: Double,
    ) -> some View {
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
            isPointed: model.pointed == key,
            app: action?.workspace.flatMap { name in picture.workspaces.first { $0.name == name }?.appBundleUrls.first },
            symbol: action?.symbol,
            hasProblem: claims.contains { !compiled.problems(of: $0).isEmpty },
            words: claims.map(\.summary).joined(separator: ". "),
            delay: delay,
        ) {
            if let modifier { model.chosen = modifiers.symmetricDifference(modifier) }
        }
        .onHover { inside in
            if inside { model.pointed = key } else if model.pointed == key { model.pointed = nil }
        }
    }

    /// The light goes out from the modifier keys at the lower left
    private static func delay(_ rect: CGRect) -> Double {
        let (dx, dy) = (rect.midX - 1.5, (rect.midY - Keyboard.size.height) * 1.6)
        return (dx * dx + dy * dy).squareRoot() * 0.013
    }

    /// What the key under the mouse does
    @ViewBuilder
    private func headline(_ compiled: SettingsStore.Compiled, _ modifiers: KeyChord.Modifiers) -> some View {
        let chord = model.pointed.map { KeyChord(modifiers, $0) }
        let claims = chord.map { compiled.shortcuts.claims($0, inMode: model.mode) } ?? []
        VStack(spacing: 8) {
            if let chord, let claim = compiled.shortcuts.winner(chord, inMode: model.mode) ?? claims.last {
                HStack(spacing: 16) {
                    ChordCaps(chord: chord)
                    Text(claim.summary).font(.heading).foregroundStyle(.text).lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(height: 40)
                Text(claims.flatMap { compiled.problems(of: $0) }.map(\.message).joined(separator: ". ")).font(.body14).foregroundStyle(.quiet).lineLimit(1)
            } else {
                Text("Hold ⌃, ⌥, ⇧ or ⌘ to see what the keys do").font(.heading).foregroundStyle(.text).frame(height: 40)
                Text(modifiers.isEmpty ? "Without a modifier key" : "With \(modifiers.symbols.joined(separator: " "))").font(.body14).foregroundStyle(.quiet)
            }
        }
    }

    /// Every set of modifier keys that has shortcuts, to choose one without holding it
    private func modifierSets(_ table: ShortcutTable, _ modifiers: KeyChord.Modifiers) -> some View {
        HStack(spacing: 8) {
            ForEach(table.modifierSets(ofMode: model.mode), id: \.self) { set in
                let isChosen = modifiers == set
                Button { model.chosen = set } label: {
                    Text(set.isEmpty ? "Alone" : set.symbols.joined(separator: " "))
                        .font(.body14.weight(.medium))
                        .foregroundStyle(isChosen ? .onAccent : .text)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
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

private struct KeyView: View {
    enum State { case idle, lit, held }

    let label: String
    let size: CGSize
    let unit: CGFloat
    let state: State
    let isModifier: Bool
    let isPointed: Bool
    let app: URL?
    let symbol: String?
    let hasProblem: Bool
    let words: String
    /// Until the light reaches it
    let delay: Double
    let press: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(Corner.key, size.height * 0.26), style: .continuous)
        Button(action: press) {
            ZStack {
                shape.fill(.pane)
                shape.fill(state == .held ? .accent : .raised).opacity(state == .idle ? 0 : 1)
                shape.strokeBorder(isPointed ? .accent : .lineStrong, lineWidth: isPointed ? 2 : 1).opacity(state == .lit ? 1 : 0)
                face
                if hasProblem { Circle().fill(.waiting).frame(width: unit * 0.13).padding(unit * 0.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing) }
            }
            .padding(3)
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .scaleEffect(state == .held ? 0.96 : isPointed && state == .lit ? 1.06 : 1)
        .animation(Motion.surface.allowed?.delay(state == .held ? 0 : delay), value: state)
        .animation(Motion.press.allowed, value: isPointed)
        .accessibilityLabel(label)
        .accessibilityValue(words)
        .accessibilityHidden(!isModifier && words.isEmpty)
    }

    /// A low key (the arrows, F1 …) has no room for a picture above its label
    @ViewBuilder
    private var face: some View {
        let hasPicture = state == .lit && size.height >= unit && (app != nil || symbol != nil)
        VStack(spacing: unit * 0.06) {
            if hasPicture {
                Group {
                    if let app, let icon = AppIconCache.bitmap(app, side: Int(unit * 0.84)) {
                        Image(decorative: icon, scale: 1).resizable().frame(width: unit * 0.42, height: unit * 0.42)
                    } else if let symbol {
                        Image(systemName: symbol).font(.system(size: unit * 0.24, weight: .medium)).foregroundStyle(.text)
                    }
                }
                .frame(height: unit * 0.42)
            }
            Text(label)
                .font(.system(size: unit * (hasPicture ? 0.19 : 0.24), weight: hasPicture ? .semibold : .medium))
                .foregroundStyle(state == .held ? .onAccent : state == .lit ? .text : .faint)
                .opacity(state == .idle ? 0.55 : 1)
                .lineLimit(1)
        }
    }
}

/// The keys of a shortcut, each on a cap of its own
struct ChordCaps: View {
    let chord: KeyChord

    var body: some View {
        HStack(spacing: 4) {
            ForEach(chord.modifiers.symbols + [KeyLabels.label(chord.key)], id: \.self) { cap in
                Text(cap)
                    .font(.subtitle)
                    .foregroundStyle(.text)
                    .frame(minWidth: 18)
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                    .background(.well, in: .rect(cornerRadius: Corner.highlight, style: .continuous))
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
    var summary: String { actions.isEmpty ? "Does nothing yet" : actions.map(\.summary).joined(separator: ", then ") }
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
