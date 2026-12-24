import Common
import SwiftUI

/// The workspaces that exist also while they are empty
struct PersistentWorkspacesRow: View {
    let title: String
    let note: String?
    @Environment(SettingsStore.self) private var store
    @State private var newName = ""
    /// Why the name can't be one
    @State private var refusal: String? = nil

    var body: some View {
        let names = store.settings.workspaces.persistent
        VStack(alignment: .leading, spacing: 12) {
            RowTitle(title: title, note: note)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(names, id: \.self) { name in WorkspaceChip(name: name) { remove(name) } }
            }
            HStack(spacing: 8) {
                TextField("New workspace", text: $newName, prompt: Text("New workspace, e.g. Mail").foregroundStyle(.faint)).inWell(.body14).onSubmit(add)
                QuietButton(title: "Add", symbol: "plus", action: add).disabled(newName.isEmpty)
            }
            .onChange(of: newName) { refusal = nil }
            if let refusal { ProblemNote(refusal) }
            ForEach(names.flatMap { store.compiled.problems(at: .workspace($0)) }, id: \.message) { ProblemNote(problem: $0) }
        }
        .padding(.vertical, 6)
        .paneRow()
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return }
        switch WorkspaceName.parse(name) {
            case .failure(let message): refusal = message
            case .success where store.settings.workspaces.persistent.contains(name): refusal = "\(name) is there already"
            case .success:
                Motion.surface.run { store.update("Add Workspace") { $0.workspaces.persistent.append(name) } }
                newName = ""
        }
    }

    private func remove(_ name: String) {
        Motion.surface.run { store.removing("Remove Workspace", "Workspace \(name) removed") { $0.workspaces.persistent.removeAll { $0 == name } } }
    }
}

private struct WorkspaceChip: View {
    let name: String
    let remove: () -> Void
    @State private var isPointed = false

    var body: some View {
        Text(name)
            .font(.caption13.weight(.medium)).foregroundStyle(.text).lineLimit(1)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(.well, in: .rect(cornerRadius: Corner.cap, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) { Image(systemName: "xmark.circle.fill").font(.caption13).foregroundStyle(.text, .track).contentShape(.circle) }
                    .buttonStyle(Pressed())
                    .offset(x: 5, y: -5)
                    .opacity(isPointed ? 1 : 0)
                    .accessibilityLabel("Remove \(name)")
            }
            .onPointer { inside in Motion.press.run { isPointed = inside } }
    }
}

/// On which monitor a workspace is always shown: the first one of its list that is connected
struct MonitorAssignmentRows: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        ForEach(store.settings.workspaces.monitorAssignments.ids, id: \.self) { id in
            MonitorAssignmentRow(
                assignment: Binding($store.settings[dynamicMember: \.workspaces.monitorAssignments[id: id]], or: Settings.MonitorAssignment(workspace: "")),
                remove: {
                    Motion.surface.run { store.removing("Remove Monitor", "The workspace isn't tied to a monitor anymore") { $0.workspaces.monitorAssignments[id: id] = nil } }
                },
            )
        }
        Button {
            Motion.surface.run {
                store.update("Add Monitor") {
                    $0.workspaces.monitorAssignments.append(.init(workspace: $0.workspaces.persistent.first ?? "1", monitors: [.main]))
                }
            }
        } label: { AddRow(title: "Keep a workspace on a monitor") }
            .buttonStyle(.plain)
    }
}

private struct MonitorAssignmentRow: View {
    @Binding var assignment: Settings.MonitorAssignment
    let remove: () -> Void
    @Environment(SettingsStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                WorkspaceNameField(name: $assignment.workspace)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(assignment.monitors.indices, id: \.self) { index in
                        MonitorChoice(
                            prefix: index == 0 ? "on" : "or on",
                            monitor: Binding(
                                get: { assignment.monitors.getOrNil(atIndex: index) ?? .main },
                                set: { if assignment.monitors.indices.contains(index) { assignment.monitors[index] = $0 } },
                            ),
                            remove: assignment.monitors.count > 1 ? { if assignment.monitors.indices.contains(index) { assignment.monitors.remove(at: index) } } : nil,
                        )
                    }
                    MonitorMenu(title: "Another monitor") { assignment.monitors.append($0) } label: {
                        Text(assignment.monitors.isEmpty ? "Choose a monitor" : "or, while it isn't connected…").font(.caption13).foregroundStyle(.faint).frame(height: 24)
                    }
                }
                Spacer(minLength: 0)
                RemoveButton(what: "Workspace \(assignment.workspace)", action: remove).frame(height: 32) // As high as the field
            }
            ForEach(store.compiled.problems(at: .workspace(assignment.workspace)), id: \.message) { ProblemNote(problem: $0) }
        }
        .padding(.vertical, 6)
        .paneRow()
    }
}

/// One of the monitors of the list
private struct MonitorChoice: View {
    let prefix: String
    @Binding var monitor: MonitorSelector
    /// nil: it's the only one
    let remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(prefix).font(.body14).foregroundStyle(.quiet)
            MonitorMenu(title: "Monitor") { monitor = $0 } label: { ChoiceLabel(value: monitor.title, ink: .text) }
            if case .nameMatching(let pattern) = monitor {
                Field(title: "Name of the monitor", text: Binding(get: { pattern }, set: { monitor = .nameMatching($0) }), prompt: "e.g. BenQ")
            }
            if let remove { RemoveButton(what: monitor.title, action: remove) }
        }
        .frame(minHeight: 32)
    }
}

private struct MonitorMenu<Label: View>: View {
    let title: String
    let choose: (MonitorSelector) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            let monitors = Desk.shared.picture.monitors
            ForEach([MonitorSelector.main, .secondary], id: \.title) { selector in Button(selector.title) { choose(selector) } }
            Divider()
            ForEach(monitors, id: \.position) { monitor in
                Button(monitor.name) { choose(.nameMatching(MonitorSelector.pattern(ofMonitorNamed: monitor.name))) }
            }
            Button("Another Name…") { choose(.nameMatching("")) }
            Divider()
            ForEach(1 ... max(monitors.count, 3), id: \.self) { number in Button(MonitorSelector.number(number).title) { choose(.number(number)) } }
        } label: { label }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            .accessibilityLabel(title)
    }
}

extension MonitorSelector {
    /// The name may have what means something in a pattern: "LG HDR 4K (1)"
    static func pattern(ofMonitorNamed name: String) -> String { NSRegularExpression.escapedPattern(for: name) }

    fileprivate var title: String {
        switch self {
            case .main: "the main monitor"
            case .secondary: "the other monitor"
            case .number(let number): "monitor \(number) from the left"
            case .nameMatching: "the monitor named"
        }
    }
}
