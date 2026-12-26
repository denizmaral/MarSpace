/// - Parameter rules: `SubCommandParser` knows them
func parseSpecificCmdArgs<T: CmdArgs>(_ raw: T, _ args: StrArrSlice, rules: [ArgRule]) -> ParsedCmd<T> {
    let parser = T.parser
    var raw = raw
    var errors: [String] = []
    var given: GivenArgs = [:]
    var positions = parser.positions.slice
    var index = 0
    var isBehindDashes = false

    func read(_ name: ArgName, _ read: ArgReader<T>, from start: Int) {
        let result = read(&raw, args.slice(start...).orDie())
        index = start + result.advanceBy
        given[name] = args.slice(start ..< index).orDie().toArray()
        if case .failure(let message) = result.value { errors.append(message) }
    }

    loop: while index < args.count {
        let arg = args[index]
        let position = positions.first
        let alternatives = position?.alternatives(isBehindDashes: isBehindDashes) ?? []

        if !isBehindDashes && (arg == "-h" || arg == "--help") {
            return .help(T.info.help)
        } else if !isBehindDashes && arg.isCliDashFlag && !(arg.isNegativeNumber && positions.contains(where: \.takesNegativeNumber)) {
            guard let argument = parser.named(arg) else {
                errors.append("Unknown flag \(arg.singleQuoted)")
                break loop
            }
            if given[argument.name] != nil { errors.append("Duplicated flag \(argument.name.rawValue.singleQuoted)") }
            read(argument.name, argument.read, from: index + 1)
        } else if !isBehindDashes && arg == "--" && position?.alternatives(isBehindDashes: true).isEmpty == false {
            isBehindDashes = true
            index += 1
        } else if let position {
            positions = positions.slice(1...).orDie()
            if alternatives.isEmpty {
                errors.append("\(position.placeholder) must be written behind '--'")
                break loop
            }
            // The only value says itself what is wrong with the word
            if let alternative = alternatives.singleOrNil() ?? alternatives.first(where: { $0.value.takes(arg) }) {
                read(alternative.name, alternative.read, from: index)
            } else {
                errors.append(cantParse(arg, possibleValues: position.placeholder))
                index += 1
            }
        } else {
            errors.append("Unknown argument \(arg.singleQuoted)")
            break loop
        }
    }

    errors += positions.filter(\.isRequired).map { "Argument \($0.placeholder.singleQuoted) is mandatory" }
    errors += parser.requiredNames.filter { given[$0] == nil }.map { "\($0.rawValue) is mandatory" }
    // What a rule says about arguments that are wrong or missing would only confuse
    if errors.isEmpty, let violation = rules.lazy.compactMap({ $0.violation(by: given, declared: parser.names, label: parser.label) }).first {
        errors.append(violation)
    }
    raw.commonState.given = .init(given)
    return errors.isEmpty ? .cmd(raw) : .failure(errors)
}

public struct CmdParsingFailure: Sendable, Equatable {
    public let msg: String
    public let exitCode: Int32

    public init(_ msg: String, _ exitCode: Int32) {
        self.msg = msg
        self.exitCode = exitCode
    }
}
