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
        // The lengths are in pixels, the weights are proportions (see TilingContainer.pixelsToWeight)
        let length = parent.length(of: node) ?? node.getWeight(orientation)
        if parent.layout == .scrolling { // A column is resized alone, the others keep their lengths
            guard let strip = parent.sharedLength, strip > 0 else { return .fail }
            let limits = lengths(on: strip)
            let resized = args.units.val.length(after: length) { shares in
                // Its own length: while the columns share the screen it's longer than that, a single one would always have all of the screen
                let own = parent.columnLength(weight: node.getWeight(orientation), total: strip)
                return shares.next(after: own) { $0.of(strip).coerce(in: limits) }.of(strip)
            }
            node.setWeight(orientation, parent.columnWeight(length: resized.coerce(in: limits), total: strip))
            return .succ
        }
        let inhabitedSiblings = parent.inhabitedChildren.filter { $0 != node }
        // Nobody is resized to nothing: a tile keeps a twentieth of the container (half of its equal share, if that's
        // less). Weights below zero were laid out as nothing, and it took as many steps back to see the window again
        let weights = (inhabitedSiblings + [node]).map { max($0.getWeight(orientation), 0) }
        let minimum = weights.reduce(0, +) * min(0.05, 0.5 / CGFloat(weights.count))
        let maxGrowth = max((weights.dropLast().min() ?? 0) - minimum, 0) * CGFloat(inhabitedSiblings.count)
        let maxShrinkage = max(node.getWeight(orientation) - minimum, 0)
        func limitedDiff(to newLength: CGFloat) -> CGFloat { min(max(parent.pixelsToWeight(newLength - length), -maxShrinkage), maxGrowth) }
        let whole = parent.sharedLength ?? weights.reduce(0, +)
        let diff = limitedDiff(to: args.units.val.length(after: length) { shares in
            shares.next(after: length) { length + limitedDiff(to: $0.of(whole)) / parent.pixelsToWeight(1) }.of(whole)
        })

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
        let sides: [Orientation] = switch args.dimension.val {
            case .width: [.h]
            case .height: [.v]
            case .smart, .smartOpposite: [.h, .v]
        }
        // The size that the window is asked for, with this length of each side that changes
        func size(_ length: (Orientation) -> CGFloat) -> CGSize {
            func resized(_ side: Orientation) -> CGFloat {
                let now = frame.getDimension(side)
                if !sides.contains(side) { return now }
                let limits = lengths(on: screen.getDimension(side))
                return length(side).coerce(in: min(limits.lowerBound, now) ... max(limits.upperBound, now))
            }
            return CGSize(width: resized(.h), height: resized(.v))
        }
        let newSize = size { side in
            args.units.val.length(after: frame.getDimension(side)) { shares in
                // Of both sides the width tells which share it has. An app can make another size of it than it was asked for: Terminal takes whole
                // characters, so a half ends below the half, and would be the next wider one again and again
                shares.next(after: frame.getDimension(sides[0])) { share in
                    window.expectedFloatingSize(of: size { share.of(screen.getDimension($0)) }).along(sides[0])
                }.of(screen.getDimension(side))
            }
        }
        window.floatingFrameToApply = FloatingFrame(frame, resizedTo: newSize, on: screen)
        return .succ
    }
}

private let noNeighbor = "The window has no neighbor that could give or take the space"

/// Of a window that is resized alone: from a twentieth of the screen to all of it
private func lengths(on screen: CGFloat) -> ClosedRange<CGFloat> { screen * 0.05 ... screen }

extension ResizeCmdArgs.Units {
    /// The length to ask for, before the limits
    /// - Parameter length: the present one
    /// - Parameter nextShare: the length of the next one of the shares
    fileprivate func length(after length: CGFloat, nextShare: ([ResizeCmdArgs.Share]) -> CGFloat) -> CGFloat {
        switch self {
            case .set(let unit): CGFloat(unit)
            case .add(let unit): length + CGFloat(unit)
            case .subtract(let unit): length - CGFloat(unit)
            case .shares(let shares): nextShare(shares)
        }
    }
}

extension [ResizeCmdArgs.Share] {
    /// The next wider one that can be had, after the widest the narrowest. Nothing is remembered between two presses: a window that can't be as long as
    /// a share of them, or that was resized by other means meanwhile, goes on from the length that it has
    /// - Parameter length: the present one
    /// - Parameter outcome: the length that comes out if a share is asked for, after all limits
    fileprivate func next(after length: CGFloat, _ outcome: (Element) -> CGFloat) -> Element {
        let outcomes = sorted { $0.of(1) < $1.of(1) }.map { (share: $0, length: outcome($0)) }
        // Frames are in pixels: less than one more is the same length
        let wider = outcomes.filter { $0.length >= length + 1 }
        return (wider.isEmpty ? outcomes : wider).minByOrDie(\.length).share
    }
}
