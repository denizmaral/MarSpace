import Common
import SwiftUI

/// Beside a workspace from close by: what it is, and what belongs to it
struct WorkspaceColumn: View {
    let workspace: WorkspacePicture
    let monitors: [MonitorPicture]
    @Environment(WindowModel.self) private var model
    @Environment(SettingsStore.self) private var store

    /// The apps that a window rule sends here
    private var apps: [String] {
        store.settings.windowRules.reduce(into: []) { apps, rule in
            guard let app = rule.condition.appBundleId, !apps.contains(app), rule.actions.contains(where: { $0 == .moveWindowToWorkspace(workspace.name) }) else { return }
            apps.append(app)
        }
    }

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
                    Segmented(title: "Layout", options: WorkspaceLayout.allCases.map { ($0, $0.title) }, selection: Binding(
                        get: { workspace.layout }, set: { model.run(.setLayout($0, ofWorkspace: workspace.name)) },
                    ))
                }
                .padding(.vertical, 6)
                .paneRow()
                if monitors.count > 1 { LabeledRow(title: "Monitor") { monitorMenu } }
            }
            if !apps.isEmpty {
                Pane(title: "Opens here") { ForEach(apps, id: \.self) { OpeningAppRow(bundleId: $0) } }
            }
        }
        .frame(width: WindowGeometry.column, alignment: .leading)
    }

    @ViewBuilder
    private var monitorMenu: some View {
        let name = monitors.getOrNil(atIndex: workspace.monitorIndex)?.name ?? ""
        if workspace.isAssignedToMonitor {
            Text(name).font(.body14).foregroundStyle(.quiet).help("Your settings keep it on this monitor")
        } else {
            Menu {
                ForEach(monitors, id: \.position) { monitor in
                    Button(monitor.name) { model.run(.moveWorkspace(workspace.name, toMonitor: monitor.position)) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(name).font(.body14).foregroundStyle(.quiet)
                    Image(systemName: "chevron.up.chevron.down").font(.micro).foregroundStyle(.faint)
                }
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
        }
    }
}

private struct OpeningAppRow: View {
    let bundleId: String
    private static let icon: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            if let url = AppCatalog.url(of: bundleId), let icon = AppIconCache.bitmap(url, side: Int(Self.icon * 2)) {
                Image(decorative: icon, scale: 2).frame(width: Self.icon, height: Self.icon)
            }
            Text(AppCatalog.name(of: bundleId)).font(.body14).foregroundStyle(.text).lineLimit(1)
        }
        .paneRow()
    }
}
