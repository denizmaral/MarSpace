import CoreGraphics

public struct ResizeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    fileprivate init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .resize,
        help: resize_help_generated,
        flags: [
            "--window-id": windowIdSubArgParser(),
        ],
        posArgs: [
            newMandatoryPosArgParser(\.dimension, parseDimension, placeholder: "(smart|smart-opposite|width|height)"),
            newMandatoryPosArgParser(\.units, parseUnits, placeholder: "([+|-]<number>|<share>...)"),
        ],
    )

    public var dimension: Lateinit<ResizeCmdArgs.Dimension> = .uninitialized
    public var units: Lateinit<ResizeCmdArgs.Units> = .uninitialized

    public init(
        rawArgs: [String],
        dimension: Dimension,
        units: Units,
    ) {
        self.commonState = .init(rawArgs.slice)
        self.dimension = .initialized(dimension)
        self.units = .initialized(units)
    }

    public enum Dimension: String, CaseIterable, Equatable, Sendable, Codable {
        case width, height, smart
        case smartOpposite = "smart-opposite"
    }

    public enum Units: Equatable, Sendable {
        case set(UInt)
        case add(UInt)
        case subtract(UInt)
        /// Each time, the next one of them. A set: the command takes them by their size, whatever their order here
        case shares([Share])

        /// The server remembers what a floating window made of each of them, so there is an end. More than a shortcut needs, which is pressed until the right one
        /// comes
        public static let maxShares = 8
    }

    /// Of the whole length, e.g. of the screen: more than nothing, and at most all of it. A fraction and not a decimal number: three thirds are the whole
    public struct Share: Hashable, Sendable {
        public let numerator: UInt
        public let denominator: UInt

        /// - Returns: nil if it isn't a share
        public init?(_ numerator: UInt, _ denominator: UInt) {
            guard numerator > 0, numerator <= denominator else { return nil }
            self.numerator = numerator
            self.denominator = denominator
        }

        public func of(_ whole: CGFloat) -> CGFloat { whole * CGFloat(numerator) / CGFloat(denominator) }

        /// As the command line has it
        public var text: String { "\(numerator)/\(denominator)" }
    }
}

func parseResizeCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ResizeCmdArgs> {
    parseSpecificCmdArgs(ResizeCmdArgs(rawArgs: args), args)
}

private func parseDimension(i: PosArgParserInput) -> ParsedCliArgs<ResizeCmdArgs.Dimension> {
    .init(parseEnum(i.arg, ResizeCmdArgs.Dimension.self), advanceBy: 1)
}

private func parseUnits(i: PosArgParserInput) -> ParsedCliArgs<ResizeCmdArgs.Units> {
    let args = i.nonFlagArgs()
    if i.arg.isWrittenAsShare || args.contains(where: \.isWrittenAsShare) { return parseShares(args.isEmpty ? [i.arg] : args) }
    return if let number = UInt(i.arg.removePrefix("+").removePrefix("-")) {
        switch true {
            case i.arg.starts(with: "+"): .succ(.add(number), advanceBy: 1)
            case i.arg.starts(with: "-"): .succ(.subtract(number), advanceBy: 1)
            default: .succ(.set(number), advanceBy: 1)
        }
    } else {
        .fail("<number> argument must be a number", advanceBy: 1)
    }
}

private func parseShares(_ args: ArrSlice<String>) -> ParsedCliArgs<ResizeCmdArgs.Units> {
    if args.count > ResizeCmdArgs.Units.maxShares {
        return .fail("At most \(ResizeCmdArgs.Units.maxShares) shares, not \(args.count)", advanceBy: args.count)
    }
    var shares: [ResizeCmdArgs.Share] = []
    for arg in args {
        guard arg.isWrittenAsShare else {
            return .fail("Either shares or a <number>: '\(arg)' isn't a share like 1/3 or 33%", advanceBy: args.count)
        }
        guard let share = ResizeCmdArgs.Share(parsing: arg) else {
            return .fail("Can't parse '\(arg)'. A share is written like 1/3 or 33%. It's more than nothing, and at most the whole", advanceBy: args.count)
        }
        shares.append(share)
    }
    return .succ(.shares(shares), advanceBy: args.count)
}

extension String {
    /// Also one that isn't right, e.g. `+1/3`
    fileprivate var isWrittenAsShare: Bool { contains("/") || contains("%") }
}

extension ResizeCmdArgs.Share {
    fileprivate init?(parsing arg: String) {
        let parts = arg.hasSuffix("%") ? [arg.dropLast(), "100"] : arg.split(separator: "/", omittingEmptySubsequences: false)
        // Not `UInt(_:)` alone: it takes a sign
        guard parts.count == 2, parts.allSatisfy({ $0.allSatisfy(\.isWholeNumber) }), let numerator = UInt(parts[0]), let denominator = UInt(parts[1]) else { return nil }
        self.init(numerator, denominator)
    }
}
