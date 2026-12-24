import Common
import SwiftUI

/// Beside the rules: for which windows this one is, and what happens to them
struct RuleColumn: View {
    let id: RulesModel.RuleID
    /// It may be removed while it's shown
    let last: Settings.WindowRule
    let model: RulesModel
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let rule = Binding($store.settings[dynamicMember: \.windowRules[id: id]], or: last)
        VStack(alignment: .leading, spacing: 24) {
            Pane(title: "When a window opens") {
                AppChoice(allowsAny: rule.wrappedValue.condition.appBundleId != nil, choose: { rule.wrappedValue.condition.appBundleId = $0 }) {
                    HStack(spacing: 12) {
                        AppFace(bundleId: rule.wrappedValue.condition.appBundleId)
                        ChoiceLabel(value: rule.wrappedValue.condition.app, ink: .text)
                    }
                    .paneRow()
                    .contentShape(.rect)
                }
                ForEach(Settings.WindowCondition.Part.allCases.filter(rule.wrappedValue.condition.has)) { part in
                    ConditionRow(part: part, condition: rule.condition)
                }
                addCondition(rule.condition)
            }
            Pane(title: "Then") {
                ActionRows(actions: rule.actions, context: .event)
                LabeledRow(title: "Check the next rules too") { Switch(title: "Check the next rules too", isOn: rule.checkFurtherRules) }
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(store.compiled.problems(at: .windowRule(id)), id: \.message) { ProblemNote(problem: $0) }
                if model.isChanged, rule.wrappedValue.isComplete { Text("Once you leave it, it runs on the open windows too").note().padding(.horizontal, 16) }
                QuietButton(title: "Delete", symbol: "trash") { Motion.surface.run { model.remove(id) } }.padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func addCondition(_ condition: Binding<Settings.WindowCondition>) -> some View {
        let missing = Settings.WindowCondition.Part.allCases.filter { !condition.wrappedValue.has($0) }
        if !missing.isEmpty {
            Menu {
                ForEach(missing) { part in
                    Button(part.title) { Motion.surface.run { condition.wrappedValue.add(part, workspace: store.settings.workspaces.persistent.first ?? "1") } }
                }
            } label: { AddRow(title: "Only if") }
                .menuStyle(.button).buttonStyle(.plain)
        }
    }
}

private struct ConditionRow: View {
    let part: Settings.WindowCondition.Part
    @Binding var condition: Settings.WindowCondition

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(part.title).font(.body14).foregroundStyle(.text)
                Spacer(minLength: 0)
                RemoveButton(what: part.title) { Motion.surface.run { condition.remove(part) } }
            }
            switch part {
                case .windowTitle: text($condition.windowTitlePattern)
                case .appName: text($condition.appNamePattern)
                case .workspace: WorkspaceNameField(name: Binding($condition.workspace, or: ""))
                case .startup: Segmented(title: part.title, options: [(true, Text("Only then")), (false, Text("Not then"))], selection: Binding($condition.duringStartup, or: true))
            }
        }
        .padding(.vertical, 6)
        .paneRow()
    }

    private func text(_ pattern: Binding<String?>) -> some View {
        Field(title: part.title, text: Binding(pattern, or: ""), prompt: "Text or regular expression")
    }
}

/// Beside the rules: what happens when something changes
struct EventColumn: View {
    let event: AutomationEvent
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 8) {
            Pane(title: event.title) { ActionRows(actions: $store.settings.automation[dynamicMember: event.actions], context: .event) }
            ForEach(store.compiled.problems(at: .automation(event)), id: \.message) { ProblemNote(problem: $0) }
        }
    }
}

extension Settings.WindowCondition {
    /// What a rule can ask for besides the app
    enum Part: CaseIterable, Identifiable {
        case windowTitle, appName, workspace, startup

        var id: Self { self }

        var title: String {
            switch self {
                case .windowTitle: "Its title contains"
                case .appName: "The name of the app contains"
                case .workspace: "It opens on workspace"
                case .startup: "While MarSpace starts"
            }
        }
    }

    func has(_ part: Part) -> Bool {
        switch part {
            case .windowTitle: windowTitlePattern != nil
            case .appName: appNamePattern != nil
            case .workspace: workspace != nil
            case .startup: duringStartup != nil
        }
    }

    /// - Parameter workspace: a name to begin with
    mutating func add(_ part: Part, workspace name: String) {
        switch part {
            case .windowTitle: windowTitlePattern = ""
            case .appName: appNamePattern = ""
            case .workspace: workspace = name
            case .startup: duringStartup = true
        }
    }

    mutating func remove(_ part: Part) {
        switch part {
            case .windowTitle: windowTitlePattern = nil
            case .appName: appNamePattern = nil
            case .workspace: workspace = nil
            case .startup: duringStartup = nil
        }
    }
}
