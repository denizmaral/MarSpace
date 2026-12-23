/// The version of a release, `X.Y.Z`. A build that has another kind of version (`0.0.0-SNAPSHOT`) is no release
public struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    private let components: [Int]

    public init?(_ string: String) {
        guard let components = numbers(string, count: 3) else { return nil }
        self.components = components
    }

    /// The tag of the release. Installed versions read it: its format is frozen
    public var tag: String { "v\(self)" }

    public init?(tag: String) {
        guard tag.hasPrefix("v") else { return nil }
        self.init(String(tag.dropFirst()))
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.components.lexicographicallyPrecedes(rhs.components) }
}

/// The oldest macOS that an app runs on, as `LSMinimumSystemVersion` and the name of the release's disk image say it
public struct MacOSVersion: Equatable, Sendable, CustomStringConvertible {
    private let major: Int
    private let minor: Int

    public init?(_ string: String) {
        guard let components = numbers(string, count: 2) else { return nil }
        (major, minor) = (components[0], components[1])
    }

    public var description: String { "\(major).\(minor)" }
}

/// `1.2.3` as `[1, 2, 3]`. nil unless it's exactly `count` numbers of digits only
private func numbers(_ string: String, count: Int) -> [Int]? {
    let parts = string.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) ? Int($0) : nil }
    return parts.count == count && numbers.count == count ? numbers : nil
}
