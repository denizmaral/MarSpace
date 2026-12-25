import Common
import SwiftUI

/// The row of the menu bar item, customized like a toolbar: drag a workspace from the palette under it into it, drag one within it to
/// reorder, drag one out (or ×) to remove it. The order is the order of the favorites (see ``StripWell``)
struct StripEditor: View {
    @EnvironmentObject private var viewModel: TrayMenuModel

    var body: some View {
        let state = viewModel.menuBarState
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                PaneTitle(title: "Workspaces in the row")
                Spacer(minLength: 8)
                if !state.favorites.isEmpty {
                    Button { viewModel.clearFavorites() } label: { Text("Automatic").font(.caption13.weight(.medium)).foregroundStyle(.text).contentShape(.rect) }
                        .buttonStyle(Pressed())
                        .help("Every workspace with windows, as they come and go")
                }
            }
            Strip(state: state)
            Text(state.favorites.isEmpty
                ? "Automatic: every workspace with windows. Click or drag workspaces to choose your own, also empty ones."
                : "Drag to reorder, drag out or × to remove. The workspace that you're on comes after them.")
                .note()
                .padding(.horizontal, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 27, maximum: 44), spacing: 5)], spacing: 5) {
                ForEach(state.workspaces, id: \.name) { workspace in
                    PaletteChip(
                        name: workspace.name,
                        isFavorite: state.favorites.contains(workspace.name),
                        isShown: state.isInStrip(workspace),
                        hasWindows: !workspace.isEffectivelyEmpty,
                    ) { viewModel.toggleFavorite(workspace.name) }
                }
            }
            Pane {
                LabeledRow(title: "Click goes to a workspace", note: "A right click opens this panel") {
                    Switch(title: "Click goes to a workspace", isOn: $viewModel.experimentalUISettings.switchesWorkspaceOnClick)
                }
                if state.desk.monitors.count > 1 {
                    LabeledRow(title: "Group by monitor") {
                        Switch(title: "Group by monitor", isOn: $viewModel.experimentalUISettings.groupsWorkspacesByMonitor)
                    }
                }
            }
        }
        // A workspace dragged out of the strip: it isn't in the menu bar any more
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard case .stripWorkspace(let name)? = items.first.flatMap(StripDrag.init) else { return false }
            viewModel.removeFavorite(name)
            return true
        }
    }
}

/// The workspaces of the row: the favorites can be moved and removed, the one that is shown only because it's focused can be dragged in place
private struct Strip: View {
    let state: MenuBarState
    @EnvironmentObject private var viewModel: TrayMenuModel
    @State private var isTargeted = false

    private static let shape = RoundedRectangle(cornerRadius: Corner.highlight, style: .continuous)
    private static let spacing: CGFloat = 5

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 40), spacing: Self.spacing)], spacing: Self.spacing) {
            ForEach(state.strip, id: \.name) { workspace in
                StripChip(name: workspace.name, isFavorite: state.favorites.contains(workspace.name) || state.favorites.isEmpty)
            }
        }
        // Room for two lines, also with fewer: the palette under it stays where it is while its workspaces are clicked one after the other
        // (the first one replaces every workspace with windows)
        .frame(maxWidth: .infinity, minHeight: 2 * StripChip.height + Self.spacing, alignment: .top)
        .padding(8)
        .background(.well, in: Self.shape)
        .overlay { Self.shape.strokeBorder(.tint, lineWidth: Line.strong).opacity(isTargeted ? 1 : 0) }
        .animation(Motion.surface.allowed, value: state.strip.map(\.name))
        .dropDestination(for: String.self) { items, _ in
            guard let name = items.first.flatMap(StripDrag.init)?.name else { return false }
            viewModel.dropFavorite(name, before: nil)
            return true
        } isTargeted: { isTargeted = $0 }
    }
}

/// A workspace in the row
private struct StripChip: View {
    let name: String
    /// In the row because it was chosen (or, without favorites, because it has windows)
    let isFavorite: Bool
    @EnvironmentObject private var viewModel: TrayMenuModel
    @State private var isTargeted = false

    static let height: CGFloat = 26

    var body: some View {
        ChipFace(name: name, height: Self.height, ink: isFavorite ? .text : .quiet, ground: isFavorite ? .chosen : .line)
            .accessibilityLabel(isFavorite ? "Workspace \(name)" : "Workspace \(name), shown because you're on it")
            .overlay(alignment: .leading) { // Where a dropped workspace goes: before this one
                Capsule().fill(.tint).frame(width: 3).padding(.vertical, 3).offset(x: -4).opacity(isTargeted ? 1 : 0)
            }
            .overlay(alignment: .topTrailing) {
                if isFavorite {
                    Button { viewModel.removeFavorite(name) } label: {
                        Image(systemName: "xmark.circle.fill").font(.micro).foregroundStyle(.onAccent, .quiet)
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: -5)
                    .help("Remove \(name) from the menu bar")
                    .accessibilityLabel("Remove \(name) from the menu bar")
                }
            }
            .draggable(StripDrag.stripWorkspace(name).string) { DraggedChip(name: name) }
            .dropDestination(for: String.self) { items, _ in
                guard let dropped = items.first.flatMap(StripDrag.init)?.name, dropped != name else { return false }
                viewModel.dropFavorite(dropped, before: name)
                return true
            } isTargeted: { isTargeted = $0 }
            .help(isFavorite ? "Drag to reorder, drag out to remove" : "Shown because you're on it")
    }
}

/// A workspace in the palette under the row, also an empty one: a click keeps it in the menu bar (or not any more), a drag puts it at a
/// place in the row. A tap and not a button, which keeps the mouse to itself: the chip is dragged too
private struct PaletteChip: View {
    let name: String
    let isFavorite: Bool
    /// In the menu bar right now: chosen, or (without favorites) a workspace with windows
    let isShown: Bool
    let hasWindows: Bool
    let toggle: () -> Void

    var body: some View {
        ChipFace(name: name, height: 24, ink: isFavorite ? .onAccent : hasWindows ? .text : .faint, ground: isFavorite ? .accent : isShown ? .well : .line)
            .onTapGesture(perform: toggle)
            .draggable(StripDrag.workspace(name).string) { DraggedChip(name: name) }
            .animation(Motion.press.allowed, value: isFavorite)
            .help(isFavorite ? "In the menu bar, also when it's empty. Click to remove" : "Click to keep \(name) in the menu bar, or drag it to its place")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Workspace \(name)")
            .accessibilityValue(isFavorite ? "kept in the menu bar" : isShown ? "in the menu bar now" : "not in the menu bar")
            .accessibilityAddTraits(isFavorite ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, toggle)
    }
}

/// What the mouse carries while a workspace is dragged
private struct DraggedChip: View {
    let name: String

    var body: some View { ChipFace(name: name, height: StripChip.height, ink: .onAccent, ground: .accent).frame(width: 30) }
}

private struct ChipFace: View {
    let name: String
    let height: CGFloat
    let ink: Ink
    let ground: Ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.face, style: .continuous)
        Text(name).font(.caption13.weight(.semibold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(ground, in: shape)
            .contentShape(shape)
    }
}
