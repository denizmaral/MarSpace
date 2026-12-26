import AppKit
import Common

struct Rect: Withable, AeroAny, Equatable {
    var topLeftX: CGFloat
    var topLeftY: CGFloat

    private var _width: CGFloat
    var width: CGFloat {
        get { max(_width, 0) }
        set(newValue) { _width = newValue }
    }

    private var _height: CGFloat
    var height: CGFloat {
        get { max(_height, 0) }
        set(newValue) { _height = newValue }
    }

    init(topLeftX: CGFloat, topLeftY: CGFloat, width: CGFloat, height: CGFloat) {
        self.topLeftX = topLeftX
        self.topLeftY = topLeftY
        self._width = width
        self._height = height
    }
}

extension CGRect {
    func toRect() -> Rect {
        Rect(topLeftX: minX, topLeftY: maxY, width: width, height: height)
    }
}

extension Rect {
    init(topLeft: CGPoint, size: CGSize) {
        self.init(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height)
    }

    /// The same frame: an app and the window server may round it differently, by less than a point
    func isAt(_ other: Rect) -> Bool {
        abs(minX - other.minX) < 1 && abs(minY - other.minY) < 1 && abs(width - other.width) < 1 && abs(height - other.height) < 1
    }

    func contains(_ point: CGPoint) -> Bool {
        minX.until(excl: maxX)?.contains(point.x) == true && minY.until(excl: maxY)?.contains(point.y) == true
    }

    var center: CGPoint {
        CGPoint(x: topLeftX + width / 2, y: topLeftY + height / 2)
    }

    var topLeftCorner: CGPoint { CGPoint(x: topLeftX, y: topLeftY) }
    // periphery:ignore
    var topRightCorner: CGPoint { CGPoint(x: maxX, y: minY) }
    var bottomRightCorner: CGPoint { CGPoint(x: maxX, y: maxY) }
    var bottomLeftCorner: CGPoint { CGPoint(x: minX, y: maxY) }

    var minY: CGFloat { topLeftY }
    var maxY: CGFloat { topLeftY + height }
    var minX: CGFloat { topLeftX }
    var maxX: CGFloat { topLeftX + width }

    var size: CGSize { CGSize(width: width, height: height) }

    /// The direction in which it's divided when two share it: side by side in a wide one, also in a square, one above the other in a high one
    var longerSide: Orientation { width >= height ? .h : .v }

    func getDimension(_ orientation: Orientation) -> CGFloat { orientation == .h ? width : height }

    /// The smallest one that holds both
    func union(_ other: Rect) -> Rect {
        let minX = min(minX, other.minX), minY = min(minY, other.minY)
        return Rect(topLeftX: minX, topLeftY: minY, width: max(maxX, other.maxX) - minX, height: max(maxY, other.maxY) - minY)
    }

    /// The nearest place in `bounds`. What is longer than they are begins at the left or at the top
    func moved(into bounds: Rect) -> Rect {
        Rect(
            topLeftX: minX.coerce(in: bounds.minX ... max(bounds.minX, bounds.maxX - width)),
            topLeftY: minY.coerce(in: bounds.minY ... max(bounds.minY, bounds.maxY - height)),
            width: width,
            height: height,
        )
    }

    /// Where the top left corner is on the screen, in parts of its width and its height
    func place(on screen: Rect) -> CGPoint {
        CGPoint(x: (minX - screen.minX) / screen.width, y: (minY - screen.minY) / screen.height)
    }

    /// - Parameter place: see ``place(on:)``
    func moved(to place: CGPoint, on screen: Rect) -> Rect {
        Rect(topLeftX: screen.minX + place.x * screen.width, topLeftY: screen.minY + place.y * screen.height, width: width, height: height).moved(into: screen)
    }

    /// The same place on another screen
    func moved(from screen: Rect, to other: Rect) -> Rect { moved(to: place(on: screen), on: other) }

    /// From the edge of the rect to the same edge of `screen`. Below zero beyond it
    func room(_ direction: CardinalDirection, in screen: Rect) -> CGFloat {
        switch direction {
            case .left: minX - screen.minX
            case .right: screen.maxX - maxX
            case .up: minY - screen.minY
            case .down: screen.maxY - maxY
        }
    }

    func moved(_ direction: CardinalDirection, by distance: CGFloat) -> Rect {
        let topLeft = topLeftCorner.addingOffset(direction.orientation, direction.isPositive ? distance : -distance)
        return Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: width, height: height)
    }

    /// nil if they don't overlap
    func intersection(_ other: Rect) -> Rect? {
        let minX = max(minX, other.minX), maxX = min(maxX, other.maxX)
        let minY = max(minY, other.minY), maxY = min(maxY, other.maxY)
        return minX < maxX && minY < maxY ? Rect(topLeftX: minX, topLeftY: minY, width: maxX - minX, height: maxY - minY) : nil
    }
}
