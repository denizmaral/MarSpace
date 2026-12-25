import CoreGraphics

/// When and where the panel is: under the menu bar item, as high as its content, and never higher than what the screen has under
/// the item (what doesn't fit scrolls: see ``PanelView``). In the coordinates of the screens: y goes up, and a screen
/// below or left of the main one has negative coordinates
enum PanelFrame {
    /// Between the panel and the bottom of the visible area of its screen (the Dock, or the edge of the screen)
    static let bottomMargin: CGFloat = 8
    /// Between the panel and the left or right edge of the visible area
    static let sideMargin: CGFloat = 6
    static let gapUnderTheMenuBar: CGFloat = 2
    /// The header and a few lines of the rest: for a screen that has less under the item (it doesn't happen), and for
    /// an item that isn't on any screen
    static let minHeight: CGFloat = 200

    /// - Parameter top: the top edge of the panel
    /// - Parameter visibleFrame: of the screen that the panel opens on (without the menu bar and the Dock)
    static func maxHeight(top: CGFloat, visibleFrame: CGRect) -> CGFloat {
        max(minHeight, top - visibleFrame.minY - bottomMargin)
    }

    /// The top left corner stays where it is, the panel grows and shrinks at its bottom
    /// - Parameter size: what the content of the panel asks for
    static func frame(size: CGSize, topLeft: CGPoint, maxHeight: CGFloat) -> CGRect {
        let height = min(size.height, maxHeight)
        return CGRect(x: topLeft.x, y: topLeft.y - height, width: size.width, height: height)
    }

    /// Under the left edge of the item, like the menus of the menu bar, and inside the screen
    /// - Parameter item: nil: the panel opens by itself, at the launch. macOS may not have put the item into the menu bar yet, or
    ///   hide it: the panel opens under the right end of the menu bar
    static func topLeft(below item: CGRect?, width: CGFloat, visibleFrame: CGRect) -> CGPoint {
        let rightmost = visibleFrame.maxX - width - sideMargin
        let x = min(item?.minX ?? rightmost, rightmost)
        return CGPoint(x: max(visibleFrame.minX + sideMargin, x), y: (item?.minY ?? visibleFrame.maxY) - gapUnderTheMenuBar)
    }
}
