extension Duration {
    public var milliseconds: Int64 { microseconds / 1000 }
    public var microseconds: Int64 { components.seconds * 1_000_000 + components.attoseconds / 1_000_000_000_000 }
}
