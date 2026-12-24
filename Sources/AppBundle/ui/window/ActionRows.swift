import Common
import SwiftUI

/// Actions that run one after the other, as rows of a ``Pane``
struct ActionRows: View {
    @Binding var actions: IdentifiedList<Action>
    let context: ActionContext

    var body: some View {
        ForEach(actions.ids, id: \.self) { id in
            ActionRow(
                action: Binding($actions[dynamicMember: \.[id: id]], or: .custom("")),
                context: context,
                // A shortcut that does nothing is deleted as a whole
                remove: actions.count > 1 || context == .event ? { Motion.surface.run { actions[id: id] = nil } } : nil,
            )
        }
        // Nothing is added (and runs) until it's chosen
        NewActionRow(title: actions.isEmpty ? "Choose what happens" : "Then", context: context) { action in Motion.surface.run { actions.append(action) } }
    }
}

/// Chooses an action that isn't there yet
struct NewActionRow: View {
    let title: String
    let context: ActionContext
    let add: (Action) -> Void

    var body: some View {
        ActionKindMenu(previous: nil, context: context, choose: add) { AddRow(title: title) }
    }
}

/// What it does, and under it its parameters
private struct ActionRow: View {
    @Binding var action: Action
    let context: ActionContext
    /// nil: it's the only one
    let remove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ActionFace(action: action)
                ActionKindMenu(previous: action, context: context) { if ActionKind($0) != ActionKind(action) { action = $0 } } label: {
                    ChoiceLabel(value: ActionKind(action).title, ink: .text)
                }
                .fixedSize()
                Spacer(minLength: 0)
                if let remove { RemoveButton(what: ActionKind(action).title, action: remove) }
            }
            ActionParameters(action: $action, context: context)
        }
        .padding(.vertical, 6)
        .paneRow()
    }
}

/// The name of a workspace on a small tile, where an app has its icon
struct WorkspaceFace: View {
    let name: String

    var body: some View {
        Text(name).font(.caption13.weight(.semibold)).foregroundStyle(.text).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3)
            .frame(width: ActionFace.size, height: ActionFace.size)
            .background(.line, in: .rect(cornerRadius: 7, style: .continuous)) // Not a well: it also stands on one, in a chosen row
    }
}

/// The name of its workspace, or its symbol
struct ActionFace: View {
    let action: Action?
    static let size: CGFloat = 24

    var body: some View {
        Group {
            if let workspace = action?.workspace {
                WorkspaceFace(name: workspace)
            } else {
                Image(systemName: action?.symbol ?? "questionmark").font(.subtitle).frame(width: Self.size, height: Self.size)
            }
        }
        .foregroundStyle(.text)
        .lineLimit(1)
        .accessibilityHidden(true)
    }
}

/// What a shortcut or a rule can do
struct ActionKindMenu<Label: View>: View {
    /// nil: it's a new one
    let previous: Action?
    let context: ActionContext
    let choose: (Action) -> Void
    @ViewBuilder let label: Label
    @Environment(SettingsStore.self) private var store

    var body: some View {
        Menu {
            ForEach(ActionKind.groups, id: \.self) { group in
                Section { ForEach(group) { kind in Button(kind.title) { choose(action(kind)) } } }
            }
        } label: { label }
            .menuStyle(.button).buttonStyle(.plain)
    }

    private func action(_ kind: ActionKind) -> Action {
        let settings = store.settings
        return kind.defaultAction(
            previous: previous, mode: settings.modes.first?.name ?? mainModeId, workspace: settings.workspaces.persistent.first ?? "1", context: context,
        )
    }
}

private struct ActionParameters: View {
    @Binding var action: Action
    let context: ActionContext
    @Environment(SettingsStore.self) private var store

    var body: some View {
        switch action {
            case .focus(let direction): directions(direction) { .focus($0) }
            case .move(let direction): directions(direction) { .move($0) }
            case .swap(let direction): directions(direction) { .swap($0) }
            case .joinWith(let direction): directions(direction) { .joinWith($0) }
            case .cycleFocus(let step): segments("Which window", [(.next, "Next"), (.previous, "Previous")], step) { .cycleFocus($0) }
            case .resize(let dimension, let amount): resize(dimension, amount)
            case .workspace(let name):
                workspaceField(name) { .workspace($0) }
                goesBack(name, false)
            case .toggleWorkspace(let name):
                workspaceField(name) { .toggleWorkspace($0) }
                goesBack(name, true)
            case .moveWindowToWorkspace(let name):
                workspaceField(name) { .moveWindowToWorkspace($0) }
                goesAlong(name, false)
            case .moveWindowToWorkspaceAndFollow(let name):
                workspaceField(name) { .moveWindowToWorkspaceAndFollow($0) }
                goesAlong(name, true)
            case .moveWorkspaceToMonitor(let step, let wrapsAround):
                segments("Which monitor", [(.next, "Next"), (.prev, "Previous")], step) { .moveWorkspaceToMonitor($0, wrapAround: wrapsAround) }
                toggle("From the last to the first", wrapsAround) { .moveWorkspaceToMonitor(step, wrapAround: $0) }
            case .layout(let options): cycle(options, title: \.rawValue.capitalized) { .layout($0) }
            case .workspaceLayout(let layouts): cycle(layouts, title: \.title) { .workspaceLayout($0) }
            case .fullscreen(let kind): fullscreen(kind, .toggle)
            case .enterFullscreen(let kind): fullscreen(kind, .on)
            case .exitFullscreen(let kind): fullscreen(kind, .off)
            case .pin(let state): segments("Pin", [(.toggle, "Toggle"), (.on, "Pin"), (.off, "Unpin")], state) { .pin($0) }
            case .popOut(let state): segments("Pop out", [(.toggle, "Toggle"), (.on, "Out"), (.off, "Back in")], state) { .popOut($0) }
            case .enterMode(let name):
                let modes = store.settings.modes.map(\.name)
                line("Mode") { Choice(title: "Mode", options: (modes.contains(name) ? modes : modes + [name]).map { ($0, $0.capitalized) }, selection: binding(name) { .enterMode($0) }) }
            case .moveMouse(let target): line("To the center of") { Choice(title: "To the center of", options: Self.mouseTargets, selection: binding(target) { .moveMouse($0) }) }
            case .custom(let line): Field(title: "Command", text: binding(line) { .custom($0) }, prompt: "exec-and-forget open -a Terminal", font: .body14.monospaced())
            case .focusBackAndForth, .workspaceBackAndForth, .tileFloatingWindows, .flattenWorkspaceTree, .balanceSizes, .closeWindow, .closeAllWindowsButCurrent,
                 .search, .reloadSettings:
                EmptyView()
        }
    }

    // MARK: The parts

    private func binding<Value>(_ value: Value, _ make: @escaping (Value) -> Action) -> Binding<Value> {
        Binding(get: { value }, set: { action = make($0) })
    }

    private func line(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.body14).foregroundStyle(.quiet)
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: 28)
    }

    private func toggle(_ title: String, _ isOn: Bool, _ make: @escaping (Bool) -> Action) -> some View {
        line(title) { Switch(title: title, isOn: binding(isOn, make)) }
    }

    private func segments<Value: Hashable>(_ title: String, _ options: [(Value, String)], _ value: Value, _ make: @escaping (Value) -> Action) -> some View {
        Segmented(title: title, options: options.map { ($0.0, Text($0.1)) }, selection: binding(value, make))
    }

    private func directions(_ direction: CardinalDirection, _ make: @escaping (CardinalDirection) -> Action) -> some View {
        Segmented(
            title: "Direction",
            options: CardinalDirection.allCases.map { ($0, Text(Image(systemName: "arrow.\($0.rawValue)")).accessibilityLabel($0.rawValue.capitalized)) },
            selection: binding(direction, make),
        )
    }

    /// Each time, the next one of the chosen
    private func cycle<Option: CaseIterable & Hashable>(_ options: [Option], title: @escaping (Option) -> String, _ make: @escaping ([Option]) -> Action) -> some View
        where Option.AllCases: RandomAccessCollection
    {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: 3), spacing: 6) {
            ForEach(Option.allCases, id: \.self) { option in
                Chip(title: title(option), isOn: Binding(
                    get: { options.contains(option) },
                    set: { action = make($0 ? options + [option] : options.filter { $0 != option }) },
                ))
            }
        }
    }

    // MARK: Workspaces

    private func workspaceField(_ name: String, _ make: @escaping (String) -> Action) -> some View {
        line("Workspace") { WorkspaceNameField(name: binding(name, make)) }
    }

    /// The same shortcut goes back when the workspace is there already. Nothing else can
    @ViewBuilder
    private func goesBack(_ workspace: String, _ isOn: Bool) -> some View {
        if context == .shortcut || isOn { toggle("Again goes back", isOn) { $0 ? .toggleWorkspace(workspace) : .workspace(workspace) } }
    }

    /// Only a shortcut asks: a rule moves a window that has just appeared, without the user
    @ViewBuilder
    private func goesAlong(_ workspace: String, _ isOn: Bool) -> some View {
        if context == .shortcut || isOn { toggle("Go there too", isOn) { $0 ? .moveWindowToWorkspaceAndFollow(workspace) : .moveWindowToWorkspace(workspace) } }
    }

    // MARK: Windows

    @ViewBuilder
    private func resize(_ dimension: ResizeCmdArgs.Dimension, _ amount: Action.ResizeAmount) -> some View {
        segments("Bigger or smaller", [(.grow, "Grow"), (.shrink, "Shrink"), (.set, "Set to")], amount.change) { .resize(dimension, .init($0, amount.points)) }
        line("Points") {
            TextField("Points", value: binding(Int(amount.points)) { .resize(dimension, .init(amount.change, UInt(max(0, $0)))) }, format: .number)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                .inWell(.body14)
        }
        line("Side") {
            Choice(
                title: "Side", options: [(.smart, "Along its neighbors"), (.smartOpposite, "Across them"), (.width, "Width"), (.height, "Height")],
                selection: binding(dimension) { .resize($0, amount) },
            )
        }
    }

    @ViewBuilder
    private func fullscreen(_ kind: Action.FullscreenKind, _ change: Action.PinState) -> some View {
        segments("Fullscreen", [(.toggle, "Toggle"), (.on, "Enter"), (.off, "Leave")], change) { .init(kind, $0) }
        segments("Kind of fullscreen", [(.marSpace, "On its workspace"), (.macOSNative, "Of macOS")], kind) { .init($0, change) }
    }

    private static let mouseTargets: [(value: MouseTarget, label: String)] = [
        (.windowLazyCenter, "The window, if outside"), (.windowForceCenter, "The window"),
        (.monitorLazyCenter, "The monitor, if outside"), (.monitorForceCenter, "The monitor"),
    ]
}

/// A workspace that is there, or the name of a new one
struct WorkspaceNameField: View {
    @Binding var name: String
    @Environment(SettingsStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            TextField("Workspace", text: Binding(get: { name }, set: { name = $0.trimmingCharacters(in: .whitespaces) })).frame(width: 96)
            Choice(title: "Workspaces", value: "") { ForEach(store.settings.workspaces.persistent, id: \.self) { workspace in Button(workspace) { name = workspace } } }
        }
        .inWell(.body14)
    }
}

extension Action {
    fileprivate init(_ fullscreen: FullscreenKind, _ change: PinState) {
        self = switch change {
            case .toggle: .fullscreen(fullscreen)
            case .on: .enterFullscreen(fullscreen)
            case .off: .exitFullscreen(fullscreen)
        }
    }
}

extension Action.ResizeAmount {
    fileprivate enum Change { case grow, shrink, set }

    fileprivate init(_ change: Change, _ points: UInt) {
        self = switch change {
            case .grow: .add(points)
            case .shrink: .subtract(points)
            case .set: .set(points)
        }
    }

    fileprivate var change: Change {
        switch self {
            case .add: .grow
            case .subtract: .shrink
            case .set: .set
        }
    }

    fileprivate var points: UInt {
        switch self {
            case .add(let points), .subtract(let points), .set(let points): points
        }
    }
}

extension Binding where Value: Sendable {
    /// Something that may be gone from one moment to the next: a view of what was just removed (a text field that ends its editing) reads
    /// its last value, and writes nothing
    init(_ source: Binding<Value?>, or fallback: @autoclosure () -> Value) {
        let last = source.wrappedValue ?? fallback()
        self.init(get: { source.wrappedValue ?? last }, set: { if source.wrappedValue != nil { source.wrappedValue = $0 } })
    }
}
