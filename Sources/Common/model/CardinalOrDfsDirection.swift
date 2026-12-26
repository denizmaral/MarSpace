public enum CardinalOrDfsDirection: Equatable, Sendable {
    case direction(CardinalDirection)
    case dfsNextPrev(DfsNextPrev)
}
