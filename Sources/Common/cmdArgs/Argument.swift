public typealias SendableWritableKeyPath<Root, Value> = Sendable & WritableKeyPath<Root, Value>


/// An argument of a command as its `…CmdArgs` declares it: its name, how it's written, its values and where they go
enum Argument<Root>: Sendable {
    case named(NamedArgument<Root>)
    /// Read in the order of the declarations
    case position(Position<Root>)
}

/// Reads the words into the arguments of the command
typealias ArgReader<Root> = @Sendable (inout Root, StrArrSlice) -> ParsedCliArgs<()>

struct NamedArgument<Root>: Sendable {
    let name: ArgName
    /// An older spelling
    var otherSpelling: String? = nil
    var isRequired: Bool = false
    /// The words behind the name
    let read: ArgReader<Root>
}

struct Position<Root>: Sendable {
    /// Exactly one of them is given. The first one that takes the word reads it
    let alternatives: [Alternative]
    let isRequired: Bool

    struct Alternative: Sendable {
        let name: ArgName
        let dashes: Dashes
        let value: ArgValue<()>
        let read: ArgReader<Root>
    }

    var placeholder: String {
        let forms = alternatives.flatMap(\.value.forms)
        return forms.singleOrNil() ?? forms.joinedCliArgs
    }

    var takesNegativeNumber: Bool { alternatives.contains(where: \.value.mayBeNegativeNumber) }

    func alternatives(isBehindDashes: Bool) -> [Alternative] {
        alternatives.filter { isBehindDashes ? $0.dashes != .none : $0.dashes != .required }
    }
}

/// Whether the value of a position can be written behind `--`, where nothing is a flag
enum Dashes: Sendable { case none, optional, required }

/// One of the values that a position takes, as the declarations write it
struct PositionValue<Value>: Sendable {
    fileprivate let name: ArgName
    fileprivate let dashes: Dashes
    fileprivate let value: ArgValue<Value>

    fileprivate func map<Result>(_ transform: @escaping @Sendable (Value) -> Result) -> PositionValue<Result> {
        .init(name: name, dashes: dashes, value: value.map(transform))
    }

    static func value(_ name: ArgName, _ value: ArgValue<Value>, dashes: Dashes = .none) -> Self { .init(name: name, dashes: dashes, value: value) }

    static func value<Read>(_ name: ArgName, _ value: ArgValue<Read>, dashes: Dashes = .none, _ transform: @escaping @Sendable (Read) -> Value) -> Self {
        PositionValue<Read>.value(name, value, dashes: dashes).map(transform)
    }
}

extension Argument {
    static func flag(_ name: ArgName, _ keyPath: SendableWritableKeyPath<Root, Bool>, sets value: Bool = true) -> Self { flag(name, sets: value, at: keyPath) }
    static func flag(_ name: ArgName, _ keyPath: SendableWritableKeyPath<Root, Bool?>, sets value: Bool = true) -> Self { flag(name, sets: value, at: keyPath) }

    private static func flag<Value: Sendable>(_ name: ArgName, sets value: Value, at keyPath: SendableWritableKeyPath<Root, Value>) -> Self {
        .named(.init(name: name) { root, _ in
            root[keyPath: keyPath] = value
            return .succ((), advanceBy: 0)
        })
    }

    /// `--visible`, or `--visible no`
    static func flagOrNo(_ name: ArgName, _ keyPath: SendableWritableKeyPath<Root, Bool?>) -> Self {
        .named(.init(name: name) { root, words in
            let isNo = words.first == "no"
            root[keyPath: keyPath] = !isNo
            return .succ((), advanceBy: isNo ? 1 : 0)
        })
    }

    static func option<Value>(_ name: ArgName, _ keyPath: SendableWritableKeyPath<Root, Value>, _ value: ArgValue<Value>, otherSpelling: String? = nil, isRequired: Bool = false) -> Self {
        .named(.init(name: name, otherSpelling: otherSpelling, isRequired: isRequired) { root, words in
            if words.upToTheNextFlag.isEmpty {
                return .fail("\(name.rawValue.singleQuoted) must be followed by \(value.placeholder)" + (value.hint.map { ".\n\($0)" } ?? ""), advanceBy: 0)
            }
            return value.read(words).set(keyPath, of: &root)
        })
    }

    static func option<Value>(_ name: ArgName, _ keyPath: SendableWritableKeyPath<Root, Value?>, _ value: ArgValue<Value>, otherSpelling: String? = nil, isRequired: Bool = false) -> Self {
        option(name, keyPath, value.map(Optional.init), otherSpelling: otherSpelling, isRequired: isRequired)
    }

    /// The command can't do without
    static func position<Value>(_ keyPath: SendableWritableKeyPath<Root, Lateinit<Value>>, _ values: PositionValue<Value>...) -> Self {
        position(keyPath, values.map { $0.map(Lateinit.initialized) }, isRequired: true)
    }

    static func optionalPosition<Value>(_ keyPath: SendableWritableKeyPath<Root, Value>, _ values: PositionValue<Value>...) -> Self {
        position(keyPath, values, isRequired: false)
    }

    static func optionalPosition<Value>(_ keyPath: SendableWritableKeyPath<Root, Value?>, _ values: PositionValue<Value>...) -> Self {
        position(keyPath, values.map { $0.map(Optional.init) }, isRequired: false)
    }

    private static func position<Value>(_ keyPath: SendableWritableKeyPath<Root, Value>, _ values: [PositionValue<Value>], isRequired: Bool) -> Self {
        .position(.init(
            alternatives: values.map { value in
                .init(name: value.name, dashes: value.dashes, value: value.value.map { _ in }) { root, words in value.value.read(words).set(keyPath, of: &root) }
            },
            isRequired: isRequired,
        ))
    }
}

extension Argument {
    /// The same argument of a command that has the values of this one in a field
    func at<Outer>(_ keyPath: SendableWritableKeyPath<Outer, Root>) -> Argument<Outer> {
        func reader(_ read: @escaping ArgReader<Root>) -> ArgReader<Outer> { { outer, words in read(&outer[keyPath: keyPath], words) } }
        return switch self {
            case .named(let argument):
                .named(.init(name: argument.name, otherSpelling: argument.otherSpelling, isRequired: argument.isRequired, read: reader(argument.read)))
            case .position(let position):
                .position(.init(
                    alternatives: position.alternatives.map { .init(name: $0.name, dashes: $0.dashes, value: $0.value, read: reader($0.read)) },
                    isRequired: position.isRequired,
                ))
        }
    }
}

extension Argument where Root: CmdArgs {
    static var windowId: Self { .option(.windowId, \.windowId, .windowId) }
    static var workspace: Self { .option(.workspace, \.workspaceName, .workspaceName) }
    static var stdin: Self { .flag(.stdin, \.commonState.explicitStdinFlag) }
    static var noStdin: Self { .flag(.noStdin, \.commonState.explicitStdinFlag, sets: false) }

    static func format(_ keyPath: SendableWritableKeyPath<Root, [InterToken<InterVar>]>, for kind: AeroObjKind) -> Self {
        var value: ArgValue<[InterToken<InterVar>]> = .interpolatedText("<output-format>")
        value.hint = "Possible variables:\n" + getAvailableInterVars(for: kind).joined(separator: "\n").prependLines("  ")
        return .option(.format, keyPath, value)
    }
}

extension ParsedCliArgs {
    fileprivate func set<Root>(_ keyPath: WritableKeyPath<Root, T>, of root: inout Root) -> ParsedCliArgs<()> { map { root[keyPath: keyPath] = $0 } }
}
