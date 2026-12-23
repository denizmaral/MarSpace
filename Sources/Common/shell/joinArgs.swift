extension [String] {
    /// The command line of the arguments
    public func joinArgs() -> String { map(\.asShellWord).joined(separator: " ") }
}
