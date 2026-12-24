import AppKit
import Common
import HotKey
import SwiftUI

// MARK: - Actions

/// Edits a list of actions that run one after the other
struct ActionListEditor: View {
    @Binding var actions: IdentifiedList<Action>
    let modes: [String]
    let workspaces: [String]
    var context: ActionContext = .shortcut

    var body: some View {
        ForEach(actions.ids, id: \.self) { id in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if actions.count > 1, let index = actions.index(of: id) {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                }
                ActionEditor(action: $actions.element(id, or: .custom("")), modes: modes, workspaces: workspaces, context: context)
                Button {
                    actions[id: id] = nil
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove the action")
            }
        }
        // Nothing is added (and runs) until an action is chosen
        ActionKindMenu(title: actions.isEmpty ? "Add an action" : "Add another action", systemImage: "plus.circle") { kind in
            actions.append(kind.defaultAction(
                previous: .focus(.left), mode: modes.first ?? mainModeId, workspace: workspaces.first ?? "1", context: context,
            ))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// One action: what it does, and its parameters right next to it
struct ActionEditor: View {
    @Binding var action: Action
    let modes: [String]
    let workspaces: [String]
    var context: ActionContext = .shortcut

    var body: some View {
        // A fixed layout per kind: switching layouts while a field is edited would recreate the field (and lose the focus)
        if ActionKind(action).hasWideParameters(in: context) {
            VStack(alignment: .leading, spacing: 6) {
                kindMenu
                HStack(spacing: 8) {
                    parameters
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(spacing: 8) {
                kindMenu
                parameters
                Spacer(minLength: 0)
            }
        }
    }

    private var kindMenu: some View {
        ActionKindMenu(title: ActionKind(action).title) { kind in
            action = kind.defaultAction(previous: action, mode: modes.first ?? mainModeId, workspace: workspaces.first ?? "1", context: context)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var parameters: some View {
        switch action {
            case .focus(let direction): DirectionPicker(direction: direction) { action = .focus($0) }
            case .cycleFocus(let step):
                Picker("", selection: Binding(get: { step }, set: { action = .cycleFocus($0) })) {
                    Text("Next").tag(Action.Cycle.next)
                    Text("Previous").tag(Action.Cycle.previous)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            case .move(let direction): DirectionPicker(direction: direction) { action = .move($0) }
            case .swap(let direction): DirectionPicker(direction: direction) { action = .swap($0) }
            case .joinWith(let direction): DirectionPicker(direction: direction) { action = .joinWith($0) }
            case .resize(let dimension, let amount): ResizeEditor(dimension: dimension, amount: amount) { action = .resize($0, $1) }
            case .workspace(let name):
                WorkspaceField(name: name, workspaces: workspaces) { action = .workspace($0) }
                togglesBackToggle(name, isOn: false)
            case .toggleWorkspace(let name):
                WorkspaceField(name: name, workspaces: workspaces) { action = .toggleWorkspace($0) }
                togglesBackToggle(name, isOn: true)
            case .moveWindowToWorkspace(let name):
                WorkspaceField(name: name, workspaces: workspaces) { action = .moveWindowToWorkspace($0) }
                followToggle(name, isOn: false)
            case .moveWindowToWorkspaceAndFollow(let name):
                WorkspaceField(name: name, workspaces: workspaces) { action = .moveWindowToWorkspaceAndFollow($0) }
                followToggle(name, isOn: true)
            case .moveWorkspaceToMonitor(let step, let wrapAround):
                Picker("", selection: Binding(get: { step }, set: { action = .moveWorkspaceToMonitor($0, wrapAround: wrapAround) })) {
                    Text("Next").tag(Action.MonitorStep.next)
                    Text("Previous").tag(Action.MonitorStep.prev)
                }
                .labelsHidden().fixedSize()
                Toggle("Wrap around", isOn: Binding(get: { wrapAround }, set: { action = .moveWorkspaceToMonitor(step, wrapAround: $0) }))
            case .layout(let options): OptionsEditor(options: options) { action = .layout($0) }
            case .workspaceLayout(let layouts): OptionsEditor(options: layouts) { action = .workspaceLayout($0) }
            case .fullscreen(let kind), .enterFullscreen(let kind), .exitFullscreen(let kind):
                FullscreenEditor(action: $action, kind: kind)
            case .pin(let state):
                Picker("", selection: Binding(get: { state }, set: { action = .pin($0) })) {
                    Text("Pin or unpin").tag(Action.PinState.toggle)
                    Text("Pin").tag(Action.PinState.on)
                    Text("Unpin").tag(Action.PinState.off)
                }
                .labelsHidden().fixedSize()
                .help("A pinned floating window stays on the screen when you go to another workspace")
            case .popOut(let state):
                Picker("", selection: Binding(get: { state }, set: { action = .popOut($0) })) {
                    Text("Pop out or back in").tag(Action.PinState.toggle)
                    Text("Pop out").tag(Action.PinState.on)
                    Text("Back in").tag(Action.PinState.off)
                }
                .labelsHidden().fixedSize()
                .help("A popped out window floats in the middle of the screen and stays there on every workspace. Back in, it goes back to its tile")
            case .enterMode(let name):
                Picker("", selection: Binding(get: { name }, set: { action = .enterMode($0) })) {
                    ForEach(Set(modes + [name]).sorted(), id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().fixedSize()
            case .moveMouse(let target):
                Picker("", selection: Binding(get: { target }, set: { action = .moveMouse($0) })) {
                    Text("To the center of the window").tag(MouseTarget.windowLazyCenter)
                    Text("To the center of the window, always").tag(MouseTarget.windowForceCenter)
                    Text("To the center of the monitor").tag(MouseTarget.monitorLazyCenter)
                    Text("To the center of the monitor, always").tag(MouseTarget.monitorForceCenter)
                }
                .labelsHidden().fixedSize()
            case .custom(let line): CustomCommandField(line: line) { action = .custom($0) }
            case .focusBackAndForth, .workspaceBackAndForth, .tileFloatingWindows, .flattenWorkspaceTree, .balanceSizes, .closeWindow, .closeAllWindowsButCurrent,
                 .search, .reloadSettings:
                EmptyView()
        }
    }

    /// Going to a workspace: the same shortcut goes back to the previous workspace when it's already there
    @ViewBuilder
    private func togglesBackToggle(_ workspace: String, isOn: Bool) -> some View {
        if context == .shortcut || isOn {
            Toggle("Again goes back", isOn: Binding(get: { isOn }, set: { action = $0 ? .toggleWorkspace(workspace) : .workspace(workspace) }))
                .help("When the workspace is already shown, the shortcut goes back to the previous one: it toggles, like a scratchpad")
        }
    }

    /// Moving a window to a workspace: stay here, or go there with it. Only a shortcut can: a window rule moves a window
    /// that has just appeared, without the user
    @ViewBuilder
    private func followToggle(_ workspace: String, isOn: Bool) -> some View {
        if context == .shortcut || isOn {
            Toggle("Go there too", isOn: Binding(
                get: { isOn },
                set: { action = $0 ? .moveWindowToWorkspaceAndFollow(workspace) : .moveWindowToWorkspace(workspace) },
            ))
            .help("Shows the workspace with the window. Otherwise the window goes and you stay")
        }
    }
}

/// The kinds of actions, in groups
private struct ActionKindMenu: View {
    let title: String
    var systemImage: String? = nil
    let choose: @MainActor (ActionKind) -> Void

    var body: some View {
        Menu {
            ForEach(ActionKind.groups.indices, id: \.self) { group in
                if group > 0 { Divider() }
                ForEach(ActionKind.groups[group]) { kind in
                    Button(kind.title) { choose(kind) }
                }
            }
        } label: {
            if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
        }
    }
}

private struct DirectionPicker: View {
    let direction: CardinalDirection
    let set: @MainActor (CardinalDirection) -> Void

    var body: some View {
        Picker("", selection: Binding(get: { direction }, set: set)) {
            Image(systemName: "arrow.left").tag(CardinalDirection.left).help("Left")
            Image(systemName: "arrow.down").tag(CardinalDirection.down).help("Down")
            Image(systemName: "arrow.up").tag(CardinalDirection.up).help("Up")
            Image(systemName: "arrow.right").tag(CardinalDirection.right).help("Right")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private struct ResizeEditor: View {
    let dimension: ResizeCmdArgs.Dimension
    let amount: Action.ResizeAmount
    let set: @MainActor (ResizeCmdArgs.Dimension, Action.ResizeAmount) -> Void

    private enum Sign: Hashable { case add, subtract, set }

    var body: some View {
        Picker("", selection: Binding(get: { dimension }, set: { set($0, amount) })) {
            Text("Smart").tag(ResizeCmdArgs.Dimension.smart)
            Text("Smart, other side").tag(ResizeCmdArgs.Dimension.smartOpposite)
            Text("Width").tag(ResizeCmdArgs.Dimension.width)
            Text("Height").tag(ResizeCmdArgs.Dimension.height)
        }
        .labelsHidden().fixedSize()
        let (sign, value): (Sign, UInt) = switch amount {
            case .add(let value): (.add, value)
            case .subtract(let value): (.subtract, value)
            case .set(let value): (.set, value)
        }
        Picker("", selection: Binding(get: { sign }, set: { set(dimension, Self.amount($0, value)) })) {
            Text("Grow").tag(Sign.add)
            Text("Shrink").tag(Sign.subtract)
            Text("Set").tag(Sign.set)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        TextField("", value: Binding(get: { Int(value) }, set: { set(dimension, Self.amount(sign, UInt(max(0, $0)))) }), format: .number)
            .frame(width: 56)
            .multilineTextAlignment(.trailing)
        Text("pt").foregroundStyle(.secondary)
    }

    private static func amount(_ sign: Sign, _ value: UInt) -> Action.ResizeAmount {
        switch sign {
            case .add: .add(value)
            case .subtract: .subtract(value)
            case .set: .set(value)
        }
    }
}

/// The layouts that the action cycles through, in this order
private struct OptionsEditor<Option: CaseIterable & Hashable & RawRepresentable<String>>: View where Option.AllCases: RandomAccessCollection {
    let options: [Option]
    let set: @MainActor ([Option]) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Option.allCases, id: \.self) { option in
                Toggle(option.rawValue.capitalized, isOn: Binding(
                    get: { options.contains(option) },
                    set: { isOn in set(isOn ? options + [option] : options.filter { $0 != option }) },
                ))
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
        .help("Each time, the next of the selected layouts")
    }
}

/// A workspace name: one of the known workspaces, or a new one
struct WorkspaceField: View {
    let name: String
    let workspaces: [String]
    let set: @MainActor (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: Binding(get: { name }, set: { set($0.trimmingCharacters(in: .whitespaces)) }), prompt: Text("Workspace"))
                .labelsHidden()
                .frame(width: 80)
            Menu {
                ForEach(workspaces, id: \.self) { workspace in Button(workspace) { set(workspace) } }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(workspaces.isEmpty)
        }
    }
}

/// Any command line, checked as it's typed
private struct CustomCommandField: View {
    let line: String
    let set: @MainActor (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField("", text: Binding(get: { line }, set: set), prompt: Text("e.g. exec-and-forget open -a Terminal"))
                .labelsHidden()
                .font(.body.monospaced())
            if let problem = Self.problem(line) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @MainActor
    private static func problem(_ line: String) -> String? {
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return "Type a command" }
        return switch parseCommand(line, allowExecAndForget: true, allowEval: false) {
            case .cmd: nil
            case .help: "This shows the help of the command"
            case .failure(let failure): failure.msg.components(separatedBy: "\n").first
        }
    }
}

// MARK: - Keys

/// Shows a key chord and records a new one: click, then type the shortcut. Esc cancels
struct KeyChordRecorder: View {
    @Binding var chord: KeyChord?
    @Binding var isRecording: Bool
    @State private var monitor: Any? = nil

    var body: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            Group {
                if monitor != nil {
                    Label("Press the keys…", systemImage: "record.circle").foregroundStyle(.tint)
                } else {
                    Label("Record new keys", systemImage: "keyboard")
                }
            }
            .frame(minWidth: 140)
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(monitor != nil ? Color.accentColor : .clear))
        }
        .buttonStyle(.plain)
        .help("Click, then type the shortcut. Esc cancels")
        .onDisappear(perform: stop)
    }

    private func start() {
        stop()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch RecordedKeys(keyCode: event.keyCode, event.modifierFlags) {
                case .chord(let recorded):
                    chord = recorded
                    stop()
                case .cancel: stop()
                case .unknown: break
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
    }
}


// MARK: - Apps

/// An app: picked from the running apps (with its icon and name), or its bundle id typed
struct AppPicker: View {
    @Binding var bundleId: String?
    @State private var isTyping = false

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(AppCatalog.runningApps, id: \.bundleId) { app in
                    Button {
                        bundleId = app.bundleId
                        isTyping = false
                    } label: {
                        Label { Text(app.name) } icon: { Image(nsImage: app.icon) }
                    }
                }
                Divider()
                Button("Type a bundle id…") { isTyping = true }
                if bundleId != nil {
                    Button("Any app") { bundleId = nil }
                }
            } label: {
                if let bundleId {
                    Label { Text(AppCatalog.name(of: bundleId)) } icon: { Image(nsImage: AppCatalog.icon(of: bundleId)) }
                } else {
                    Text("Any app")
                }
            }
            .fixedSize()
            if isTyping {
                TextField("", text: Binding(get: { bundleId ?? "" }, set: { bundleId = $0.isEmpty ? nil : $0 }), prompt: Text("com.example.App"))
                    .labelsHidden()
                    .frame(minWidth: 180)
            } else if let bundleId {
                Text(bundleId).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }
}

/// MarSpace or macOS fullscreen, and whether the action toggles it, enters it or exits it
private struct FullscreenEditor: View {
    @Binding var action: Action
    let kind: Action.FullscreenKind

    private enum Change: Hashable { case toggle, enter, exit }

    private var change: Change {
        switch action {
            case .enterFullscreen: .enter
            case .exitFullscreen: .exit
            default: .toggle
        }
    }

    private func make(_ kind: Action.FullscreenKind, _ change: Change) -> Action {
        switch change {
            case .toggle: .fullscreen(kind)
            case .enter: .enterFullscreen(kind)
            case .exit: .exitFullscreen(kind)
        }
    }

    var body: some View {
        Picker("", selection: Binding(get: { change }, set: { action = make(kind, $0) })) {
            Text("Toggle").tag(Change.toggle)
            Text("Enter").tag(Change.enter)
            Text("Exit").tag(Change.exit)
        }
        .labelsHidden().fixedSize()
        .help("Enter: nothing happens if the window is already fullscreen")
        Picker("", selection: Binding(get: { kind }, set: { action = make($0, change) })) {
            Text("MarSpace").tag(Action.FullscreenKind.marSpace)
            Text("macOS").tag(Action.FullscreenKind.macOSNative)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("MarSpace: the window fills its workspace. macOS: the window gets its own Space, like the green button")
    }
}

extension Binding {
    /// The element with the id, as long as it's in the list. A view of an element that was just removed (its popover
    /// closing, its text field ending the editing) reads its last value and writes nothing. SwiftUI may build the view only
    /// after the element was removed (the content of a closing popover): then it reads the fallback
    func element<Element: Sendable>(_ id: IdentifiedList<Element>.ID, or fallback: @autoclosure () -> Element) -> Binding<Element>
        where Value == IdentifiedList<Element>
    {
        let last = wrappedValue[id: id] ?? fallback()
        return Binding<Element>(
            get: { wrappedValue[id: id] ?? last },
            set: { wrappedValue[id: id] = $0 },
        )
    }
}
