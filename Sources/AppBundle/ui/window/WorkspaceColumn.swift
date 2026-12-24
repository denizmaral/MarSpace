import Common
import SwiftUI

/// Beside a workspace from close by: what it is, and what belongs to it
struct WorkspaceColumn: View {
    let workspace: WorkspacePicture
    let monitors: [MonitorPicture]
    @Environment(WindowModel.self) private var model
    @Environment(SettingsStore.self) private var store

    /// The rules that send the windows of an app here
    private var rules: [(id: RulesModel.RuleID, app: String)] {
        store.settings.windowRules.ids.compactMap { id in
            guard let rule = store.settings.windowRules[id: id], let app = rule.condition.appBundleId, rule.actions.contains(where: movesHere) else { return nil }
            return (id, app)
        }
    }

    private func movesHere(_ action: Action) -> Bool { [.moveWindowToWorkspace(workspace.name), .moveWindowToWorkspaceAndFollow(workspace.name)].contains(action) }
    private func goesHere(_ action: Action) -> Bool { [.workspace(workspace.name), .toggleWorkspace(workspace.name)].contains(action) }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text(workspace.name).font(.hero).foregroundStyle(.text).lineLimit(1).minimumScaleFactor(0.3).frame(height: 48) // Its capital begins with the screen
                Spacer()
                if workspace.isVisible {
                    Text("On screen").font(.body14).foregroundStyle(.faint)
                } else {
                    MainButton(title: "Go to \(workspace.name)") { model.run(.goToWorkspace(workspace.name)) }
                }
            }
            if let refusal = model.refusal { Text(refusal).font(.caption13).foregroundStyle(.text).fixedSize(horizontal: false, vertical: true) }
            Pane {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Layout").font(.body14).foregroundStyle(.text)
                    Segmented(title: "Layout", options: WorkspaceLayout.allCases.map { ($0, Text($0.title)) }, selection: Binding(
                        get: { workspace.layout }, set: { model.run(.setLayout($0, ofWorkspace: workspace.name)) },
                    ))
                }
                .padding(.vertical, 6)
                .paneRow()
                if monitors.count > 1 { LabeledRow(title: "Monitor") { monitorMenu } }
            }
            Pane {
                keys("Go here", goesHere)
                keys("Move a window here", movesHere)
            }
            Pane(title: "Opens here") {
                ForEach(rules, id: \.id) { rule in OpeningAppRow(bundleId: rule.app) { model.show(rule: rule.id) } }
                AppChoice(allowsAny: false) { app in
                    if let app { Motion.surface.run { model.rules.open(app, on: workspace.name) } }
                } label: { AddRow(title: "Add App") }
            }
        }
    }

    /// Leads to the first of them on the keyboard, or to the keyboard
    private func keys(_ title: String, _ isMeant: (Action) -> Bool) -> some View {
        let chords = store.compiled.shortcuts.chords(inMode: mainModeId, doing: isMeant)
        return Button { if let chord = chords.first { model.show(chord) } else { model.go(to: .shortcuts) } } label: {
            LabeledRow(title: title) {
                if chords.isEmpty { Text("No keys").font(.body14).foregroundStyle(.faint) }
                VStack(alignment: .trailing, spacing: 6) { ForEach(chords, id: \.self) { ChordCaps(chord: $0, isSmall: true) } }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var monitorMenu: some View {
        let name = monitors.getOrNil(atIndex: workspace.monitorIndex)?.name ?? ""
        if workspace.isAssignedToMonitor {
            Text(name).font(.body14).foregroundStyle(.quiet).help("Your settings keep it on this monitor")
        } else {
            Choice(title: "Monitor", value: name) {
                ForEach(monitors, id: \.position) { monitor in
                    Button(monitor.name) { model.run(.moveWorkspace(workspace.name, toMonitor: monitor.position)) }
                }
            }
        }
    }
}

private struct OpeningAppRow: View {
    let bundleId: String
    let showRule: () -> Void

    var body: some View {
        Button(action: showRule) {
            HStack(spacing: 12) {
                AppFace(bundleId: bundleId)
                Text(AppCatalog.name(of: bundleId)).font(.body14).foregroundStyle(.text).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.micro).foregroundStyle(.faint).accessibilityHidden(true)
            }
            .paneRow()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Its rule")
    }
}
