import AppKit
import Common

struct ResizeCommand: Command {
    let args: ResizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        if window.isFloating { return resizeFloating(window, io) }

        let candidates = window.parentsWithSelf
            .filter { ($0.parent as? TilingContainer)?.layout != .accordion }
            .filter {
                guard let parent = $0.parent as? TilingContainer else { return false }
                return switch parent.lifeStatus {
                    case .alive: true
                    case .mustBeFlattened, .deadOrInvisible: false
                }
            }

        let orientation: Orientation?
        let parent: TilingContainer?
        let node: TreeNode?
        switch args.dimension.val {
            case .width:
                orientation = .h
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .height:
                orientation = .v
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .smart:
                node = candidates.first
                parent = node?.parent as? TilingContainer
                orientation = parent?.orientation
            case .smartOpposite:
                orientation = (candidates.first?.parent as? TilingContainer)?.orientation.opposite
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
        }
        guard let parent else {
            return .fail(io.err(noNeighbor))
        }
        guard let orientation else { return .fail }
        guard let node else { return .fail }
        // The units are pixels, the weights are proportions (see TilingContainer.pixelsToWeight)
        let length = parent.length(of: node) ?? node.getWeight(orientation)
        let pixels = args.units.val.change(of: length)
        if parent.layout == .scrolling { // A column is resized alone, the others keep their lengths
            guard let unit = parent.scrollingColumnLength, unit > 0, let strip = parent.sharedLength else { return .fail }
            node.setWeight(orientation, (length + pixels).coerce(in: lengths(on: strip)) / unit)
            return .succ
        }
        let inhabitedSiblings = parent.inhabitedChildren.filter { $0 != node }
        // Nobody is resized to nothing: a tile keeps a twentieth of the container (half of its equal share, if that's
        // less). Weights below zero were laid out as nothing, and it took as many steps back to see the window again
        let weights = (inhabitedSiblings + [node]).map { max($0.getWeight(orientation), 0) }
        let minimum = weights.reduce(0, +) * min(0.05, 0.5 / CGFloat(weights.count))
        let maxGrowth = max((weights.dropLast().min() ?? 0) - minimum, 0) * CGFloat(inhabitedSiblings.count)
        let maxShrinkage = max(node.getWeight(orientation) - minimum, 0)
        let diff = min(max(parent.pixelsToWeight(pixels), -maxShrinkage), maxGrowth)

        guard let childDiff = diff.div(inhabitedSiblings.count) else { return .fail(io.err(noNeighbor)) }
        for sibling in inhabitedSiblings {
            sibling.setWeight(parent.orientation, sibling.getWeight(parent.orientation) - childDiff)
        }

        node.setWeight(orientation, node.getWeight(orientation) + diff)
        return .succ
    }

    /// Around its middle, and not beyond the edge of the screen (no further than it is already). Nobody beside it tells `smart` a direction: it
    /// changes both
    @MainActor
    private func resizeFloating(_ window: Window, _ io: CmdIo) -> BinaryExitCode {
        guard let frame = window.floatingFrameWhenShown, let screen = window.nodeMonitorInfo?.visibleRect else {
            return .fail(io.err(unknownFrame(window)))
        }
        func resized(_ orientation: Orientation) -> CGFloat {
            let length = frame.getDimension(orientation)
            let lengths = lengths(on: screen.getDimension(orientation))
            return (length + args.units.val.change(of: length)).coerce(in: min(lengths.lowerBound, length) ... max(lengths.upperBound, length))
        }
        let size = switch args.dimension.val {
            case .width: CGSize(width: resized(.h), height: frame.height)
            case .height: CGSize(width: frame.width, height: resized(.v))
            case .smart, .smartOpposite: CGSize(width: resized(.h), height: resized(.v))
        }
        window.floatingFrameToApply = FloatingFrame(frame, resizedTo: size, on: screen)
        return .succ
    }
}

private let noNeighbor = "The window has no neighbor that could give or take the space"

/// Of a window that is resized alone: from a twentieth of the screen to all of it
private func lengths(on screen: CGFloat) -> ClosedRange<CGFloat> { screen * 0.05 ... screen }

extension ResizeCmdArgs.Units {
    fileprivate func change(of length: CGFloat) -> CGFloat {
        switch self {
            case .set(let unit): CGFloat(unit) - length
            case .add(let unit): CGFloat(unit)
            case .subtract(let unit): -CGFloat(unit)
        }
    }
}
