import Common
import SwiftUI

/// The panel of the menu bar item (see ``MenuBarItem``): the workspaces, all the same size, or the page about the item itself
struct PanelView: View {
    /// What the screen has under the item (see ``PanelFrame``)
    let maxHeight: CGFloat
    @Environment(PanelModel.self) private var model
    @State private var isScrolled = false

    static let width: CGFloat = 380
    static let stage = MapStage.panel(width: width)
    /// Between the edge of the panel and what is in it
    static let margin = MapPlan.marginInThePanel

    /// As high as its content, at most `maxHeight`: then what is between the head and the foot scrolls
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.pane, style: .continuous)
        HeightLimit(maxHeight: maxHeight) {
            VStack(spacing: 0) {
                PanelHead()
                    .overlay(alignment: .bottom) { Rectangle().fill(.line).frame(height: Line.thin).opacity(isScrolled ? 1 : 0) }
                if model.updates.state.isAboutANewVersion {
                    UpdateRow()
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .background(.well, in: .rect(cornerRadius: Corner.highlight, style: .continuous))
                        .padding(.horizontal, Self.margin)
                        .padding(.top, 8)
                }
                ScrollView(.vertical) { content.frame(width: Self.width) }
                    .scrollBounceBehavior(.basedOnSize)
                    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 0.5 } action: { isScrolled = $1 }
                    .overlay(alignment: .bottom) {
                        if let refusal = model.refusal { FloatingNote(message: refusal).padding(Self.margin).transition(.opacity) }
                    }
                    .animation(Motion.surface.allowed, value: model.refusal)
                PanelFoot()
            }
        }
        .frame(width: Self.width)
        .background { shape.fill(.floating) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.lineStrong, lineWidth: Line.thin).allowsHitTesting(false) }
        .tint(.colorOfTheUser)
        .environment(model.updates)
        .allowsWindowActivationEvents() // The first click already does something: MarSpace may not be the active app yet
    }

    @ViewBuilder
    private var content: some View {
        if !EngineState.shared.mayControlWindows {
            PermissionSteps(procedure: WindowControlPermission.shared.procedure, request: WindowControlPermission.shared.startRequest)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Self.margin)
        } else {
            switch model.page {
                case .workspaces: PanelMap().transition(.opacity)
                case .menuBar: MenuBarPage().padding(Self.margin).transition(.opacity)
            }
        }
    }
}

/// The workspaces. A click goes there, a window is dragged from one to the other
private struct PanelMap: View {
    @Environment(PanelModel.self) private var model

    var body: some View {
        let (desk, isOn) = (Desk.shared, EngineState.shared.isEnabled)
        WorkspaceMap(
            picture: desk.picture, hand: model.hand, movesWindows: isOn, stage: PanelView.stage,
            border: SettingsStore.shared.settings.appearance.focusBorder, ringed: desk.picture.focusedWorkspace?.name,
        ) { model.goToWorkspace($0.name) }
            .animation(Motion.surface.allowed, value: desk.picture)
            .compositingGroup() // A window that covers another one covers it also while the map is pale
            .opacity(isOn ? 1 : Pale.off) // A click says that it's off
    }
}

/// What it is, how it is, and the switch
private struct PanelHead: View {
    @Environment(PanelModel.self) private var model

    var body: some View {
        let health = Health.now()
        HStack(spacing: 10) {
            Mark()
            Text(aeroSpaceAppName).font(.subtitle).foregroundStyle(.text)
            Spacer()
            HealthButton(title: health.title, isOn: health.isOn, hasTrouble: !health.troubles.isEmpty, isOpen: false) { model.openWindow(showsHealth: true) }
            Switch(title: aeroSpaceAppName, isOn: Binding(get: { EngineState.shared.isEnabled }, set: { EnableCommand.start($0 ? .on : .off) }))
        }
        .padding(.horizontal, PanelView.margin)
        .padding(.top, 12)
        .padding(.bottom, 2) // What is under it has a margin of its own
    }
}

/// Where one goes from here
private struct PanelFoot: View {
    @Environment(PanelModel.self) private var model

    var body: some View {
        let engine = EngineState.shared
        HStack(spacing: 18) {
            QuietButton(title: "Open", symbol: "macwindow") { model.openWindow() }
                .help("The workspaces, the shortcuts, the rules, the look")
            QuietButton(title: "Search", symbol: "magnifyingglass", action: model.search)
                .keyboardShortcut("k", modifiers: .command)
                .help("Goes to a window or a workspace, or runs a command ⌘K")
                .disabled(!engine.isEnabled || !engine.mayControlWindows)
            QuietButton(title: "Menu Bar", symbol: "menubar.rectangle", action: model.toggleMenuBar)
                .background { Capsule().fill(.well).padding(.horizontal, -10).opacity(model.page == .menuBar ? 1 : 0) }
                .help("How the menu bar shows the workspaces")
                .accessibilityAddTraits(model.page == .menuBar ? .isSelected : [])
                .disabled(!engine.mayControlWindows)
            Spacer(minLength: 0)
            QuietButton(title: "Quit \(aeroSpaceAppName)", symbol: "power", isSymbolOnly: true, action: model.quit)
                .keyboardShortcut("q", modifiers: .command)
                .help("Quit \(aeroSpaceAppName) ⌘Q")
        }
        .padding(.horizontal, PanelView.margin)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(.line).frame(height: Line.thin).padding(.horizontal, PanelView.margin) }
    }
}

/// Its content as high as it wants to be, but not higher than `maxHeight`: what the content does with less is up to it
/// (the panel scrolls). In one pass: the window of the panel follows this size (see ``MenuBarItem``), and a height that
/// is measured first and applied after would open the panel at the wrong height for a moment
private struct HeightLimit: SwiftUI.Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        // Whole points: the window may round half a point away (a display of one pixel per point), and a panel that is
        // half a point too low for its content scrolls by it
        return CGSize(width: ideal.width, height: min(ideal.height.rounded(.up), maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
