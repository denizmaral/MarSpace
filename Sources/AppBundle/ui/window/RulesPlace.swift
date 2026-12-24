import Common
import SwiftUI

/// What happens by itself: when a window opens, and when something changes. A click opens a rule beside the list
struct RulesPlace: View {
    let size: CGSize
    let model: RulesModel
    @Environment(SettingsStore.self) private var store
    private static let widest: CGFloat = 720
    private static let icon: CGFloat = 28

    var body: some View {
        let room = size.width - 2 * WindowGeometry.margin - (model.open == nil ? 0 : WindowGeometry.margin + WindowGeometry.column)
        HStack(alignment: .top, spacing: WindowGeometry.margin) {
            VStack(alignment: .leading, spacing: 36) {
                Pane(title: "When a window opens", note: "The first rule that matches it runs. Drag a rule to change the order") {
                    ReorderableRows(ids: store.settings.windowRules.ids, move: model.move) { id in
                        if let rule = store.settings.windowRules[id: id] { row(rule, id) }
                    }
                    AppChoice(allowsAny: true, choose: model.addRule(for:)) { AddRow(title: "Add Rule", icon: Self.icon) }
                }
                Pane(title: "When something changes") {
                    ForEach(AutomationEvent.allCases) { event in row(event) }
                }
            }
            .scrolls(under: WindowGeometry.bar, width: min(room, Self.widest))
            if let open = model.open {
                Group {
                    switch open {
                        case .rule(let id): if let rule = store.settings.windowRules[id: id] { RuleColumn(id: id, last: rule, model: model) }
                        case .event(let event): EventColumn(event: event)
                    }
                }
                .id(open)
                .scrolls(under: WindowGeometry.bar, width: WindowGeometry.column)
                .transition(WindowView.beside)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func row(_ rule: Settings.WindowRule, _ id: RulesModel.RuleID) -> some View {
        OpeningRow(isOpen: model.open == .rule(id), open: { toggle(.rule(id)) }) {
            AppFace(bundleId: rule.condition.appBundleId, size: Self.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.condition.app).font(.body14).foregroundStyle(.text)
                if let conditions = rule.condition.summary { Text(conditions).font(.caption13).foregroundStyle(.quiet) }
            }
            .layoutPriority(1)
            does(rule.actions, hasProblem: !store.compiled.problems(at: .windowRule(id)).isEmpty)
        }
        .contextMenu {
            let index = store.settings.windowRules.index(of: id) ?? 0
            Button("Move Up") { Motion.surface.run { model.move(id, to: index - 1) } }.disabled(index == 0)
            Button("Move Down") { Motion.surface.run { model.move(id, to: index + 1) } }.disabled(id == store.settings.windowRules.lastId)
            Divider()
            Button("Delete") { Motion.surface.run { model.remove(id) } }
        }
    }

    private func row(_ event: AutomationEvent) -> some View {
        let actions = store.settings.automation[keyPath: event.actions]
        return OpeningRow(isOpen: model.open == .event(event), open: { toggle(.event(event)) }) {
            Image(systemName: event.symbol).font(.subtitle).foregroundStyle(.quiet).frame(width: Self.icon).accessibilityHidden(true)
            Text(event.title).font(.body14).foregroundStyle(.text).layoutPriority(1)
            if actions.isEmpty {
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.caption13.weight(.semibold)).foregroundStyle(.faint).accessibilityLabel("Does nothing yet")
            } else {
                does(actions, hasProblem: !store.compiled.problems(at: .automation(event)).isEmpty)
            }
        }
    }

    @ViewBuilder
    private func does(_ actions: IdentifiedList<Action>, hasProblem: Bool) -> some View {
        Spacer(minLength: 0)
        if hasProblem { Circle().fill(.waiting).frame(width: 7, height: 7).accessibilityLabel("Has a problem") }
        Text(actions.summary).font(.body14).foregroundStyle(actions.isEmpty ? .faint : .quiet)
    }

    private func toggle(_ subject: RulesModel.Subject) {
        if model.open == subject { model.close() } else { model.show(subject) }
    }
}

/// A row that opens what it's about beside the list
private struct OpeningRow<Content: View>: View {
    let isOpen: Bool
    let open: () -> Void
    @ViewBuilder let content: Content
    @State private var isPointed = false

    var body: some View {
        HStack(spacing: 12) { content }
            .lineLimit(1)
            .paneRow()
            .background {
                RoundedRectangle(cornerRadius: Corner.pane - Self.inset, style: .continuous).fill(.well).padding(Self.inset).opacity(isOpen ? 1 : isPointed ? 0.5 : 0)
            }
            .contentShape(.rect)
            .onHover { inside in Motion.press.run { isPointed = inside } }
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, open)
    }

    private static var inset: CGFloat { 4 }
}

/// Rows of a ``Pane`` that the mouse puts into another order
private struct ReorderableRows<ID: Hashable & Sendable, Row: View>: View {
    let ids: [ID]
    /// To this place in the list without it
    let move: (ID, Int) -> Void
    @ViewBuilder let row: (ID) -> Row
    @State private var heights: [ID: CGFloat] = [:]
    @State private var reordering: Reordering<ID>? = nil

    var body: some View {
        ForEach(reordering?.order ?? ids, id: \.self) { id in
            let isCarried = reordering?.carried == id
            row(id)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[id] = $0 + PaneLine.height }
                .background {
                    RoundedRectangle(cornerRadius: Corner.pane, style: .continuous).fill(.raised).shadow(color: .black.opacity(0.3), radius: 12, y: 6).opacity(isCarried ? 1 : 0)
                }
                .offset(y: isCarried ? reordering?.offset ?? 0 : 0)
                .transaction { if isCarried { $0.animation = nil } } // It's held: only the others move by themselves
                .zIndex(isCarried ? 1 : 0)
                .gesture(carry(id))
        }
    }

    private func carry(_ id: ID) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                var next = reordering ?? Reordering(id, in: ids, heights: heights)
                next.carry(by: value.translation.height)
                Motion.surface.run { reordering = next }
            }
            .onEnded { _ in
                guard let reordering else { return }
                Motion.settle.run {
                    move(reordering.carried, reordering.index)
                    self.reordering = nil
                }
            }
    }
}

extension View {
    /// A column that scrolls, and fades out before it's under the bar
    fileprivate func scrolls(under bar: CGFloat, width: CGFloat) -> some View {
        scrollsAsColumn(width: width, top: bar + 28, bottom: 72).mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom).frame(height: bar + 14)
                Color.black
            }
        }
    }
}

extension AutomationEvent {
    fileprivate var symbol: String {
        switch self {
            case .startup: "power"
            case .focusChange: "macwindow.on.rectangle"
            case .monitorChange: "display.2"
            case .modeChange: "keyboard"
        }
    }
}

extension Settings.WindowCondition {
    @MainActor
    var app: String { appBundleId.map(AppCatalog.name(of:)) ?? "Any app" }

    /// Beside the app. nil: nothing else
    @MainActor
    fileprivate var summary: String? {
        let parts = [
            appBundleId.flatMap { AppCatalog.isInstalled($0) ? nil : "not on this Mac" },
            windowTitlePattern.map { "title contains \($0)" },
            appNamePattern.map { "app name contains \($0)" },
            workspace.map { "on workspace \($0)" },
            duringStartup.map { $0 ? "only while MarSpace starts" : "not while MarSpace starts" },
        ].compactMap(\.self).joined(separator: ", ")
        return parts.isEmpty ? nil : parts.prefix(1).uppercased() + parts.dropFirst()
    }
}
