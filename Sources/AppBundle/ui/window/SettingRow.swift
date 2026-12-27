import SwiftUI

/// The sections of a place, each with the rows of its settings
struct SettingSections: View {
    let place: WindowPlace
    @Environment(SettingsStore.self) private var store

    init(of place: WindowPlace) { self.place = place }

    var body: some View {
        ForEach(SettingSection.allCases.filter { $0.place == place }, id: \.self) { section in
            let rows = ForEach(section.items.filter { $0.isShown(in: store.settings) }, id: \.self) { SettingRow(item: $0) }
            if section.hasGround {
                Pane(title: section.title) { rows }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    PaneTitle(title: section.title)
                    rows
                }
            }
        }
    }
}

extension View {
    /// What scrolls and has the ``SettingSections`` of the place in it goes to the setting that the user came for
    func scrollsToTheSetting(of place: WindowPlace) -> some View { modifier(ScrollToSetting(place: place)) }
}

private struct ScrollToSetting: ViewModifier {
    let place: WindowPlace
    @Environment(WindowModel.self) private var model

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.onChange(of: model.sought, initial: true) {
                // The page that goes is still there while the next one comes in: what it doesn't have, it leaves to that one
                guard let item = model.sought, item.section.place == place else { return }
                reader.scrollTo(item, anchor: .center)
                model.hasFoundTheSetting()
            }
        }
    }
}

extension SettingSection {
    /// Pictures stand on the page
    fileprivate var hasGround: Bool { !items.contains { if case .placement = $0.control { true } else { false } } }
}

/// A setting with its control, made from the ``SettingItem`` alone
struct SettingRow: View {
    let item: SettingItem
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        switch item.control {
            case .toggle(let isOn):
                LabeledRow(title: item.title, note: item.note) { Switch(title: item.title, isOn: $store.settings[dynamicMember: isOn]) }
            case .number(let value, let limits):
                VStack(alignment: .leading, spacing: 4) {
                    NumberSlider(title: item.title, value: $store.settings[dynamicMember: value], limits: limits)
                    if let note = item.note { Text(note).note() }
                }
                .padding(.vertical, 6)
                .paneRow()
            case .sides(let sides, let limits): SidesRow(title: item.title, sides: sides, limits: limits)
            case .choice(let choice): ChoiceRow(item: item, choice: choice)
            case .updates(let choice):
                VStack(spacing: 0) {
                    ChoiceRow(item: item, choice: choice)
                    UpdateRow().paneRow()
                }
            case .agents(let choice):
                VStack(spacing: 0) {
                    ChoiceRow(item: item, choice: choice)
                    if store.settings.general.agentAccess != .off { AgentRow().paneRow() }
                }
            case .placement(let placement): PlacementChoices(placement: $store.settings[dynamicMember: placement])
            case .color(let color): BorderColorRow(title: item.title, color: $store.settings[dynamicMember: color])
            case .persistentWorkspaces: PersistentWorkspacesRow(title: item.title, note: item.note)
            case .monitorAssignments: MonitorAssignmentRows()
            case .itsPlace: EmptyView()
        }
    }
}

private struct ChoiceRow: View {
    let item: SettingItem
    let choice: SettingChoice
    @Environment(SettingsStore.self) private var store

    var body: some View {
        LabeledRow(title: item.title, note: item.note) {
            Choice(title: item.title, options: choice.titles.enumerated().map { ($0.offset, $0.element) }, selection: Binding(
                get: { choice.chosen(store.settings) ?? -1 }, set: { index in store.update { choice.choose(index, &$0) } },
            ))
        }
    }
}

private struct AgentRow: View {
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 12) {
            RowTitle(title: "Connect Claude Code", note: "Run the command once in a terminal")
            Spacer(minLength: 0)
            QuietButton(title: isCopied ? "Copied" : "Copy the Command", symbol: isCopied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                isCopied = NSPasteboard.general.setString(AgentSetup.claudeCodeCommand(app: Bundle.main.bundleURL), forType: .string)
            }
        }
    }
}

/// One slider while all sides are equal, one for each when they aren't, or when the user opens them
private struct SidesRow: View {
    let title: String
    let sides: [(title: String, value: WritableKeyPath<Settings, Int>)]
    let limits: SettingLimits
    @Environment(SettingsStore.self) private var store
    @State private var isOpen = false

    var body: some View {
        @Bindable var store = store
        let values = sides.map { store.settings[keyPath: $0.value] }
        let areEqual = Set(values).count <= 1
        VStack(alignment: .leading, spacing: 12) {
            if areEqual, !isOpen {
                NumberSlider(title: title, value: Binding(get: { values.first ?? 0 }, set: set), limits: limits) { opener }
            } else {
                HStack {
                    Text(title).font(.body14).foregroundStyle(.text)
                    Spacer()
                    if areEqual { opener }
                }
                ForEach(sides, id: \.title) { NumberSlider(title: $0.title, value: $store.settings[dynamicMember: $0.value], limits: limits) }
                if !areEqual { QuietButton(title: "Make them equal", symbol: "equal") { Motion.surface.run { set(values.max() ?? 0) } } }
            }
        }
        .padding(.vertical, 6)
        .paneRow()
    }

    private var opener: some View {
        Button { Motion.surface.run { isOpen.toggle() } } label: {
            Image(systemName: "chevron.down").font(.micro).foregroundStyle(.faint).rotationEffect(.degrees(isOpen ? 180 : 0)).frame(width: 18, height: 18).contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .help(isOpen ? "One for all" : "One for each side")
        .accessibilityLabel(isOpen ? "\(title): one for all" : "\(title): one for each side")
    }

    private func set(_ value: Int) {
        store.update { settings in for side in sides { settings[keyPath: side.value] = value } }
    }
}
