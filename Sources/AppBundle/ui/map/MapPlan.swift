import CoreGraphics

/// Where everything stands on the map. Every monitor is a group, true to scale.
///
/// In a window: large, the workspace that it shows, beside it the others in rows that end with it. The empty workspaces are rows at the foot.
/// The map always fits whole.
///
/// In the panel: its workspaces in rows of equal screens. An empty one is there only while a monitor shows it, and stands last: whichever workspace has
/// the focus, those with windows stay where they are
struct MapPlan: Equatable {
    private(set) var screens: [String: CGRect] = [:]
    /// The names of the monitors, where they are told
    private(set) var heads: [MonitorPosition: CGPoint] = [:]
    private(set) var size = CGSize.zero
    /// The height of the line under a workspace, with its name and its apps (see ``hasLabel(_:)``)
    let label: CGFloat
    /// Between two workspaces
    private let gap: CGFloat
    /// How large a window is while the mouse carries it: small enough to see what is under it, large enough to see it
    let held: SizeOfTheHeld

    // In a window
    private static let head: CGFloat = 34
    private static let groupGap: CGFloat = 34
    private static let labelInAWindow: CGFloat = 30
    private static let gapInAWindow: CGFloat = 20
    private static let heldInAWindow = SizeOfTheHeld(smallest: CGSize(width: 44, height: 34), largest: CGSize(width: 130, height: 90))
    private static let emptyHeight: CGFloat = 32
    private static let emptyGap: CGFloat = 8
    /// Two rows beside the large one, and more only where there are too many workspaces for two
    private static let fewestRows = 2
    /// The height of a workspace in the rows from which one still sees what is on it
    private static let smallestScreen: CGFloat = 36
    /// The scale of a monitor: from the one of a map without rows to the largest one, which leaves room beside a single workspace on a
    /// large window
    private static let scales: ClosedRange<CGFloat> = 0.02 ... 0.3
    /// Halving the scales that often leaves less than a point of a 5K display
    private static let steps = 13

    // In the panel
    /// So wide that one still sees what is where, and the names of two apps have room under it
    private static let columns = 3
    private static let headInThePanel: CGFloat = 22
    private static let labelInThePanel: CGFloat = 26
    private static let gapInThePanel: CGFloat = 10
    /// The icon of its app has room in it
    private static let smallestHeldInThePanel = CGSize(width: 24, height: 20)
    /// Around the map
    static let marginInThePanel: CGFloat = 16

    init(_ picture: DeskPicture, on stage: MapStage) {
        switch stage {
            case .window(_, let area): self.init(picture, in: area)
            case .panel(let width): self.init(picture, inRowsOf: Self.columns, width: width)
        }
    }

    private init(_ picture: DeskPicture, in area: CGRect) {
        let mostRows = max(Self.fewestRows, picture.monitors.indices.lazy.map { picture.workspacesBeside(monitor: $0).count }.max() ?? 0)
        let fitting = (Self.fewestRows ... mostRows).lazy.compactMap { Self.largest(picture, rows: $0, in: area.size) }.first
        self = fitting ?? MapPlan(picture, rows: mostRows, scale: Self.smallestScale(picture, rows: mostRows), width: area.width)
        // More workspaces than any rows have room for: smaller than one would like, but all there
        let shrink = fitting == nil ? min(1, area.width / size.width, area.height / size.height) : 1
        size = CGSize(width: size.width * shrink, height: size.height * shrink)
        let camera = Camera(scale: shrink, offset: CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
        screens = screens.mapValues(camera.apply)
        heads = heads.mapValues(camera.apply)
    }

    /// As one reads the map: for each monitor the workspace that it shows and the others, then the empty ones
    static func order(_ picture: DeskPicture) -> [String] {
        let listed = picture.monitors.indices.flatMap { index in
            picture.workspaces.filter { $0.isVisible && $0.monitorIndex == index } + picture.workspacesBeside(monitor: index)
        }
        return (listed + picture.workspaces.filter { !$0.isListed }).map(\.name)
    }

    /// The workspace at the point, or so near to it that there is no doubt: a window that is dropped between two of them has to go somewhere
    func workspace(at point: CGPoint) -> String? {
        if let (name, _) = screens.first(where: { $0.value.contains(point) }) { return name }
        let distances = screens.mapValues { screen in
            let card = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height + (Self.hasLabel(screen.width) ? label : 0))
            return hypot(max(card.minX - point.x, 0, point.x - card.maxX), max(card.minY - point.y, 0, point.y - card.maxY))
        }
        return distances.min { $0.value < $1.value }.flatMap { $0.value <= gap ? $0.key : nil }
    }

    struct Place: Equatable {
        let workspace: String
        /// In parts of its screen. Beside it, it's less than 0 or more than 1
        let part: CGPoint
    }

    /// Where on a workspace the point is, see ``workspace(at:)``
    func place(at point: CGPoint) -> Place? {
        guard let name = workspace(at: point), let screen = screens[name] else { return nil }
        return Place(workspace: name, part: CGPoint(x: (point.x - screen.minX) / screen.width, y: (point.y - screen.minY) / screen.height))
    }

    /// What there is of the map while the camera is close to the workspace: only that one, where the camera shows it
    func seen(through camera: Camera, closeTo workspace: String) -> MapPlan {
        var plan = self
        plan.screens = screens.filter { $0.key == workspace }.mapValues(camera.apply)
        plan.heads = [:]
        return plan
    }

    /// The name of a narrow workspace stands on it
    static func hasLabel(_ width: CGFloat) -> Bool { width >= 90 }

    /// The largest map with that many rows. nil: it doesn't fit, or the workspaces in the rows would be too small
    private static func largest(_ picture: DeskPicture, rows: Int, in area: CGSize) -> MapPlan? {
        func fitting(_ scale: CGFloat) -> MapPlan? {
            let plan = MapPlan(picture, rows: rows, scale: scale, width: area.width)
            return plan.size.width <= area.width && plan.size.height <= area.height ? plan : nil
        }
        var (low, high) = (smallestScale(picture, rows: rows), scales.upperBound)
        guard var best = fitting(low) else { return nil }
        for _ in 0 ..< steps {
            let middle = (low + high) / 2
            if let plan = fitting(middle) { (low, best) = (middle, plan) } else { high = middle }
        }
        return best
    }

    /// The scale at which the workspaces in the rows are as small as they may be
    private static func smallestScale(_ picture: DeskPicture, rows: Int) -> CGFloat {
        let height = CGFloat(rows) * (smallestScreen + labelInAWindow) + CGFloat(rows - 1) * gapInAWindow - labelInAWindow
        return picture.monitors.indices.filter { picture.monitors[$0].hasSize && !picture.workspacesBeside(monitor: $0).isEmpty }
            .lazy.map { height / picture.monitors[$0].size.height }.max() ?? scales.lowerBound
    }

    private init(_ picture: DeskPicture, inRowsOf columns: Int, width: CGFloat) {
        (label, gap) = (Self.labelInThePanel, Self.gapInThePanel)
        let margin = Self.marginInThePanel
        let cell = (width - 2 * margin - CGFloat(columns - 1) * gap) / CGFloat(columns)
        var y = margin
        for (index, monitor) in picture.monitors.enumerated() where monitor.hasSize {
            let listed = picture.workspaces.filter { $0.isListed && $0.monitorIndex == index }
            let workspaces = listed.filter { !$0.isEffectivelyEmpty } + listed.filter(\.isEffectivelyEmpty)
            if workspaces.isEmpty { continue }
            if picture.monitors.count > 1 { // Nothing to tell apart otherwise
                heads[monitor.position] = CGPoint(x: margin, y: y)
                y += Self.headInThePanel
            }
            let screen = CGSize(width: cell, height: cell * monitor.size.height / monitor.size.width)
            for (place, workspace) in workspaces.enumerated() {
                let origin = CGPoint(x: margin + CGFloat(place % columns) * (cell + gap), y: y + CGFloat(place / columns) * (screen.height + label + gap))
                screens[workspace.name] = CGRect(origin: origin, size: screen)
            }
            y += CGFloat((workspaces.count + columns - 1) / columns) * (screen.height + label + gap)
        }
        size = CGSize(width: width, height: y - gap + margin)
        // Half as wide as a workspace, in the shape of 3:2: about a quarter of what is under it
        held = SizeOfTheHeld(smallest: Self.smallestHeldInThePanel, largest: CGSize(width: cell / 2, height: cell / 3))
    }

    private init(_ picture: DeskPicture, rows: Int, scale: CGFloat, width available: CGFloat) {
        (label, gap) = (Self.labelInAWindow, Self.gapInAWindow)
        held = Self.heldInAWindow
        var y: CGFloat = 0
        for (index, monitor) in picture.monitors.enumerated() where monitor.hasSize {
            heads[monitor.position] = CGPoint(x: 0, y: y)
            y += Self.head
            let large = CGSize(width: monitor.size.width * scale, height: monitor.size.height * scale)
            if let shown = picture.workspaces.first(where: { $0.isVisible && $0.monitorIndex == index }) {
                screens[shown.name] = CGRect(origin: CGPoint(x: 0, y: y), size: large)
            }
            let others = picture.workspacesBeside(monitor: index)
            let height = (large.height + label - CGFloat(rows - 1) * gap) / CGFloat(rows) - label
            let small = CGSize(width: height * large.width / large.height, height: height)
            for (place, workspace) in others.enumerated() {
                let origin = CGPoint(
                    x: large.width + gap + CGFloat(place / rows) * (small.width + gap),
                    y: y + CGFloat(place % rows) * (small.height + label + gap),
                )
                screens[workspace.name] = CGRect(origin: origin, size: small)
            }
            let columns = CGFloat((others.count + rows - 1) / rows)
            size.width = max(size.width, large.width + columns * (small.width + gap))
            y += large.height + label + Self.groupGap
        }
        size.height = max(y - Self.groupGap, 0)
        var x: CGFloat = 0
        for workspace in picture.workspaces where !workspace.isListed {
            guard let monitor = picture.monitors.getOrNil(atIndex: workspace.monitorIndex), monitor.hasSize else { continue }
            let screen = CGSize(width: Self.emptyHeight * monitor.size.width / monitor.size.height, height: Self.emptyHeight)
            if x > 0, x + screen.width > available { (x, y) = (0, y + Self.emptyHeight + Self.emptyGap) }
            screens[workspace.name] = CGRect(origin: CGPoint(x: x, y: y), size: screen)
            x += screen.width + Self.emptyGap
            size = CGSize(width: max(size.width, x - Self.emptyGap), height: y + Self.emptyHeight)
        }
    }
}

extension DeskPicture {
    /// The workspaces with windows that the monitor doesn't show now
    fileprivate func workspacesBeside(monitor index: Int) -> [WorkspacePicture] {
        workspaces.filter { $0.isListed && !$0.isVisible && $0.monitorIndex == index }
    }
}

extension MonitorPicture {
    /// A monitor that is just being plugged in or out may have none
    fileprivate var hasSize: Bool { size.width > 0 && size.height > 0 }
}

/// See ``MapPlan/held``
struct SizeOfTheHeld: Equatable {
    let smallest: CGSize
    let largest: CGSize

    /// It keeps its shape, unless it would be too thin to see
    func of(_ tile: CGSize) -> CGSize {
        let scale = min(1, largest.width / tile.width, largest.height / tile.height)
        return CGSize(width: max(tile.width * scale, smallest.width), height: max(tile.height * scale, smallest.height))
    }
}

/// What part of the map the window shows. Coming closer moves it: the workspaces around rush past, as on any map
struct Camera: Equatable {
    var scale: CGFloat = 1
    var offset = CGPoint.zero

    init(scale: CGFloat = 1, offset: CGPoint = .zero) { (self.scale, self.offset) = (scale, offset) }

    /// The screen fills `place`
    init(showing screen: CGRect, in place: CGRect) {
        scale = place.width / screen.width
        offset = CGPoint(x: place.minX - screen.minX * scale, y: place.minY - screen.minY * scale)
    }

    func apply(_ rect: CGRect) -> CGRect {
        CGRect(origin: apply(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    func apply(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale + offset.x, y: point.y * scale + offset.y) }
}
