import SwiftUI

/// The window: the map, over it what the bar leads to, over all of it the bar
struct WindowView: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        let picture = Desk.shared.picture
        let health = Health.now(store: model.store)
        let close = model.closeTo(picture)
        let showsMap = model.place == .workspaces || model.place == .look
        GeometryReader { proxy in
            let geometry = WindowGeometry(size: proxy.size)
            let screen = close.flatMap { picture.monitors.getOrNil(atIndex: $0.monitorIndex) }.flatMap(geometry.closeUp(of:))
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.ground)
                WorkspaceMap(
                    picture: picture, titles: Desk.shared.titles, hand: model.hand, movesWindows: health.isOn && model.place == .workspaces,
                    stage: .window(proxy.size, area: geometry.map),
                    closeUp: close.flatMap { close in screen.map { .init(workspace: close.name, place: $0) } },
                    border: model.store.settings.appearance.focusBorder,
                    ringed: (model.place == .look ? close : picture.focusedWorkspace)?.name,
                ) { model.comeCloser(to: $0.name) }
                    .animation(Motion.surface.allowed, value: picture) // What happens on the desk moves here too
                    .compositingGroup() // A window that covers another one covers it also while the map is pale
                    .opacity(!showsMap ? 0 : health.isOn ? 1 : Pale.off)
                    .scaleEffect(showsMap ? 1 : 0.94)
                    .allowsHitTesting(showsMap)
                    .accessibilityHidden(!showsMap)
                if let close, let screen {
                    Group {
                        if model.place == .look {
                            VStack(alignment: .leading, spacing: 24) { SettingSections(of: .look) }
                        } else {
                            WorkspaceColumn(workspace: close, monitors: picture.monitors).id(close.name)
                        }
                    }
                    .scrollsAsColumn(bottom: WindowGeometry.margin)
                    .scrollsToTheSetting(of: model.place)
                    .frame(height: proxy.size.height - screen.minY)
                    .id(model.place)
                    .offset(x: screen.maxX + WindowGeometry.margin, y: screen.minY)
                    .transition(Self.beside)
                }
                if model.place == .shortcuts {
                    ShortcutsPlace(size: proxy.size, picture: picture, model: model.keyboard).transition(Self.page)
                }
                if model.place == .rules { RulesPlace(size: proxy.size, model: model.rules).transition(Self.page) }
                if model.place == .behavior { BehaviorPlace(size: proxy.size).transition(Self.page) }
                WindowBar(isOpen: model.isClose(picture), health: health).frame(width: proxy.size.width)
                if model.isHealthShown {
                    // Like under a menu: a click beside it only closes it
                    Rectangle().fill(.clear).contentShape(.rect).onTapGesture(perform: model.toggleHealth).accessibilityHidden(true)
                    HealthList(health: health, show: { model.show($0) })
                        .frame(width: proxy.size.width - 2 * WindowBar.trailing, alignment: .trailing)
                        .padding(.top, WindowGeometry.bar)
                        .transition(OpacityTransition().combined(with: ScaleTransition(0.96, anchor: .topTrailing)))
                }
                if let search = model.search {
                    Rectangle().fill(.shade).contentShape(.rect).onTapGesture(perform: model.toggleSearch).accessibilityHidden(true).transition(.opacity)
                    SearchView(model: search)
                        .padding(.top, proxy.size.height / 6)
                        .frame(width: proxy.size.width)
                        .transition(OpacityTransition().combined(with: ScaleTransition(0.97)))
                }
                VStack(spacing: 12) {
                    if let refusal = model.refusal { FloatingNote(message: refusal).transition(Self.fromBelow) }
                    if let removal = model.store.removal {
                        FloatingNote(message: removal.message, button: ("Undo", model.store.undoRemoval)).transition(Self.fromBelow)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height - WindowGeometry.margin / 2, alignment: .bottom)
            }
            .animation(Motion.surface.allowed, value: model.store.removal)
            .animation(Motion.surface.allowed, value: model.refusal)
        }
        .ignoresSafeArea()
        .onChange(of: model.store.settings.appearance.gaps, initial: true) { model.showGaps() }
        .environment(model.store)
        .environment(model.updates)
        .tint(.colorOfTheUser)
        .allowsWindowActivationEvents() // The first click already does something: it isn't only for bringing the window to the front
    }

    /// A page comes a little closer, and is gone before the map is back
    private static var page: some Transition {
        AsymmetricTransition(
            insertion: OpacityTransition().combined(with: ScaleTransition(1.03)).animation(Motion.surface.allowed),
            removal: OpacityTransition().animation(Motion.leave.allowed),
        )
    }

    private static var fromBelow: some Transition { OpacityTransition().combined(with: OffsetTransition(CGSize(width: 0, height: 24))) }

    /// What stands beside a workspace comes in once the camera is nearly there
    static var beside: some Transition {
        AsymmetricTransition(
            insertion: OpacityTransition().combined(with: OffsetTransition(CGSize(width: 36, height: 0))).animation(Motion.surface.allowed?.delay(Motion.delayUntilNearlyThere)),
            removal: OpacityTransition().animation(Motion.leave.allowed),
        )
    }
}
