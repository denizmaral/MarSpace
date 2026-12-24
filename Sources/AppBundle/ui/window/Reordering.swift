import CoreGraphics

/// A row of a list that is carried to another place: where the others make room, and how far it is from its place
struct Reordering<ID: Hashable>: Equatable {
    let carried: ID
    /// Of all rows, with the carried one where it would be dropped
    private(set) var order: [ID]
    /// From its place in the order
    private(set) var offset: CGFloat = 0
    private let others: [ID]
    private let heights: [ID: CGFloat]
    /// Where the row was at the beginning
    private let start: CGFloat

    /// - Parameter heights: of the rows, with the line between two of them
    init(_ carried: ID, in order: [ID], heights: [ID: CGFloat]) {
        self.carried = carried
        self.order = order
        self.heights = heights
        others = order.filter { $0 != carried }
        start = order.prefix { $0 != carried }.lazy.map { heights[$0] ?? 0 }.reduce(0, +)
    }

    /// In the list without it
    var index: Int { order.firstIndex(of: carried) ?? 0 }

    /// The place that is nearest to where it's held
    mutating func carry(by distance: CGFloat) {
        let top = start + distance
        let places = others.reduce(into: [CGFloat(0)]) { $0.append(($0.last ?? 0) + (heights[$1] ?? 0)) }
        guard let (index, place) = places.enumerated().min(by: { abs($0.element - top) < abs($1.element - top) }) else { return }
        order = others
        order.insert(carried, at: index)
        offset = top - place
    }
}
