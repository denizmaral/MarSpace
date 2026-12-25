import Common
import SwiftUI

/// The map of all workspaces, one picture that a camera moves over
struct WorkspaceMap: View {
    let picture: DeskPicture
    var titles: [OpaqueWindowId: String] = [:]
    let hand: Hand
    /// Not while MarSpace is off, and not where the map is only looked at
    let movesWindows: Bool
    let stage: MapStage
    /// The workspace that the camera is close to, and where its screen stands then. nil: the whole map
    var closeUp: CloseUp? = nil
    let border: Settings.Appearance.FocusBorder
    /// The one whose front window has the border
    let ringed: String?
    let choose: (WorkspacePicture) -> Void
    @GestureState private var isDragging = false

    struct CloseUp: Equatable {
        let workspace: String
        let place: CGRect
    }

    var body: some View {
        let held = hand.held
        let shown = hand.pictureOfTheDrop ?? picture
        let planUnderTheMouse = MapPlan(held?.desk ?? picture, on: stage)
        let plan = hand.planOfTheDrop(planUnderTheMouse)
        let camera = closeUp.flatMap { closeUp in plan.screens[closeUp.workspace].map { Camera(showing: $0, in: closeUp.place) } } ?? Camera()
        let visiblePlan = closeUp.map { planUnderTheMouse.seen(through: camera, closeTo: $0.workspace) } ?? planUnderTheMouse
        ZStack(alignment: .topLeading) {
            if case .window = stage { Dots(scale: camera.scale, x: camera.offset.x, y: camera.offset.y).opacity(closeUp == nil ? 1 : 0) }
            ForEach(picture.monitors, id: \.position) { monitor in
                if let head = plan.heads[monitor.position] {
                    let point = camera.apply(head)
                    Text(monitor.name).font(stage.words.monitor).foregroundStyle(.text).fixedSize().background(stage.ground).offset(x: point.x, y: point.y)
                        .opacity(closeUp == nil ? 1 : 0)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            ForEach(shown.workspaces, id: \.name) { workspace in
                if let screen = plan.screens[workspace.name], let monitor = picture.monitors.getOrNil(atIndex: workspace.monitorIndex) {
                    let rect = camera.apply(screen)
                    let isClose = closeUp?.workspace == workspace.name
                    WorkspaceCard(
                        workspace: workspace, size: rect.size, label: CGSize(width: screen.width, height: plan.label), stage: stage, isLabeled: closeUp == nil,
                        corners: MapCorners(radius: border.radius, scale: rect.width / monitor.size.width),
                        monitor: picture.nameOfMonitor(showing: workspace), slot: held?.window?.id, isHeld: held?.workspace?.name == workspace.name, isTarget: hand.landingPlace == workspace.name,
                        border: border, titles: isClose ? titles : [:],
                    ) { choose(workspace) }
                        .offset(x: rect.minX, y: rect.minY)
                        .opacity(closeUp == nil || isClose ? 1 : 0)
                        .zIndex(isClose ? 1 : 0)
                        .allowsHitTesting(closeUp == nil)
                }
            }
            if let ringed = shown.workspaces.first(where: { $0.name == ringed }), let screen = plan.screens[ringed.name],
               let monitor = picture.monitors.getOrNil(atIndex: ringed.monitorIndex)
            {
                let rect = camera.apply(screen)
                let scale = rect.width / monitor.size.width
                FocusRing(rect: ringed.focusFrame(on: rect), corner: MapCorners(radius: border.radius, scale: scale).ofAWindow, scale: scale, border: border)
                    .opacity(closeUp == nil || closeUp?.workspace == ringed.name ? 1 : 0)
                    .zIndex(1)
            }
            if let held { HeldTile(held: held, stage: stage, label: plan.label, corners: MapCorners(radius: border.radius, scale: 0), border: border).zIndex(2) } // Like on the smallest workspace
        }
        .frame(width: size(plan).width, height: size(plan).height, alignment: .topLeading)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 4)
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged { hand.drag(from: $0.startLocation, to: $0.location, on: visiblePlan) }
                .onEnded { _ in hand.drop(on: visiblePlan) },
            isEnabled: movesWindows,
        )
        .onChange(of: isDragging) { if !isDragging { hand.release() } }
        .pointerStyle(held == nil ? nil : .grabActive)
        .clipped()
    }

    private func size(_ plan: MapPlan) -> CGSize {
        switch stage {
            case .window(let size, _): size
            case .panel: plan.size
        }
    }
}

/// What is held, over everything
private struct HeldTile: View {
    let held: HeldThing
    let stage: MapStage
    /// The height of the name under a workspace
    let label: CGFloat
    let corners: MapCorners
    let border: Settings.Appearance.FocusBorder

    var body: some View {
        thing
            .compositingGroup()
            .elevated(.carried, !held.isLanding)
            .offset(x: -held.size.width / 2, y: -held.size.height / 2)
            .offset(held.grip) // On its own: it still moves to the pointer while the pointer moves on
            .offset(x: held.pointer.x, y: held.pointer.y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var thing: some View {
        switch held.thing {
            case .window(let window):
                let frame = CGRect(origin: .zero, size: held.size)
                WindowTile(tile: .init(window: window, rect: frame, visible: frame, coversAnother: false), corner: corners.ofAWindow)
            case .workspace(let workspace):
                WorkspaceScreen(workspace: workspace, size: held.size, corners: corners, border: border, pointed: .constant(nil))
                    .overlay { RoundedRectangle(cornerRadius: corners.ofTheScreen, style: .continuous).strokeBorder(.lineStrong, lineWidth: Line.thin) }
                    .overlay(alignment: .bottomLeading) { // Without it, it could be one of its windows
                        WorkspaceName(workspace: workspace, stage: stage).fixedSize().padding(.horizontal, 4).background(stage.ground, in: .rect(cornerRadius: Corner.miniature))
                            .frame(height: label).offset(y: label)
                    }
        }
    }
}

/// Where there is no room under it
private struct NameOnAScreen: View {
    let name: String
    let isLit: Bool

    var body: some View { Text(name).font(.caption13.weight(.medium)).foregroundStyle(isLit ? .text : .faint).lineLimit(1) }
}

extension WorkspacePicture {
    /// The window that has the focus, or the whole screen of an empty workspace
    func focusFrame(on screen: CGRect) -> CGRect {
        guard let front = tiles(in: screen.size).last else { return screen }
        let visible = front.rect.offsetBy(dx: screen.minX, dy: screen.minY).intersection(screen)
        return visible.isNull ? screen : visible
    }
}

/// A workspace on the map: its screen, and under it its name and its apps, or the app of the window under the mouse
private struct WorkspaceCard: View {
    let workspace: WorkspacePicture
    let size: CGSize
    /// The line under it. It doesn't grow with the camera
    let label: CGSize
    let stage: MapStage
    let isLabeled: Bool
    let corners: MapCorners
    /// The one that shows it, if there are several
    let monitor: String?
    /// The window that is held
    let slot: OpaqueWindowId?
    /// It's held itself: this is where it goes, or where it was
    let isHeld: Bool
    /// What is held lands here
    let isTarget: Bool
    let border: Settings.Appearance.FocusBorder
    let titles: [OpaqueWindowId: String]
    let choose: () -> Void
    @State private var isPointed = false
    @State private var pointedWindow: OpaqueWindowId? = nil

    private var apps: String { workspace.appNames.joined(separator: ", ") }

    var body: some View {
        let isSmall = !MapPlan.hasLabel(label.width)
        let isLit = isPointed || isTarget
        let shape = RoundedRectangle(cornerRadius: corners.ofTheScreen, style: .continuous)
        let pointedApp = workspace.windows.first { $0.id == pointedWindow }?.appName
        WorkspaceScreen(workspace: workspace, size: size, corners: corners, slot: slot, border: border, titles: titles, pointed: $pointedWindow)
            .overlay {
                if isSmall {
                    NameOnAScreen(name: workspace.name, isLit: isLit).opacity(isLabeled ? 1 : 0)
                }
            }
            .overlay { shape.strokeBorder(isLit ? .lineStrong : .line, lineWidth: Line.thin) }
            .background { shape.fill(.desktop).elevated(.pointed, isLit && isLabeled) }
            .overlay(alignment: .bottomLeading) {
                if !isSmall {
                    HStack(spacing: stage.words.spacing) {
                        WorkspaceName(workspace: workspace, stage: stage)
                        Text(pointedApp ?? apps).font(stage.words.apps).foregroundStyle(pointedApp == nil ? .faint : .text).lineLimit(1)
                            .contentTransition(.opacity).animation(Motion.press.allowed, value: pointedApp)
                    }
                    .background(stage.ground)
                    .frame(width: label.width, height: label.height, alignment: .leading)
                    .offset(y: label.height)
                    .opacity(isLabeled ? 1 : 0)
                }
            }
            .opacity(isHeld ? Pale.carried : 1)
            .overlay { if isTarget { shape.strokeBorder(.colorOfTheUser, lineWidth: Line.strong) } }
            .contentShape(.rect)
            .onPointer { inside in Motion.press.run { isPointed = inside } }
            .onTapGesture(perform: choose)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Workspace \(workspace.name)")
            .accessibilityValue([apps, monitor.map { "on \($0)" }].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(workspace.isFocused ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose() }
    }
}

/// Where all workspaces are equally large, the name says where the user is, like in the menu bar item: filled, and outlined if another monitor shows
/// it. The border of the focused window doesn't: it's one that can be turned off
private struct WorkspaceName: View {
    let workspace: WorkspacePicture
    let stage: MapStage

    var body: some View {
        let name = Text(workspace.name).font(stage.words.name).lineLimit(1)
        switch stage {
            case .window: name.foregroundStyle(.text)
            case .panel:
                let shape = RoundedRectangle(cornerRadius: Corner.miniature, style: .continuous)
                name.foregroundStyle(workspace.isFocused ? .onAccent : .text)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 18, minHeight: 18)
                    .background { shape.fill(.accent).opacity(workspace.isFocused ? 1 : 0) }
                    .overlay { shape.strokeBorder(.quiet, lineWidth: Line.thin).opacity(workspace.isVisible && !workspace.isFocused ? 1 : 0) }
        }
    }
}

/// The dots of the ground. They move with the camera
private struct Dots: View, Animatable {
    var scale: CGFloat
    var x: CGFloat
    var y: CGFloat
    private static let step: CGFloat = 28

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(scale, AnimatablePair(x, y)) }
        set { (scale, x, y) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    var body: some View {
        Canvas { context, size in
            let step = Self.step * scale
            guard step < 400 else { return } // Close by, there is at most a dot or two
            let radius = 0.9 * min(scale, 2)
            var dots = Path()
            var dotX = x.truncatingRemainder(dividingBy: step)
            while dotX < size.width {
                var dotY = y.truncatingRemainder(dividingBy: step)
                while dotY < size.height {
                    dots.addEllipse(in: CGRect(x: dotX - radius, y: dotY - radius, width: 2 * radius, height: 2 * radius))
                    dotY += step
                }
                dotX += step
            }
            context.fill(dots, with: .style(.dots))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
