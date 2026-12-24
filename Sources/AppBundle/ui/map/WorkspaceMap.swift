import Common
import SwiftUI

/// The map of all workspaces, one picture that a camera moves over
struct WorkspaceMap: View {
    let picture: DeskPicture
    /// With the window that is held at its new place (``Desk/pictureOfTheDrop``)
    let drop: DeskPicture?
    let titles: [OpaqueWindowId: String]
    let hand: Hand
    /// While MarSpace is off, no window can be moved
    let movesWindows: Bool
    let size: CGSize
    /// The part of `size` that the whole map fits into
    let area: CGRect
    /// The workspace that the camera is close to, and where its screen stands then. nil: the whole map
    let closeUp: CloseUp?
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
        let shown = drop ?? picture
        let plan = MapPlan(held?.desk ?? picture, in: area)
        let surface = DeskSurface(picture: shown, plan: plan)
        let camera = closeUp.flatMap { closeUp in plan.screens[closeUp.workspace].map { Camera(showing: $0, in: closeUp.place) } } ?? Camera()
        ZStack(alignment: .topLeading) {
            Dots(scale: camera.scale, x: camera.offset.x, y: camera.offset.y).opacity(closeUp == nil ? 1 : 0)
            ForEach(picture.monitors, id: \.position) { monitor in
                let point = camera.apply(plan.heads[monitor.position] ?? .zero)
                Text(monitor.name).font(.subtitle).foregroundStyle(.text).fixedSize().background(.ground).offset(x: point.x, y: point.y)
                    .opacity(closeUp == nil ? 1 : 0)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(shown.workspaces, id: \.name) { workspace in
                if let screen = plan.screens[workspace.name], let monitor = picture.monitors.getOrNil(atIndex: workspace.monitorIndex) {
                    let rect = camera.apply(screen)
                    let isClose = closeUp?.workspace == workspace.name
                    WorkspaceCard(
                        workspace: workspace, size: rect.size, labelWidth: screen.width, isLabeled: closeUp == nil,
                        corners: MapCorners(radius: border.radius, scale: rect.width / monitor.size.width),
                        slot: held?.window.id, isTarget: held.map { $0.target == workspace.name && $0.source != workspace.name } ?? false,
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
            if let held { HeldTile(held: held, corner: MapCorners(radius: border.radius, scale: 0).ofAWindow).zIndex(2) } // Like on the smallest workspace
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 4)
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged { hand.drag(from: $0.startLocation, to: $0.location, on: surface) }
                .onEnded { _ in hand.drop(on: surface) },
            isEnabled: closeUp == nil && movesWindows,
        )
        .onChange(of: isDragging) { if !isDragging { hand.release() } }
        .pointerStyle(held == nil ? nil : .grabActive)
        .clipped()
    }
}

/// The window that is held, over everything
private struct HeldTile: View {
    let held: HeldWindow
    let corner: CGFloat

    var body: some View {
        let frame = CGRect(origin: .zero, size: held.size)
        WindowTile(tile: .init(window: held.window, rect: frame, visible: frame, coversAnother: false), corner: corner)
            .compositingGroup()
            .shadow(color: .black.opacity(held.isLanding ? 0 : 0.35), radius: 14, y: 8)
            .offset(x: -held.size.width / 2, y: -held.size.height / 2)
            .offset(held.grip) // On its own: it still moves to the pointer while the pointer moves on
            .offset(x: held.pointer.x, y: held.pointer.y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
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
    /// The line under it doesn't grow with the camera
    let labelWidth: CGFloat
    let isLabeled: Bool
    let corners: MapCorners
    /// The window that is held
    let slot: OpaqueWindowId?
    /// It gets that window
    let isTarget: Bool
    let border: Settings.Appearance.FocusBorder
    let titles: [OpaqueWindowId: String]
    let choose: () -> Void
    @State private var isPointed = false
    @State private var pointedWindow: OpaqueWindowId? = nil



    private var apps: String {
        workspace.windows.compactMap(\.appName).reduce(into: []) { names, name in if !names.contains(name) { names.append(name) } }.joined(separator: ", ")
    }

    var body: some View {
        let isSmall = !MapPlan.hasLabel(labelWidth)
        let isLit = isPointed || isTarget
        let shape = RoundedRectangle(cornerRadius: corners.ofTheScreen, style: .continuous)
        let pointedApp = workspace.windows.first { $0.id == pointedWindow }?.appName
        WorkspaceScreen(workspace: workspace, size: size, corners: corners, slot: slot, border: border, titles: titles, pointed: $pointedWindow)
            .overlay {
                if isSmall {
                    Text(workspace.name).font(.caption13.weight(.medium)).foregroundStyle(isLit ? .text : .faint).lineLimit(1).opacity(isLabeled ? 1 : 0)
                }
            }
            .overlay { shape.strokeBorder(isLit ? .lineStrong : .line, lineWidth: isTarget ? 2 : 1) }
            .background { shape.fill(.desktop).shadow(color: .black.opacity(isLit && isLabeled ? 0.28 : 0), radius: 18, y: 10) }
            .overlay(alignment: .bottomLeading) {
                if !isSmall {
                    HStack(spacing: 8) {
                        Text(workspace.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.text).lineLimit(1)
                        Text(pointedApp ?? apps).font(.caption13).foregroundStyle(pointedApp == nil ? .faint : .text).lineLimit(1)
                            .contentTransition(.opacity).animation(Motion.press.allowed, value: pointedApp)
                    }
                    .background(.ground)
                    .frame(width: labelWidth, height: MapPlan.label, alignment: .leading)
                    .offset(y: MapPlan.label)
                    .opacity(isLabeled ? 1 : 0)
                }
            }
            .contentShape(.rect)
            .onPointer { inside in Motion.press.run { isPointed = inside } }
            .onTapGesture(perform: choose)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Workspace \(workspace.name)")
            .accessibilityValue(apps)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { choose() }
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
